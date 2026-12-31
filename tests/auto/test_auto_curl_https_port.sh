# shellcheck shell=bash
set -e
. ./assert.sh

if ! type openssl 1>/dev/null 2>/dev/null; then exit 0; fi

tmp_dir="$(mktemp -d)"
port=38443
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp_dir"/key.pem -out "$tmp_dir"/cert.pem -days 1 -subj /CN=127.0.0.1 2>/dev/null
openssl s_server -accept "$port" -key "$tmp_dir"/key.pem -cert "$tmp_dir"/cert.pem -www 1>/dev/null 2>/dev/null &
server_pid="$!"
trap 'kill "$server_pid" 1> /dev/null 2> /dev/null || true' EXIT
\sleep 1

$TEST_SHELL auto/curl.sh -k https://127.0.0.1:"$port"/tls

span="$(resolve_span '.attributes."url.path" == "/tls"')"
assert_equals "https" "$(\echo "$span" | jq -r '.attributes."url.scheme"')"
assert_equals "https://127.0.0.1:$port/tls" "$(\echo "$span" | jq -r '.attributes."url.full"')"
