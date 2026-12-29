# shellcheck shell=bash
set -e
. ./assert.sh

for command in git python3 curl jq bash sudo zstd; do if ! type "$command" 1>/dev/null 2>/dev/null; then exit 0; fi; done
functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! [ -r "$functions" ] || ! sudo -n true 2>/dev/null; then exit 0; fi

dir="$(\mktemp -d)"
\git init -q --bare "$dir/remote.git"
\git init -q "$dir/local"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m first
first="$(\git -C "$dir/local" rev-parse HEAD)"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m second
second="$(\git -C "$dir/local" rev-parse HEAD)"

# a fake of the actions cache service, it stores uploaded archives by key and lists finalized keys
\mkdir "$dir/blobs"
\python3 "$(pwd)/auto/fake_actions_cache.py" "$dir" &
server_pid="$!"
trap '\kill "$server_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/port" ]; do \sleep 0.1; done
\touch "$dir/keys"

unset OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN OTEL_GITHUB_ACTIONS_RESULTS_URL GITHUB_ACTIONS
export OTEL_SHELL_GITHUB_FUNCTIONS="$functions"
results_url="http://127.0.0.1:$(\cat "$dir/port")/"

registered_context() {
  local key="opentelemetry context content push $1 $2"
  local hash="$(\printf '%s' "$key" | \sha256sum | \cut -d ' ' -f 1)"
  \zstd -q -d --long=30 -c "$dir/blobs/$hash" | \tar -P -xOf - /tmp/opentelemetry_shell.github.context/"$hash"/"$3"
}

assert_registered() {
  local span="$(resolve_span ".name == \"$1\"")"
  assert_equals "00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(registered_context "$2" "$3" traceparent | cut -d - -f 1-3)"
}

# without the runtime token, without the results url, or without the cache functions of the job-level instrumentation, nothing is registered
OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/a
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/missing.sh" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b2
assert_equals "" "$(\cat "$dir/keys")"

# applications that run git with a reduced environment (renovate only passes on a short list of variables) do not have GITHUB_ACTIONS, only the OTEL_ variables of the instrumentation,
# so everything below runs without it
unset GITHUB_ACTIONS
export OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token
export OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url"

# dry runs, deletions, and only tags push no commit
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --dry-run "$dir/remote.git" HEAD:refs/heads/c
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" :refs/heads/a
\git -C "$dir/local" tag v1
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --tags "$dir/remote.git"
assert_equals "" "$(\cat "$dir/keys")"

# the source of a refspec is registered for the destination ref, the context is the one of the push
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d
assert_equals "opentelemetry context content push refs/heads/d $first" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q $dir/remote.git HEAD~1:refs/heads/d" refs/heads/d "$first"
: >"$dir/keys"

# the same commit pushed to another ref is registered for that ref, and a short destination of a branch is a branch
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d2 +HEAD:short
assert_equals "opentelemetry context content push refs/heads/d2 $first
opentelemetry context content push refs/heads/short $second" "$(\cat "$dir/keys")"
: >"$dir/keys"

# a tag is registered for its ref
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" v1
assert_equals "opentelemetry context content push refs/tags/v1 $second" "$(\cat "$dir/keys")"
: >"$dir/keys"

# without a refspec, the current branch is pushed
branch="$(\git -C "$dir/local" symbolic-ref --short HEAD)"
\git -C "$dir/local" push -q -u "$dir/remote.git" HEAD:refs/heads/"$branch"
$TEST_SHELL auto/git.sh -C "$dir/local" push -q
assert_equals "opentelemetry context content push refs/heads/$branch $second" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q" refs/heads/"$branch" "$second"
: >"$dir/keys"

OTEL_PROPAGATORS=none $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/e
assert_equals "" "$(\cat "$dir/keys")"
