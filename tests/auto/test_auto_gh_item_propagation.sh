# shellcheck shell=bash
# shellcheck disable=SC2016 # the variables in single quotes are the ones of GraphQL
set -e
. ./assert.sh

for command in python3 curl jq bash sudo zstd sha256sum; do if ! type "$command" 1>/dev/null 2>/dev/null; then exit 0; fi; done
functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! [ -r "$functions" ] || ! sudo -n true 2>/dev/null; then exit 0; fi

dir="$(\mktemp -d)"
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 200 OK\n\n' >&2
if [ "$1 $2" = 'issue close' ]; then printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n> X-Test-Field: closeIssue\n\nGraphQL query:\nmutation IssueClose($input:CloseIssueInput!){closeIssue(input: $input){issue{id}}}\nGraphQL variables: {}\n\n< HTTP/1.1 200 OK\n\n' >&2; fi
if [ "$1 $2" = 'pr view' ]; then case "$3" in feature) echo 8 ;; --json) echo 7 ;; esac fi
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

unset OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN OTEL_GITHUB_ACTIONS_RESULTS_URL GITHUB_ACTIONS GH_REPO
export OTEL_SHELL_GITHUB_FUNCTIONS="$functions"
export GITHUB_REPOSITORY=owner/project
results_url="http://127.0.0.1:$(\cat "$dir/port")/"

context_key() {
  \echo "opentelemetry context $1 $2 $3${4:+ $(\printf '%s' "$4" | \tr '[:upper:]' '[:lower:]' | \tr -s '[:space:]' _)}"
}

both_keys() {
  context_key issue "$@"
  context_key pr "$@"
}

registered_context() {
  local hash="$(\printf '%s' "$1" | \sha256sum | \cut -d ' ' -f 1)"
  \zstd -q -d --long=30 -c "$dir/blobs/$hash" | \tar -P -xOf - /tmp/opentelemetry_shell.github.context/"$hash"/traceparent
}

assert_registered() {
  local span="$(resolve_span "$1")"
  assert_equals "00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(registered_context "$2" | cut -d - -f 1-3)"
}

assert_keys() {
  assert_equals "$(for key in "$@"; do \echo "$key"; done)" "$(\cat "$dir/keys")"
  : >"$dir/keys"
}

# without the runtime token, without the results url, or without the cache functions of the job-level instrumentation, nothing is registered
OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/missing.sh" $TEST_SHELL auto/gh.sh issue edit 1 --add-label bug
assert_keys

export GITHUB_ACTIONS=true
export OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token
export OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url"

# labels are compared in lower case, several can be given at once, and @me cannot be resolved
$TEST_SHELL auto/gh.sh issue edit 42 --add-label Bug,good\ first\ issue --add-assignee @me,Alice
assert_keys "$(context_key issue assigned 42 alice)" "$(context_key issue labeled 42 bug)" "$(context_key issue labeled 42 'good first issue')"
assert_registered '.name == "gh issue edit 42 --add-label Bug,good first issue --add-assignee @me,Alice"' "$(context_key issue labeled 42 bug)"

$TEST_SHELL auto/gh.sh pr edit 7 --remove-label=bug --remove-assignee alice
assert_keys "$(context_key pr unassigned 7 alice)" "$(context_key pr unlabeled 7 bug)"

# the api, a label to remove is part of the path
$TEST_SHELL auto/gh.sh api repos/owner/project/issues/5/labels -f 'labels[]=bug' -f 'labels[]=help wanted'
assert_keys "$(both_keys labeled 5 bug)" "$(both_keys labeled 5 'help wanted')"
$TEST_SHELL auto/gh.sh api -X DELETE repos/owner/project/issues/5/labels/help%20wanted
assert_keys "$(both_keys unlabeled 5 'help wanted')"
$TEST_SHELL auto/gh.sh api repos/owner/project/issues/5/assignees -f 'assignees[]=alice'
assert_keys "$(both_keys assigned 5 alice)"
$TEST_SHELL auto/gh.sh api --method DELETE -H 'Accept: application/json' repos/owner/project/issues/5/assignees -f 'assignees[]=alice'
assert_keys "$(both_keys unassigned 5 alice)"

$TEST_SHELL auto/gh.sh issue close 9
assert_keys "$(context_key issue closed 9 '')"
# the context is the one of the request that closes the issue, not the one of the command
assert_registered '.attributes."http.request.header.x-test-field"[0] == "closeIssue"' "$(context_key issue closed 9 '')"
$TEST_SHELL auto/gh.sh pr ready 9 --undo
$TEST_SHELL auto/gh.sh pr edit 9 --add-reviewer bob
assert_keys "$(context_key pr converted_to_draft 9 '')" "$(context_key pr review_requested 9 bob)"

# without a number, it is the pull request of the current or the given branch
$TEST_SHELL auto/gh.sh pr merge --auto --squash
assert_keys "$(context_key pr closed 7 '')"
$TEST_SHELL auto/gh.sh pr ready feature
$TEST_SHELL auto/gh.sh pr merge unknown --auto
$TEST_SHELL auto/gh.sh pr merge https://github.com/other/repo/pull/3 --auto
assert_keys "$(context_key pr ready_for_review 8 '')"

# GraphQL knows pull requests by an id, given as variable, as part of the query, or as part of an input
$TEST_SHELL auto/gh.sh api graphql -F id=PR_Abc -f 'query=mutation($id: ID!) { enablePullRequestAutoMerge(input: { pullRequestId: $id, mergeMethod: SQUASH }) { clientMutationId } }'
assert_keys "$(context_key pr auto_merge_enabled pr_abc '')"
$TEST_SHELL auto/gh.sh api graphql -f 'query=mutation { markPullRequestReadyForReview(input: {pullRequestId: "PR_Abc"}) { clientMutationId } }'
assert_keys "$(context_key pr ready_for_review pr_abc '')"
\printf '{"query":"mutation($input: EnablePullRequestAutoMergeInput!) { enablePullRequestAutoMerge(input: $input) { clientMutationId } }","variables":{"input":{"pullRequestId":"PR_Abc"}}}' >"$dir/input.json"
$TEST_SHELL auto/gh.sh api graphql --input - <"$dir/input.json"
assert_keys "$(context_key pr auto_merge_enabled pr_abc '')"
$TEST_SHELL auto/gh.sh api graphql -f 'query=query { viewer { login } }'
assert_keys

# other repositories do not find the cache of this one, and other commands register nothing
$TEST_SHELL auto/gh.sh issue edit 42 --add-label bug -R other/repo
GH_REPO=other/repo $TEST_SHELL auto/gh.sh issue edit 42 --add-label bug
$TEST_SHELL auto/gh.sh api repos/other/repo/issues/5/labels -f 'labels[]=bug'
$TEST_SHELL auto/gh.sh issue edit 42 --title 'a title' --body text
$TEST_SHELL auto/gh.sh issue comment 42 --body text
$TEST_SHELL auto/gh.sh api repos/owner/project/issues/5/labels
assert_keys

OTEL_PROPAGATORS=none $TEST_SHELL auto/gh.sh issue edit 42 --add-label bug
assert_keys
