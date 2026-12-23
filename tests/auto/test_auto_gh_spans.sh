# shellcheck shell=bash
set -e
. ./assert.sh

# some spans are started before the request they are for is known, all of them must be closed exactly once, by ending them or, if the request never came, by cancelling them
dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
request() { printf '* Request to https://api.github.com%s\n> %s %s HTTP/1.1\n> Host: api.github.com\n\n' "$2" "$1" "$2" >&2; }
graphql() { request POST /graphql && printf 'GraphQL query:\n%s Name($input: Input!) { %s(input: $input) { id } }\nGraphQL variables: {}\n\n' "$1" "$2" >&2; }
response() { printf '< HTTP/2.0 %s OK\n\n{}\n\n* Request took 1ms\n' "$1" >&2; }
for step in $FAKE_REQUESTS; do
  case "$step" in
    rest) request POST /repos/owner/project/releases ;;
    query) graphql query repository ;;
    [0-9]*) response "$step" ;;
    *) graphql mutation "$step" ;;
  esac
done
exit "$FAKE_EXIT_CODE"
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"
export SDK_LOG="$dir/log"

# arguments: the requests and responses, the exit code of gh, the expected number of cancelled spans, and the arguments of gh
assert_no_leak() {
  local requests="$1" exit_code="$2" cancelled="$3"
  shift 3
  : >"$SDK_LOG"
  local actual=0
  FAKE_REQUESTS="$requests" FAKE_EXIT_CODE="$exit_code" $TEST_SHELL auto/gh_logged.sh "$@" 1>/dev/null 2>/dev/null || local actual="$?"
  assert_equals "$exit_code" "$actual"
  local started="$(\grep -c '^SPAN_START ' "$SDK_LOG")"
  # the handles are assigned consecutively, the first one is the span of the script, which is started before the log is
  assert_equals "$(\seq 0 "$started")" "$(\grep -E '^SPAN_(END|CANCEL) ' "$SDK_LOG" | \cut -d ' ' -f 2 | \sort -n)"
  assert_equals "$cancelled" "$(\grep -c '^SPAN_CANCEL ' "$SDK_LOG" || \true)"
}

# the span of a request is cancelled in favor of the one created up front
assert_no_leak 'query 200 createIssue 200' 0 1 issue create --title title --body hello
assert_no_leak 'query 200 closeIssue 200' 0 1 issue close 42
assert_no_leak 'query 200 addComment 200 closeIssue 200' 0 2 issue close 42 --comment bye
# the request fails, or gets no response at all
assert_no_leak 'query 200 createIssue 500' 1 1 issue create --title title --body hello
assert_no_leak 'query 200 createIssue' 1 1 issue create --title title --body hello
# gh gives up before it sends the request
assert_no_leak 'query 404' 1 1 issue create --title title --body hello
assert_no_leak 'query 404' 1 2 issue close 42 --comment bye
assert_no_leak 'query 200 addComment 403' 1 2 issue close 42 --comment bye
assert_no_leak '' 1 1 issue create --title title --body hello
assert_no_leak '' 1 2 pr close 42 --comment bye
assert_no_leak '' 1 1 workflow run build.yml
# commands without such a span, and the ones where the request is known right away
assert_no_leak 'query 200' 0 0 issue view 42
assert_no_leak 'rest 201' 0 0 release create v1.0.0 --notes hello
