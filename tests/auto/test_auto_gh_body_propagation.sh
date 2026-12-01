# shellcheck shell=bash
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
body=''
previous=''
for arg in "$@"; do
  case "$previous" in
    --body | --comment | --notes) body="$arg" ;;
    --body-file | --notes-file) if [ "$arg" != - ]; then body="$(cat "$arg")"; fi ;;
    -f | --raw-field) case "$arg" in body=*) body="${arg#body=}" ;; esac ;;
    --input) if [ "$arg" != - ]; then body="$(jq -r .body "$arg")"; fi ;;
  esac
  previous="$arg"
done
printf '%s\n' "$body"
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"

assert_context() {
  local span="$(resolve_span ".name == \"$1\"")"
  local traceparent="00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)-xx"
  assert_equals "$(\printf '%s\n\n<!-- traceparent=%s -->' "$2" "$traceparent")" "$(\printf '%s' "$3" | \sed -E 's/(traceparent=00-[0-9a-f]{32}-[0-9a-f]{16})-[0-9a-f]{2}/\1-xx/')"
}

assert_context "gh issue create --title title --body hello" hello "$($TEST_SHELL auto/gh.sh issue create --title title --body hello)"
assert_context "gh issue comment 42 -b replaced <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->" replaced "$($TEST_SHELL auto/gh.sh issue comment 42 -b 'replaced <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->')"
assert_context "gh issue close 42 --comment closing" closing "$($TEST_SHELL auto/gh.sh issue close 42 --comment closing)"
\printf 'from file' >"$dir/body"
assert_context "gh pr comment 42 -F $dir/body" 'from file' "$($TEST_SHELL auto/gh.sh pr comment 42 -F "$dir/body")"
assert_context "gh release create v1.0.0 --notes-file -" 'from stdin' "$(\printf 'from stdin' | $TEST_SHELL auto/gh.sh release create v1.0.0 --notes-file -)"
assert_context "gh api repos/octocat/hello-world/issues -f title=title -f body=hello" hello "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/issues -f title=title -f body=hello)"
\printf '{"title":"title","body":"hello"}' >"$dir/input.json"
assert_context "gh api repos/octocat/hello-world/pulls --input $dir/input.json" hello "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/pulls --input "$dir/input.json")"

assert_equals "" "$($TEST_SHELL auto/gh.sh issue close 42)"
assert_equals "hello" "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/actions/runs -f body=hello)"
assert_equals "hello" "$(OTEL_PROPAGATORS=none $TEST_SHELL auto/gh.sh issue comment 42 --body hello)"
