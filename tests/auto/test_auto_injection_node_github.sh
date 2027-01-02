# shellcheck shell=bash
if ! type node; then exit 0; fi
if ! [ -d /usr/share/opentelemetry_shell/agent.instrumentation.node/"$(node -v | tr -d v | cut -d . -f 1)"/node_modules ]; then exit 0; fi
. ./assert.sh

dir="$(mktemp -d)"
\cat >"$dir"/server.js <<'SERVER'
const fs = require('fs');
const server = require('http').createServer((request, response) => {
  let body = '';
  request.on('data', data => body += data);
  request.on('end', () => {
    fs.appendFileSync(process.argv[2] + '/requests', JSON.stringify({ method: request.method, path: request.url, traceparent: request.headers.traceparent || null, text: body, body: (() => { try { return JSON.parse(body).body; } catch (err) { return body; } })() }) + '\n');
    response.setHeader('content-type', 'application/json');
    const sha = character => character.repeat(40);
    const lookups = {
      '/repos/octocat/hello-world/pulls/9': { merged: true, merge_commit_sha: sha('c'), base: { ref: 'release/1.x' } },
      '/repos/octocat/hello-world/commits/feature%2Fx': { sha: sha('e') },
      '/repos/octocat/hello-world/commits?per_page=100&sha=main': [ { sha: sha('f'), parents: [ { sha: sha('d') } ] }, { sha: sha('d'), parents: [ { sha: sha('0') }, { sha: sha('e') } ] } ]
    };
    if (request.method == 'GET' && lookups[request.url]) return response.end(request.headers.authorization == 'token secret' ? JSON.stringify(lookups[request.url]) : '{}');
    if (request.url.endsWith('/merges')) response.statusCode = 201;
    if (request.url.endsWith('/pulls/8/merge')) response.statusCode = 405;
    response.end('{}');
  });
}).listen(0, '127.0.0.1', () => fs.writeFileSync(process.argv[2] + '/port', String(server.address().port)));
SERVER
\cat >"$dir"/fetch.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/issues', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ title: 'title', body: 'from fetch <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->' }) }).then(response => response.text());
CLIENT
\cat >"$dir"/http.js <<'CLIENT'
const body = JSON.stringify({ body: 'from http' });
const request = require('http').request(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/issues/42/comments', { method: 'POST', headers: { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) } }, response => response.resume());
request.end(body);
CLIENT
\cat >"$dir"/release.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/releases', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ tag_name: 'v1.0.0', generate_release_notes: true }) }).then(response => response.text());
CLIENT
\cat >"$dir"/approve.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/pulls/42/reviews', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ event: 'APPROVE' }) }).then(response => response.text());
CLIENT
\cat >"$dir"/other.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/actions/runs', { method: 'POST', body: JSON.stringify({ body: 'untouched' }) }).then(response => response.text());
CLIENT
\cat >"$dir"/labels.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/issues/42/labels', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ labels: [ 'Bug Fix', 'Other' ] }) }).then(response => response.text());
CLIENT
\cat >"$dir"/assign.js <<'CLIENT'
const body = JSON.stringify({ reviewers: [ 'Alice', 'org/team' ] });
const request = require('http').request(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/pulls/7/requested_reviewers', { method: 'POST', headers: { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) } }, response => response.resume());
request.end(body);
CLIENT
\cat >"$dir"/close.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/issues/5', { method: 'PATCH', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ state: 'closed' }) }).then(response => response.text());
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/issues/5/labels/wontfix', { method: 'DELETE' }).then(response => response.text());
CLIENT
\cat >"$dir"/refs.js <<'CLIENT'
const sha = (character) => character.repeat(40);
const api = process.env.GITHUB_API_URL + '/repos/octocat/hello-world/git/refs';
const other = process.env.GITHUB_API_URL + '/repos/someone/else/git/refs';
const headers = { 'content-type': 'application/json' };
(async () => {
  await fetch(api, { method: 'POST', headers, body: JSON.stringify({ ref: 'refs/heads/new', sha: sha('a') }) }).then(response => response.text());
  const body = JSON.stringify({ sha: sha('B'), force: true });
  await new Promise(resolve => {
    const request = require('http').request(api + '/heads/existing', { method: 'PATCH', headers: { ...headers, 'content-length': Buffer.byteLength(body) } }, response => { response.resume(); response.on('end', resolve); });
    request.end(body);
  });
  await fetch(api + '/heads/invalid', { method: 'PATCH', headers, body: JSON.stringify({ sha: 'not-a-sha' }) }).then(response => response.text());
  await fetch(other, { method: 'POST', headers, body: JSON.stringify({ ref: 'refs/heads/foreign', sha: sha('c') }) }).then(response => response.text());
  await fetch(api + '/heads/existing', { method: 'GET' }).then(response => response.text());
})();
CLIENT
\cat >"$dir"/merges.js <<'CLIENT'
const api = process.env.GITHUB_API_URL + '/repos/octocat/hello-world';
const headers = { 'content-type': 'application/json', authorization: 'token secret' };
const via_fetch = (method, url, json) => fetch(url, { method, headers, body: json && JSON.stringify(json) }).then(response => response.text());
const via_http = (method, url, json) => new Promise(resolve => {
  const body = JSON.stringify(json);
  require('http').request(url, { method, headers: { ...headers, 'content-length': Buffer.byteLength(body) } }, response => { response.resume(); response.on('end', resolve); }).end(body);
});
(async () => {
  const send = process.argv[2] == 'http' ? via_http : via_fetch;
  await send('PUT', api + '/pulls/9/merge', { merge_method: 'squash' });
  await send('POST', api + '/merges', { base: 'main', head: 'feature/x' });
  await send('PUT', api + '/pulls/8/merge', { merge_method: 'squash' });
  await send('POST', process.env.GITHUB_API_URL + '/repos/someone/else/merges', { base: 'main', head: 'feature/x' });
})();
CLIENT
\cat >"$dir"/graphql.js <<'CLIENT'
const url = process.env.GITHUB_API_URL;
const headers = { 'content-type': 'application/json' };
const post = (path, body) => fetch(url + path, { method: 'POST', headers, body: JSON.stringify(body) }).then(response => response.text());
const post_http = (path, body) => new Promise(resolve => {
  const text = JSON.stringify(body);
  const request = require('http').request(url + path, { method: 'POST', headers: { ...headers, 'content-length': Buffer.byteLength(text) } }, response => { response.resume(); response.on('end', resolve); });
  request.end(text);
});
const review = 'mutation($input: AddPullRequestReviewInput!) { addPullRequestReview(input: $input) { clientMutationId } }';
(async () => {
  await post('/graphql', { query: 'mutation($id: ID!) { enablePullRequestAutoMerge(input: { pullRequestId: $id, mergeMethod: SQUASH }) { clientMutationId } }', variables: { id: 'PR_Abc' } });
  await post_http('/graphql', { query: 'mutation { markPullRequestReadyForReview(input: {pullRequestId: "PR_Def"}) { clientMutationId } }' });
  await post('/graphql', { query: review, variables: { input: { event: 'APPROVE' } } });
  await post_http('/graphql', { query: 'mutation { addPullRequestReview(input: { pullRequestId: "PR_1", event: APPROVE }) { clientMutationId } }' });
  await post('/graphql', { query: 'mutation { submitPullRequestReview(input: {event: APPROVE, body: "hi"}) { clientMutationId } }' });
  await post('/graphql', { query: 'mutation($event: E, $text: String) { addPullRequestReview(input: {event: $event, body: $text}) { clientMutationId } }', variables: { event: 'APPROVE', text: 'hi' } });
  await post('/graphql', { query: review, variables: { input: { event: 'COMMENT' } } });
  await post('/graphql', { query: 'query { viewer { login } }' });
  await post('/repos/octocat/hello-world/statuses/abc', { state: 'success' });
  await post_http('/repos/octocat/hello-world/check-runs', { name: 'check' });
  await post('/repos/octocat/hello-world/statuses/abc', { state: 'success', target_url: 'https://example.com' });
  await post('/repos/someone/else/statuses/abc', { state: 'success' });
})();
CLIENT
\cat >"$dir"/functions.sh <<'FUNCTIONS'
cache_save() { printf '%s %s\n' "$1" "$(cat "$2"/traceparent)" >>"$KEYS_FILE"; }
FUNCTIONS
node "$dir"/server.js "$dir" &
server_pid="$!"
trap 'kill "$server_pid"; rm -rf "$dir"' EXIT
while ! [ -s "$dir"/port ]; do sleep 1; done
export GITHUB_API_URL=http://127.0.0.1:"$(cat "$dir"/port)"

. otel.sh

last_body() {
  jq -rs --arg path "$1" '[.[] | select(.path == $path)] | last | .body' "$dir"/requests
}

last_traceparent() {
  jq -rs --arg path "$1" '[.[] | select(.path == $path)] | last | .traceparent' "$dir"/requests
}

assert_context() {
  local span="$(resolve_span ".name == \"node $dir/$1.js $deep\"")"
  local body="$(last_body "$2")"
  assert_equals "$3" "$(\printf '%s' "$body" | head -n 1)"
  assert_equals "$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)" "$(\printf '%s' "$body" | tail -n 1 | sed -n 's/^<!-- traceparent=00-\([0-9a-f]*\)-[0-9a-f]*-[0-9a-f]* -->$/\1/p')"
  # with deep instrumentation, the request is a span of its own, and its context (sent as header by the instrumentation) is the one in the comment
  if [ "$deep" = TRUE ]; then assert_equals "$(last_traceparent "$2")" "$(\printf '%s' "$body" | tail -n 1 | sed -n 's/^<!-- traceparent=\([0-9a-f-]*\) -->$/\1/p')"; fi
}

for deep in FALSE TRUE; do
  export OTEL_SHELL_CONFIG_INJECT_DEEP="$deep"
  rm -f "$dir"/requests
  node "$dir"/fetch.js "$deep"
  assert_context fetch /repos/octocat/hello-world/issues 'from fetch <!-- traceparent=00-ffffffffffffffffffffffffffffffff-ffffffffffffffff-01 -->'
  node "$dir"/release.js "$deep"
  assert_context release /repos/octocat/hello-world/releases "$(last_body /repos/octocat/hello-world/releases | grep '^<!-- traceparent=')"
  assert_equals 1 "$(last_body /repos/octocat/hello-world/releases | grep -c .)"
  node "$dir"/approve.js "$deep"
  assert_context approve /repos/octocat/hello-world/pulls/42/reviews "$(last_body /repos/octocat/hello-world/pulls/42/reviews | grep '^<!-- traceparent=')"
  node "$dir"/http.js "$deep"
  assert_context http /repos/octocat/hello-world/issues/42/comments 'from http'
  node "$dir"/other.js
  assert_equals untouched "$(last_body /repos/octocat/hello-world/actions/runs)"
  OTEL_PROPAGATORS=none node "$dir"/http.js
  assert_equals 'from http' "$(last_body /repos/octocat/hello-world/issues/42/comments)"
done

export GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token OTEL_GITHUB_ACTIONS_RESULTS_URL=http://127.0.0.1:1/ GITHUB_REPOSITORY=octocat/hello-world
export OTEL_SHELL_GITHUB_FUNCTIONS="$dir"/functions.sh KEYS_FILE="$dir"/keys
for deep in FALSE TRUE; do
  export OTEL_SHELL_CONFIG_INJECT_DEEP="$deep"
  : >"$dir"/keys
  node "$dir"/labels.js
  node "$dir"/assign.js
  node "$dir"/close.js
  assert_equals "$(\printf '%s\n' \
    'opentelemetry context issue closed 5' 'opentelemetry context pr closed 5' \
    'opentelemetry context issue labeled 42 bug_fix' 'opentelemetry context pr labeled 42 bug_fix' \
    'opentelemetry context issue labeled 42 other' 'opentelemetry context pr labeled 42 other' \
    'opentelemetry context issue unlabeled 5 wontfix' 'opentelemetry context pr unlabeled 5 wontfix' \
    'opentelemetry context pr review_requested 7 alice' | sort)" "$(cut -d ' ' -f 1-6 "$dir"/keys | sed 's/ 00-.*//' | sort)"
done

# the sha of a ref that is created or moved via the API is the one of the push, the registered key is the ref and the sha
for deep in FALSE TRUE; do
  export OTEL_SHELL_CONFIG_INJECT_DEEP="$deep"
  : >"$dir"/keys
  rm -f "$dir"/requests
  node "$dir"/refs.js
  assert_equals "$(\printf '%s\n' "opentelemetry context content push refs/heads/new $(\printf 'a%.0s' $(seq 40))" "opentelemetry context content push refs/heads/existing $(\printf 'b%.0s' $(seq 40))" | sort)" "$(sed 's/ 00-.*//' "$dir"/keys | sort)"
done

# the commit of a merge is created by GitHub, so it is looked up after the merge, the context is still the one of the request that did the merge
for deep in FALSE TRUE; do
  export OTEL_SHELL_CONFIG_INJECT_DEEP="$deep"
  for client in fetch http; do
    : >"$dir"/keys
    rm -f "$dir"/requests
    node "$dir"/merges.js "$client"
    assert_equals "$(\printf '%s\n' 'opentelemetry context pr closed 8' 'opentelemetry context pr closed 9' "opentelemetry context content push refs/heads/release/1.x $(\printf 'c%.0s' $(seq 40))" "opentelemetry context content push refs/heads/main $(\printf 'd%.0s' $(seq 40))" | sort)" "$(sed 's/ 00-.*//' "$dir"/keys | sort)"
    if [ "$deep" = TRUE ] && [ "$client" = fetch ]; then
      assert_equals "$(last_traceparent /repos/octocat/hello-world/pulls/9/merge)" "$(grep release/1.x "$dir"/keys | cut -d ' ' -f 7)"
      assert_equals "$(last_traceparent /repos/octocat/hello-world/merges)" "$(grep refs/heads/main "$dir"/keys | cut -d ' ' -f 7)"
    fi
  done
done

# changes of pull requests via GraphQL are registered with its id, approvals get a comment in their body, and statuses and check runs a link to the run
export GITHUB_RUN_ID=1 GITHUB_RUN_ATTEMPT=2
unset GITHUB_SERVER_URL
for deep in FALSE TRUE; do
  export OTEL_SHELL_CONFIG_INJECT_DEEP="$deep"
  : >"$dir"/keys
  rm -f "$dir"/requests
  node "$dir"/graphql.js
  assert_equals "$(\printf '%s\n' 'opentelemetry context pr auto_merge_enabled pr_abc' 'opentelemetry context pr ready_for_review pr_def')" "$(sed 's/ 00-.*//' "$dir"/keys | sort)"
  assert_equals "$(\printf '%s\n' \
    '{"input":{"event":"APPROVE","body":"CONTEXT"}}' \
    'mutation { addPullRequestReview(input: { body: "CONTEXT", pullRequestId: "PR_1", event: APPROVE }) { clientMutationId } }' \
    'mutation { submitPullRequestReview(input: {event: APPROVE, body: "hi\n\nCONTEXT"}) { clientMutationId } }' \
    '{"event":"APPROVE","text":"hi\n\nCONTEXT"}' \
    '{"input":{"event":"COMMENT"}}' \
    'query { viewer { login } }')" "$(jq -r 'select(.path == "/graphql") | .text | fromjson | if .variables then (.variables | tojson) else .query end' "$dir"/requests | tail -n 6 | sed -E 's/<!-- traceparent=[0-9a-f-]+ -->/CONTEXT/')"
  assert_equals "$(\printf '%s\n' https://github.com/octocat/hello-world/actions/runs/1/attempts/2 https://github.com/octocat/hello-world/actions/runs/1/attempts/2 https://example.com null)" "$(jq -r 'select(.path | startswith("/repos/")) | .text | fromjson | .target_url // .details_url' "$dir"/requests)"
done
