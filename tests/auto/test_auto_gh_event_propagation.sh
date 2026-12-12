# shellcheck shell=bash
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 200 OK\n\n' >&2
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"
# the fake of the cache functions of the job-level instrumentation records the key and the context that is saved under it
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

# nothing is saved outside of github actions, or without the runtime token
assert_equals "" "$(GITHUB_REPOSITORY=octocat/hello-world gh_keys issue close 42)"
export GITHUB_ACTIONS=true GITHUB_REPOSITORY=octocat/hello-world ACTIONS_RESULTS_URL=http://127.0.0.1:1/
assert_equals "" "$(gh_keys issue close 42)"
export ACTIONS_RUNTIME_TOKEN=token

assert_equals "opentelemetry context issue closed 42 00" "$(gh_keys issue close 42 --comment finished)"
assert_equals "opentelemetry context pr reopened 7 00" "$(gh_keys pr reopen https://github.com/octocat/hello-world/pull/7)"
assert_equals "opentelemetry context pr closed 7 00" "$(gh_keys pr merge '#7' --squash)"
assert_equals "opentelemetry context pr ready_for_review 7 00" "$(gh_keys pr ready 7)"
assert_equals "opentelemetry context pr converted_to_draft 7 00" "$(gh_keys pr ready 7 --undo)"
# one entry per id, ids are normalized, and the current user and teams cannot be told apart from what the event reports
assert_equals "opentelemetry context issue assigned 42 copilot 00
opentelemetry context issue assigned 42 bob 00
opentelemetry context issue labeled 42 bug_fix 00
opentelemetry context issue unlabeled 42 old 00" "$(gh_keys issue edit 42 --add-assignee @Copilot,@me,bob --add-label 'Bug Fix' --remove-label=old)"
assert_equals "opentelemetry context pr review_requested 7 alice 00
opentelemetry context pr review_request_removed 7 bob 00" "$(gh_keys pr edit 7 --add-reviewer Alice,octocat/team --remove-reviewer bob)"
# the REST API does not tell issues and pull requests apart by their numbers
assert_equals "opentelemetry context issue labeled 5 a 00
opentelemetry context pr labeled 5 a 00" "$(gh_keys api repos/octocat/hello-world/issues/5/labels -f 'labels[]=a')"
assert_equals "opentelemetry context pr closed 8 00" "$(gh_keys api -X PATCH repos/octocat/hello-world/pulls/8 -f state=closed)"
# no number, another repository, or no event
assert_equals "" "$(gh_keys pr edit my-branch --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --repo other/repo --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --title title)"
assert_equals "" "$(gh_keys api repos/octocat/hello-world/issues/5/comments -f body=x)"
OTEL_PROPAGATORS=none gh_keys issue close 42 | {
  read -r line || true
  assert_equals "" "$line"
}
