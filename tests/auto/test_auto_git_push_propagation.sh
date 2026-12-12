# shellcheck shell=bash
set -e
. ./assert.sh

for command in git python3 curl jq bash sudo zstd; do if ! type "$command" 1>/dev/null 2>/dev/null; then exit 0; fi; done
functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! [ -r "$functions" ] || ! sudo -n true 2>/dev/null; then exit 0; fi

dir="$(\mktemp -d)"
\git init -q --bare "$dir/remote.git"
\git init -q "$dir/local"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m first
first="$(\git -C "$dir/local" rev-parse HEAD)"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m second
second="$(\git -C "$dir/local" rev-parse HEAD)"

# a fake of the actions cache service, it stores uploaded archives by key and lists finalized keys
\mkdir "$dir/blobs"
\cat >"$dir/cache.py" <<'PYTHON'
import http.server, json, os, sys, urllib.parse
directory = sys.argv[1]
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def body(self):
        return self.rfile.read(int(self.headers.get('Content-Length') or 0))
    def reply(self, value):
        data = json.dumps(value).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_POST(self):
        request = json.loads(self.body())
        if self.headers.get('Authorization') != 'Bearer token' or not request.get('version'):
            return self.reply({'ok': False})
        if self.path.endswith('/CreateCacheEntry'):
            return self.reply({'ok': True, 'signed_upload_url': 'http://127.0.0.1:%d/blobs/%s' % (self.server.server_port, urllib.parse.quote(request['key']))})
        if self.path.endswith('/FinalizeCacheEntryUpload'):
            if os.path.getsize(os.path.join(directory, 'blobs', request['key'])) != int(request['size_bytes']):
                return self.reply({'ok': False})
            with open(os.path.join(directory, 'keys'), 'a') as file:
                file.write(request['key'] + '\n')
            return self.reply({'ok': True, 'entry_id': 1})
    def do_PUT(self):
        data = self.body()
        if self.headers.get('x-ms-blob-type') == 'BlockBlob':
            with open(os.path.join(directory, 'blobs', urllib.parse.unquote(self.path.split('/')[-1])), 'wb') as file:
                file.write(data)
        self.send_response(201)
        self.send_header('Content-Length', '0')
        self.end_headers()
server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
with open(os.path.join(directory, 'port'), 'w') as file:
    file.write(str(server.server_port))
server.serve_forever()
PYTHON
\python3 "$dir/cache.py" "$dir" &
server_pid="$!"
trap '\kill "$server_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/port" ]; do \sleep 0.1; done
\touch "$dir/keys"

unset ACTIONS_RUNTIME_TOKEN ACTIONS_RESULTS_URL GITHUB_ACTIONS
export OTEL_SHELL_GITHUB_FUNCTIONS="$functions"
results_url="http://127.0.0.1:$(\cat "$dir/port")/"

registered_context() {
  local key="opentelemetry context content push $1"
  \zstd -q -d --long=30 -c "$dir/blobs/$key" | \tar -P -xOf - /tmp/opentelemetry_shell.github.context/"$(\printf '%s' "$key" | sha256sum | cut -d ' ' -f 1)"/"$2"
}

assert_registered() {
  local span="$(resolve_span ".name == \"$1\"")"
  assert_equals "00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(registered_context "$2" traceparent | cut -d - -f 1-3)"
}

# outside of github actions, without the runtime token, or without the cache functions of the job-level instrumentation, nothing is registered
ACTIONS_RUNTIME_TOKEN=token ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/a
GITHUB_ACTIONS=true ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b
GITHUB_ACTIONS=true ACTIONS_RUNTIME_TOKEN=token ACTIONS_RESULTS_URL="$results_url" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/missing.sh" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b2
assert_equals "" "$(\cat "$dir/keys")"

export GITHUB_ACTIONS=true
export ACTIONS_RUNTIME_TOKEN=token
export ACTIONS_RESULTS_URL="$results_url"

# dry runs, deletions, and only tags push no commit
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --dry-run "$dir/remote.git" HEAD:refs/heads/c
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" :refs/heads/a
\git -C "$dir/local" tag v1
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --tags "$dir/remote.git"
assert_equals "" "$(\cat "$dir/keys")"

# the source of a refspec is registered, the context is the one of the push
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d
assert_equals "opentelemetry context content push $first" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q $dir/remote.git HEAD~1:refs/heads/d" "$first"
: >"$dir/keys"

# without a refspec, the current branch is pushed
\git -C "$dir/local" push -q -u "$dir/remote.git" HEAD:refs/heads/"$(\git -C "$dir/local" symbolic-ref --short HEAD)"
$TEST_SHELL auto/git.sh -C "$dir/local" push -q
assert_equals "opentelemetry context content push $second" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q" "$second"
: >"$dir/keys"

OTEL_PROPAGATORS=none $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/e
assert_equals "" "$(\cat "$dir/keys")"
