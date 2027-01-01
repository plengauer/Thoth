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
# like gh with GH_DEBUG=api, log the requests, so that the instrumentation can tell which one writes the body
request() { printf '* Request to https://api.github.com%s\n> %s %s HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 %s OK\n\n' "$2" "$1" "$2" "$3" >&2; }
# all GraphQL requests have the same path, the header is not one of gh, it is for the test to find the span of the request
graphql() { printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n> X-Test-Field: %s\n\nGraphQL query:\n\n%s Name($input: Input!) {\n  %s(input: $input) { id }\n}\nGraphQL variables: {"input":"mutation createIssue("}\n\n< HTTP/2.0 200 OK\n\n{}\n\n' "$2" "$1" "$2" >&2; }
command="$1 $2"
if [ "$command" = 'release create' ] && [ "$3" = v2.0.0 ]; then command='release upload-then-publish'; fi
case "$command" in
  'issue create') graphql query repository && graphql mutation createIssue && graphql mutation updateProjectV2ItemFieldValue ;;
  'issue comment') graphql query repository && graphql mutation addComment ;;
  'issue close') graphql query repository && if [ -n "$body" ]; then graphql mutation addComment; fi && graphql mutation closeIssue ;;
  'pr comment') graphql query repository && graphql mutation addComment ;;
  'pr create') graphql query repository && graphql mutation createPullRequest && graphql mutation requestReviews ;;
  'pr review') graphql query repository && graphql mutation addPullRequestReview ;;
  'release create')
    request POST /repos/octocat/hello-world/releases/generate-notes 200
    request POST /repos/octocat/hello-world/releases 201
    ;;
  'release upload-then-publish')
    request POST /repos/octocat/hello-world/releases 201
    request PATCH /repos/octocat/hello-world/releases/1 200
    ;;
  'release edit')
    request GET /repos/octocat/hello-world/releases/tags/v1.0.0 200
    request PATCH /repos/octocat/hello-world/releases/1 200
    ;;
  api*) request POST "/${2#/}" 201 ;;
  *) request POST /graphql 200 ;;
esac
printf '%s\n' "$body"
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"

normalize_flags() {
  \sed -E 's/(traceparent=00-[0-9a-f]{32}-[0-9a-f]{16})-[0-9a-f]{2}/\1-xx/g'
}

# the context is the one of the gh command, or with a fourth argument, the one of the request that gh sent for it, given by its path (REST API) or the field of its mutation (GraphQL)
assert_context() {
  local span="$(resolve_span ".name == \"$1\"")"
  if [ -n "${4:-}" ]; then local span="$(resolve_span ".parent_id == \"$(\echo "$span" | jq -r '.context.span_id')\" and (.attributes.\"url.path\" == \"$4\" or .attributes.\"http.request.header.x-test-field\"[0] == \"$4\")")"; fi
  local comment="<!-- traceparent=00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)-xx -->"
  if [ -n "$2" ]; then local expected="$(\printf '%s\n\n%s' "$2" "$comment")"; else local expected="$comment"; fi
  assert_equals "$(\printf '%s' "$expected" | normalize_flags)" "$(\printf '%s' "$3" | normalize_flags)"
}

assert_context "gh issue create --title title --body hello" hello "$($TEST_SHELL auto/gh.sh issue create --title title --body hello)" createIssue
# existing context comments are kept, the new one is appended, and extraction uses the last one
assert_context "gh issue comment 42 -b appended <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->" 'appended <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->' "$($TEST_SHELL auto/gh.sh issue comment 42 -b 'appended <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->')" addComment
assert_context "gh issue close 42 --comment closing" closing "$($TEST_SHELL auto/gh.sh issue close 42 --comment closing)" addComment
assert_context "gh pr create --title title --body hello" hello "$($TEST_SHELL auto/gh.sh pr create --title title --body hello)" createPullRequest
assert_context "gh pr review 42 --comment --body hello" hello "$($TEST_SHELL auto/gh.sh pr review 42 --comment --body hello)" addPullRequestReview
# approvals usually have no body, but they may trigger an auto-merge
assert_context "gh pr review 42 --approve" '' "$($TEST_SHELL auto/gh.sh pr review 42 --approve)" addPullRequestReview
assert_context "gh pr review 42 -a --body approved" approved "$($TEST_SHELL auto/gh.sh pr review 42 -a --body approved)" addPullRequestReview
assert_context "gh api repos/octocat/hello-world/pulls/42/reviews -f event=APPROVE" '' "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/pulls/42/reviews -f event=APPROVE)" /repos/octocat/hello-world/pulls/42/reviews
\printf '{"event":"APPROVE"}' >"$dir/approval.json"
assert_context "gh api repos/octocat/hello-world/pulls/43/reviews --input $dir/approval.json" '' "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/pulls/43/reviews --input "$dir/approval.json")" /repos/octocat/hello-world/pulls/43/reviews
# editing sends several mutations at once, so the context is the one of the gh command
assert_context "gh issue edit 42 --body hello" hello "$($TEST_SHELL auto/gh.sh issue edit 42 --body hello)"
\printf 'from file' >"$dir/body"
assert_context "gh pr comment 42 -F $dir/body" 'from file' "$($TEST_SHELL auto/gh.sh pr comment 42 -F "$dir/body")" addComment
assert_context "gh release create v1.0.0 --notes-file -" 'from stdin' "$(\printf 'from stdin' | $TEST_SHELL auto/gh.sh release create v1.0.0 --notes-file -)" /repos/octocat/hello-world/releases
# with generated notes, the context comment is the whole given body, gh and the API put it in front of the generated notes
assert_context "gh release create v1.0.1 --generate-notes" '' "$($TEST_SHELL auto/gh.sh release create v1.0.1 --generate-notes)" /repos/octocat/hello-world/releases
assert_context "gh release create v1.0.2 --generate-notes --notes given" given "$($TEST_SHELL auto/gh.sh release create v1.0.2 --generate-notes --notes given)" /repos/octocat/hello-world/releases
assert_context "gh api repos/octocat/hello-world/releases -f tag_name=v1.0.3 -F generate_release_notes=true" '' "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/releases -f tag_name=v1.0.3 -F generate_release_notes=true)" /repos/octocat/hello-world/releases
assert_context "gh api repos/octocat/hello-world/issues -f title=title -f body=hello" hello "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/issues -f title=title -f body=hello)" /repos/octocat/hello-world/issues
# with assets, gh creates a draft first and publishes it with a PATCH, which is the request that triggers the workflows
assert_context "gh release create v2.0.0 $dir/body --notes assets" assets "$($TEST_SHELL auto/gh.sh release create v2.0.0 "$dir/body" --notes assets)" /repos/octocat/hello-world/releases/1
# gh release edit first looks the release up by its tag, the context is the one of the PATCH that writes the notes
assert_context "gh release edit v1.0.0 --notes edited" edited "$($TEST_SHELL auto/gh.sh release edit v1.0.0 --notes edited)" /repos/octocat/hello-world/releases/1
\printf '{"title":"title","body":"hello"}' >"$dir/input.json"
assert_context "gh api repos/octocat/hello-world/pulls --input $dir/input.json" hello "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/pulls --input "$dir/input.json")" /repos/octocat/hello-world/pulls

assert_equals "" "$($TEST_SHELL auto/gh.sh issue close 42)"
assert_equals "" "$($TEST_SHELL auto/gh.sh release create v1.0.4)"
assert_equals "hello" "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/actions/runs -f body=hello)"
assert_equals "hello" "$(OTEL_PROPAGATORS=none $TEST_SHELL auto/gh.sh issue comment 42 --body hello)"
