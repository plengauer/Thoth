# shellcheck shell=bash
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
\cat >"$dir/gh" <<'FAKE'
case "$*" in
  'pr view my-branch '*) echo 9 && exit 0 ;;
  'pr view '*) exit 1 ;;
  'api repos/octocat/hello-world/pulls/9 --jq '*) echo release/1.x cccc && exit 0 ;;
  'api repos/octocat/hello-world/pulls/'*' --jq '*) exit 0 ;;
  'api repos/'*'/merges '*)
    case "$*" in *conflicting*) status='409 Conflict' ;; *) status='201 Created' ;; esac
    printf '* Request to https://api.github.com/repos/octocat/hello-world/merges\n> POST /repos/octocat/hello-world/merges HTTP/1.1\n> Host: api.github.com\n\n{\n  "base": "main",\n  "head": "feature"\n}\n\n< HTTP/1.1 %s\n< Content-Type: application/json\n\n{\n  "sha": "aaaa",\n  "commit": {\n    "tree": {\n      "sha": "bbbb"\n    }\n  }\n}\n\n* Request took 1ms\n' "$status" >&2
    exit 0
    ;;
esac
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
# a merge is also a push of the commit that GitHub creates
assert_equals "opentelemetry context pr closed 9 00
opentelemetry context content push refs/heads/release/1.x cccc 00" "$(gh_keys pr merge 9 --squash)"
assert_equals "opentelemetry context pr closed 9 00
opentelemetry context content push refs/heads/release/1.x cccc 00" "$(gh_keys pr merge -b 12 -A 13 -d my-branch --merge)"
assert_equals "opentelemetry context pr closed 9 00
opentelemetry context content push refs/heads/release/1.x cccc 00" "$(gh_keys api -X PUT repos/octocat/hello-world/pulls/9/merge)"
assert_equals "opentelemetry context content push refs/heads/main aaaa 00" "$(gh_keys api repos/octocat/hello-world/merges -f base=main -f head=feature)"
assert_equals "" "$(gh_keys api repos/octocat/hello-world/merges -f base=main -f head=conflicting)"
assert_equals "" "$(gh_keys api repos/other/repo/merges -f base=main -f head=feature)"
assert_equals "" "$(gh_keys pr merge 9 --repo other/repo)"
assert_equals "" "$(gh_keys pr merge 9 -Rother/repo)"
assert_equals "" "$(gh_keys pr edit my-branch --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --repo other/repo --add-label x)"
assert_equals "" "$(gh_keys issue edit 42 --title title)"
assert_equals "" "$(gh_keys api repos/octocat/hello-world/issues/5/comments -f body=x)"
OTEL_PROPAGATORS=none gh_keys issue close 42 | {
  read -r line || true
  assert_equals "" "$line"
}
