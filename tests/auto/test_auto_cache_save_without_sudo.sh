# shellcheck shell=bash
set -e
. ./assert.sh

for command in python3 curl jq bash zstd tar; do if ! type "$command" 1>/dev/null 2>/dev/null; then exit 0; fi; done
functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! [ -r "$functions" ]; then exit 0; fi

dir="$(\mktemp -d)"
\mkdir "$dir/blobs" "$dir/bin" "$dir/payload"
\python3 "$(pwd)/auto/fake_actions_cache.py" "$dir" &
server_pid="$!"
trap '\kill "$server_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/port" ]; do \sleep 0.1; done
\touch "$dir/keys"

# a sudo that always fails, like in containers without it, cache_save must not need it
\printf '#!/bin/sh\necho "sudo must not be used" >&2\nexit 1\n' >"$dir/bin/sudo"
\chmod +x "$dir/bin/sudo"

\printf 'hello\n' >"$dir/payload/value"
export ACTIONS_RUNTIME_TOKEN=token
export ACTIONS_RESULTS_URL="http://127.0.0.1:$(\cat "$dir/port")/"
PATH="$dir/bin:$PATH" bash -c '. "$1" && cache_save "$2" "$3"' bash "$functions" "test key" "$dir/payload"
assert_equals "test key" "$(\cat "$dir/keys")"
hash="$(\printf '%s' 'test key' | \sha256sum | \cut -d ' ' -f 1)"
assert_equals "hello" "$(\zstd -q -d --long=30 -c "$dir/blobs/$hash" | \tar -P -xOf - "$dir/payload/value")"

# globs are expanded by the caller's own user
PATH="$dir/bin:$PATH" bash -c '. "$1" && cache_save "$2" "$3"' bash "$functions" "glob key" "$dir/payload/v*"
assert_equals "test key
glob key" "$(\cat "$dir/keys")"
