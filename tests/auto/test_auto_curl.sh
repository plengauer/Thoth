# shellcheck shell=bash
set -e
. ./assert.sh

$TEST_SHELL auto/curl.sh http://www.google.com/

span="$(resolve_span '.name == "curl http://www.google.com/"')"
assert_equals "curl http://www.google.com/" "$(\echo "$span" | jq -r '.name')"
assert_equals "SpanKind.INTERNAL" "$(\echo "$span" | jq -r '.kind')"
assert_equals "0" "$(\echo "$span" | jq -r '.attributes."shell.command.exit_code"')"

span="$(resolve_span '.name == "GET"')"
assert_equals "SpanKind.CLIENT" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.parent_id')"
assert_equals "UNSET" "$(\echo "$span" | jq -r '.status.status_code')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."network.protocol.name"')"
assert_equals "tcp" "$(\echo "$span" | jq -r '.attributes."network.transport"')"
assert_equals "http://www.google.com:80/" "$(\echo "$span" | jq -r '.attributes."url.full"')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."url.scheme"')"
assert_equals "/" "$(\echo "$span" | jq -r '.attributes."url.path"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."url.query"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."user_agent.original"')"
assert_equals "200" "$(\echo "$span" | jq -r '.attributes."http.response.status_code"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."http.response.header.content-type"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.address"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.port"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."http.request.body.size"')"

$TEST_SHELL auto/curl.sh https://www.google.de/index.html https://www.google.de/index http://www.bing.com

span="$(resolve_span '.attributes."url.path" == "/index.html"')"
assert_equals "GET" "$(\echo "$span" | jq -r '.name')"
assert_equals "SpanKind.CLIENT" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.parent_id')"
assert_equals "UNSET" "$(\echo "$span" | jq -r '.status.status_code')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."network.protocol.name"')"
assert_equals "tcp" "$(\echo "$span" | jq -r '.attributes."network.transport"')"
assert_equals "https://www.google.de:443/index.html" "$(\echo "$span" | jq -r '.attributes."url.full"')"
assert_equals "https" "$(\echo "$span" | jq -r '.attributes."url.scheme"')"
assert_equals "/index.html" "$(\echo "$span" | jq -r '.attributes."url.path"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."url.query"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."user_agent.original"')"
assert_equals "200" "$(\echo "$span" | jq -r '.attributes."http.response.status_code"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."http.response.header.content-type"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.address"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.port"')"

span="$(resolve_span '.attributes."url.path" == "/index"')"
assert_equals "GET" "$(\echo "$span" | jq -r '.name')"
assert_equals "SpanKind.CLIENT" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.parent_id')"
assert_equals "ERROR" "$(\echo "$span" | jq -r '.status.status_code')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."network.protocol.name"')"
assert_equals "tcp" "$(\echo "$span" | jq -r '.attributes."network.transport"')"
assert_equals "https://www.google.de:443/index" "$(\echo "$span" | jq -r '.attributes."url.full"')"
assert_equals "https" "$(\echo "$span" | jq -r '.attributes."url.scheme"')"
assert_equals "/index" "$(\echo "$span" | jq -r '.attributes."url.path"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."url.query"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."user_agent.original"')"
assert_equals "404" "$(\echo "$span" | jq -r '.attributes."http.response.status_code"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."http.response.header.content-type"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.address"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.port"')"

span="$(resolve_span '.attributes."server.address" == "www.bing.com"')"
assert_equals "GET" "$(\echo "$span" | jq -r '.name')"
assert_equals "SpanKind.CLIENT" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.parent_id')"
assert_equals "UNSET" "$(\echo "$span" | jq -r '.status.status_code')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."network.protocol.name"')"
assert_equals "tcp" "$(\echo "$span" | jq -r '.attributes."network.transport"')"
assert_equals "http://www.bing.com:80/" "$(\echo "$span" | jq -r '.attributes."url.full"')"
assert_equals "http" "$(\echo "$span" | jq -r '.attributes."url.scheme"')"
assert_equals "/" "$(\echo "$span" | jq -r '.attributes."url.path"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."url.query"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."user_agent.original"')"
assert_equals "200" "$(\echo "$span" | jq -r '.attributes."http.response.status_code"')"
# assert_not_equals null "$(\echo "$span" | jq -r '.attributes."http.response.header.content-type"')" # bing often doesnt reply with content-type header
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.address"')"
assert_not_equals null "$(\echo "$span" | jq -r '.attributes."network.peer.port"')"

for options in "-v" "--verbose" "-sv" "-vs"; do
  assert_not_equals "0" "$($TEST_SHELL auto/curl.sh "$options" http://www.google.com/ 2>&1 >/dev/null | \grep -c '^< ')"
  assert_not_equals "0" "$($TEST_SHELL auto/curl.sh http://www.google.com/ "$options" 2>&1 >/dev/null | \grep -c '^< ')"
done
assert_equals "0" "$($TEST_SHELL auto/curl.sh -s -H "x: -v " -o/dev/null http://www.google.com/ 2>&1 >/dev/null | \grep -c '^< ')"

$TEST_SHELL auto/curl.sh -H 'Cookie: session=secret' 'http://www.google.com/?cookie'

span="$(resolve_span '.attributes."url.query" == "cookie"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."http.request.header.host"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."http.request.header.cookie"')"
assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."http.response.header.content-type"')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."http.response.header.set-cookie"')"
