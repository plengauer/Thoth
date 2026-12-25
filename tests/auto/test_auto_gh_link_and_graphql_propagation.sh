# shellcheck shell=bash
# shellcheck disable=SC2016 # the variables in single quotes are the ones of GraphQL
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/gh" <<'FAKE'
printf '* Request to https://api.github.com/graphql\n> POST /graphql HTTP/1.1\n> Host: api.github.com\n\n< HTTP/1.1 200 OK\n\n' >&2
input=''
previous=''
for arg in "$@"; do
  if [ "$previous" = --input ]; then input="$arg"; fi
  previous="$arg"
done
if [ -n "$input" ]; then cat "$input"; else printf '%s\n' "$@"; fi
FAKE
\chmod +x "$dir/gh"
export PATH="$dir:$PATH"

normalize() {
  \sed -E 's/<!-- traceparent=00-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2} -->/CONTEXT/g'
}

# the arguments of the command, or the content of its input file, compared as lines
assert_request() {
  local expected="$1"
  shift
  assert_equals "$expected" "$($TEST_SHELL auto/gh.sh "$@" | normalize)"
}

unset GITHUB_ACTIONS GITHUB_REPOSITORY GITHUB_RUN_ID GITHUB_RUN_ATTEMPT GITHUB_SERVER_URL
assert_request "$(\printf '%s\n' api repos/octocat/hello-world/statuses/abc -f state=success)" api repos/octocat/hello-world/statuses/abc -f state=success
export GITHUB_ACTIONS=true GITHUB_REPOSITORY=octocat/hello-world GITHUB_RUN_ID=1 GITHUB_RUN_ATTEMPT=2
url=https://github.com/octocat/hello-world/actions/runs/1/attempts/2

# statuses and check runs without a link get the one of the run
assert_request "$(\printf '%s\n' api repos/octocat/hello-world/statuses/abc -f state=success --raw-field target_url=$url)" api repos/octocat/hello-world/statuses/abc -f state=success
assert_request "$(\printf '%s\n' api -X POST '/repos/{owner}/{repo}/check-runs' -f name=check --raw-field details_url=$url)" api -X POST '/repos/{owner}/{repo}/check-runs' -f name=check
\printf '{"state":"success"}' >"$dir/status.json"
assert_equals "$url" "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/statuses/abc --input "$dir/status.json" | jq -r .target_url)"
assert_equals "$url" "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/statuses/abc --input - <"$dir/status.json" | jq -r .target_url)"
\printf '{"state":"success","target_url":"https://example.com"}' >"$dir/status.json"
assert_equals https://example.com "$($TEST_SHELL auto/gh.sh api repos/octocat/hello-world/statuses/abc --input "$dir/status.json" | jq -r .target_url)"
# existing links are kept, and reading and other repositories are left alone
for arguments in 'repos/octocat/hello-world/statuses/abc -f target_url=https://example.com' 'repos/octocat/hello-world/statuses/abc -ftarget_url=https://example.com' 'repos/octocat/hello-world/commits/abc/check-runs -X GET -f filter=all' 'repos/octocat/hello-world/commits/abc/check-runs' 'repos/someone/else/statuses/abc -f state=success'; do
  # shellcheck disable=SC2086 # the arguments are split on purpose
  assert_request "$(\printf '%s\n' api $arguments)" api $arguments
done

# approvals via GraphQL, with the input given as object or as variable, and with and without a body
assert_request "$(\printf '%s\n' api graphql -f 'query=mutation($id: ID!) { addPullRequestReview(input: { body: "CONTEXT", pullRequestId: $id, event: APPROVE }) { clientMutationId } }' -F id=PR_1)" \
  api graphql -f 'query=mutation($id: ID!) { addPullRequestReview(input: { pullRequestId: $id, event: APPROVE }) { clientMutationId } }' -F id=PR_1
assert_request "$(\printf '%s\n' api graphql '--raw-field=query=mutation { submitPullRequestReview(input: {event: APPROVE, body: "say \"hi\"\n\nCONTEXT"}) { clientMutationId } }')" \
  api graphql '-fquery=mutation { submitPullRequestReview(input: {event: APPROVE, body: "say \"hi\""}) { clientMutationId } }'
query='query=mutation($event: PullRequestReviewEvent, $text: String) { addPullRequestReview(input: {event: $event, body: $text}) { clientMutationId } }'
assert_request "$(\printf '%s\n' api graphql -f "$query" -f 'text=hello

CONTEXT' -f event=APPROVE)" api graphql -f "$query" -f text=hello -f event=APPROVE
assert_request "$(\printf '%s\n' api graphql -f "$query" -f event=APPROVE --raw-field text=CONTEXT)" api graphql -f "$query" -f event=APPROVE
\printf '{"query":"mutation($input: AddPullRequestReviewInput!) { addPullRequestReview(input: $input) { clientMutationId } }","variables":{"input":{"event":"APPROVE"}}}' >"$dir/approval.json"
assert_equals CONTEXT "$($TEST_SHELL auto/gh.sh api graphql --input "$dir/approval.json" | jq -r .variables.input.body | normalize)"
assert_equals CONTEXT "$($TEST_SHELL auto/gh.sh api graphql --input - <"$dir/approval.json" | jq -r .variables.input.body | normalize)"
# everything else is left alone: no approval, a default value, a body from a file, and anything too complex to be rewritten safely
assert_request "$(\printf '%s\n' api graphql -f "$query" -f event=COMMENT)" api graphql -f "$query" -f event=COMMENT
assert_request "$(\printf '%s\n' api graphql -f "$query" -f event=APPROVE -F "text=@$dir/status.json")" api graphql -f "$query" -f event=APPROVE -F "text=@$dir/status.json"
for query in 'query=query { viewer { login } }' 'query=mutation($text: String = "default") { addPullRequestReview(input: {event: APPROVE, body: $text}) { clientMutationId } }' 'query=mutation { addPullRequestReview(input: {event: APPROVE, body: """block"""}) { clientMutationId } }' 'query=mutation { addPullRequestReview(input: {event: APPROVE, threads: [{body: "a"}]}) { clientMutationId } }'; do
  assert_request "$(\printf '%s\n' api graphql -f "$query")" api graphql -f "$query"
done
