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
    fs.appendFileSync(process.argv[2] + '/requests', JSON.stringify({ method: request.method, path: request.url, traceparent: request.headers.traceparent || null, body: (() => { try { return JSON.parse(body).body; } catch (err) { return body; } })() }) + '\n');
    response.setHeader('content-type', 'application/json');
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
\cat >"$dir"/other.js <<'CLIENT'
fetch(process.env.GITHUB_API_URL + '/repos/octocat/hello-world/actions/runs', { method: 'POST', body: JSON.stringify({ body: 'untouched' }) }).then(response => response.text());
CLIENT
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
  node "$dir"/http.js "$deep"
  assert_context http /repos/octocat/hello-world/issues/42/comments 'from http'
  node "$dir"/other.js
  assert_equals untouched "$(last_body /repos/octocat/hello-world/actions/runs)"
  OTEL_PROPAGATORS=none node "$dir"/http.js
  assert_equals 'from http' "$(last_body /repos/octocat/hello-world/issues/42/comments)"
done
