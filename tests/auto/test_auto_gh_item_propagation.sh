# shellcheck shell=bash
set -e
. ./assert.sh

for command in python3 curl jq bash sudo zstd sha256sum; do if ! type "$command" 1>/dev/null 2>/dev/null; then exit 0; fi; done
functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! [ -r "$functions" ] || ! sudo -n true 2>/dev/null; then exit 0; fi

dir="$(\mktemp -d)"
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 200 OK\n\n' >&2
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"

# a fake of the actions cache service, it stores uploaded archives by key and lists finalized keys
\mkdir "$dir/blobs"
\python3 "$(pwd)/auto/fake_actions_cache.py" "$dir" &
server_pid="$!"
trap '\kill "$server_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/port" ]; do \sleep 0.1; done
\touch "$dir/keys"

unset ACTIONS_RUNTIME_TOKEN ACTIONS_RESULTS_URL GITHUB_ACTIONS GH_REPO
export OTEL_SHELL_GITHUB_FUNCTIONS="$functions"
export GITHUB_REPOSITORY=octocat/hello-world
results_url="http://127.0.0.1:$(\cat "$dir/port")/"

# the id the job-level instrumentation derives from an event
item_id() {
  \echo "item-$1-$2-$(\printf '%s' "$3" | \tr '[:upper:]' '[:lower:]' | \sha256sum | \cut -d ' ' -f 1)"
}

registered_context() {
  \zstd -q -d --long=30 -c "$dir/blobs/$(\printf '%s' "opentelemetry propagation $1" | \sha256sum | \cut -d ' ' -f 1)" | \tar -P -xOf - /tmp/opentelemetry_shell.github.propagation/"$1"/traceparent
}

assert_registered() {
  local span="$(resolve_span ".name == \"$1\"")"
  assert_equals "00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(registered_context "$2" | cut -d - -f 1-3)"
}

assert_keys() {
  assert_equals "$(for id in "$@"; do \echo "opentelemetry propagation $id"; done)" "$(\cat "$dir/keys")"
  : >"$dir/keys"
}

# outside of github actions, without the runtime token, or without the cache functions of the job-level instrumentation, nothing is registered
ACTIONS_RUNTIME_TOKEN=token ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
GITHUB_ACTIONS=true ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
GITHUB_ACTIONS=true ACTIONS_RUNTIME_TOKEN=token ACTIONS_RESULTS_URL="$results_url" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/missing.sh" $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
assert_keys

export GITHUB_ACTIONS=true
export ACTIONS_RUNTIME_TOKEN=token
export ACTIONS_RESULTS_URL="$results_url"

# labels are compared in lower case, several can be given at once, and @me cannot be resolved
$TEST_SHELL auto/gh.sh issue edit 42 --add-label Bug,good\ first\ issue --add-assignee @me,Octo
assert_keys "$(item_id 42 labeled bug)" "$(item_id 42 labeled 'good first issue')" "$(item_id 42 assigned octo)"
assert_registered "gh issue edit 42 --add-label Bug,good first issue --add-assignee @me,Octo" "$(item_id 42 labeled bug)"

$TEST_SHELL auto/gh.sh pr edit 7 --remove-label=bug --remove-assignee octo
assert_keys "$(item_id 7 unlabeled bug)" "$(item_id 7 unassigned octo)"

# the api, a label to remove is part of the path
$TEST_SHELL auto/gh.sh api repos/octocat/hello-world/issues/5/labels -f 'labels[]=bug' -f 'labels[]=help wanted'
assert_keys "$(item_id 5 labeled bug)" "$(item_id 5 labeled 'help wanted')"
$TEST_SHELL auto/gh.sh api -X DELETE repos/octocat/hello-world/issues/5/labels/help%20wanted
assert_keys "$(item_id 5 unlabeled 'help wanted')"
$TEST_SHELL auto/gh.sh api repos/octocat/hello-world/issues/5/assignees -f 'assignees[]=octo'
assert_keys "$(item_id 5 assigned octo)"
$TEST_SHELL auto/gh.sh api --method DELETE -H 'Accept: application/json' repos/octocat/hello-world/issues/5/assignees -f 'assignees[]=octo'
assert_keys "$(item_id 5 unassigned octo)"

# other repositories do not find the cache of this one, and other commands register nothing
$TEST_SHELL auto/gh.sh issue edit 42 --add-label bug -R other/repo
GH_REPO=other/repo $TEST_SHELL auto/gh.sh issue edit 42 --add-label bug
$TEST_SHELL auto/gh.sh api repos/other/repo/issues/5/labels -f 'labels[]=bug'
$TEST_SHELL auto/gh.sh issue edit 42 --title 'a title' --body text
$TEST_SHELL auto/gh.sh issue comment 42 --body text
$TEST_SHELL auto/gh.sh api repos/octocat/hello-world/issues/5/labels
assert_keys

OTEL_PROPAGATORS=none $TEST_SHELL auto/gh.sh issue edit 42 --add-label bug
assert_keys
