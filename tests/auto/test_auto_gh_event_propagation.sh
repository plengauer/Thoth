# shellcheck shell=bash
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
\cat >"$dir/gh" <<'FAKE'
printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 200 OK\n\n' >&2
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"
\cat >"$dir/functions.sh" <<'FUNCTIONS'
cache_save() { printf '%s %s\n' "$1" "$(cat "$2"/traceparent | cut -d - -f 1)" >>"$KEYS_FILE"; }
FUNCTIONS
export KEYS_FILE="$dir/keys" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/functions.sh"
: >"$KEYS_FILE"

gh_keys() {
  : >"$KEYS_FILE"
  $TEST_SHELL auto/gh.sh "$@" >/dev/null 2>&1 || true
  \cat "$KEYS_FILE"
}

assert_equals "" "$(GITHUB_REPOSITORY=octocat/hello-world gh_keys issue close 42)"
export GITHUB_ACTIONS=true GITHUB_REPOSITORY=octocat/hello-world OTEL_GITHUB_ACTIONS_RESULTS_URL=http://127.0.0.1:1/
assert_equals "" "$(gh_keys issue close 42)"
export OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token

assert_equals "opentelemetry context issue closed 42 00" "$(gh_keys issue close 42 --comment finished)"
assert_equals "opentelemetry context pr reopened 7 00" "$(gh_keys pr reopen https://github.com/octocat/hello-world/pull/7)"
assert_equals "opentelemetry context pr closed 7 00" "$(gh_keys pr merge '#7' --squash)"
assert_equals "opentelemetry context pr closed 7 00" "$(gh_keys pr merge -s 7)"
assert_equals "opentelemetry context pr closed 7 00" "$(gh_keys pr merge -m 7)"
assert_equals "opentelemetry context pr closed 7 00" "$(gh_keys pr merge -r 7)"
assert_equals "opentelemetry context pr ready_for_review 7 00" "$(gh_keys pr ready 7)"
assert_equals "opentelemetry context pr converted_to_draft 7 00" "$(gh_keys pr ready 7 --undo)"
assert_equals "opentelemetry context issue assigned 42 copilot 00
opentelemetry context issue assigned 42 bob 00
opentelemetry context issue labeled 42 bug_fix 00
opentelemetry context issue unlabeled 42 old 00" "$(gh_keys issue edit 42 --add-assignee @Copilot,@me,bob --add-label 'Bug Fix' --remove-label=old)"
assert_equals "opentelemetry context pr review_requested 7 alice 00
opentelemetry context pr review_request_removed 7 bob 00" "$(gh_keys pr edit 7 --add-reviewer Alice,octocat/team --remove-reviewer bob)"
assert_equals "opentelemetry context issue labeled 5 a 00
opentelemetry context pr labeled 5 a 00" "$(gh_keys api repos/octocat/hello-world/issues/5/labels -f 'labels[]=a')"
assert_equals "opentelemetry context pr closed 8 00" "$(gh_keys api -X PATCH repos/octocat/hello-world/pulls/8 -f state=closed)"
# publishing a draft does not write its notes, so the context is registered for the release
assert_equals "opentelemetry context release published v1.0.0 00" "$(gh_keys release edit v1.0.0 --draft=false)"
assert_equals "opentelemetry context release published v2.0.0 00" "$(gh_keys release edit --notes notes --draft=false v1.0.0 --tag v2.0.0)"
assert_equals "opentelemetry context release published 9 00" "$(gh_keys api -X PATCH repos/octocat/hello-world/releases/9 -F draft=false)"
\printf '{"draft":false,"tag_name":"v3"}' >"$dir/publish.json"
assert_equals "opentelemetry context release published 9 00
opentelemetry context release published v3 00" "$(gh_keys api --method PATCH repos/octocat/hello-world/releases/9 --input "$dir/publish.json")"
assert_equals "" "$(gh_keys release edit v1.0.0 --title title)"
assert_equals "" "$(gh_keys release edit v1.0.0 --draft)"
assert_equals "" "$(gh_keys api repos/octocat/hello-world/releases -F draft=false)"
assert_equals "" "$(gh_keys pr edit my-branch --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --repo other/repo --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --title title)"
assert_equals "" "$(gh_keys api repos/octocat/hello-world/issues/5/comments -f body=x)"
OTEL_PROPAGATORS=none gh_keys issue close 42 | {
  read -r line || true
  assert_equals "" "$line"
}
