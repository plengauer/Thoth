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
\python3 "$(pwd)/auto/fake_actions_cache.py" "$dir" &
server_pid="$!"
trap '\kill "$server_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/port" ]; do \sleep 0.1; done
\touch "$dir/keys"

unset OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN OTEL_GITHUB_ACTIONS_RESULTS_URL GITHUB_ACTIONS
export OTEL_SHELL_GITHUB_FUNCTIONS="$functions"
results_url="http://127.0.0.1:$(\cat "$dir/port")/"

registered_context() {
  local key="opentelemetry context content push $1 $2"
  local hash="$(\printf '%s' "$key" | \sha256sum | \cut -d ' ' -f 1)"
  \zstd -q -d --long=30 -c "$dir/blobs/$hash" | \tar -P -xOf - /tmp/opentelemetry_shell.github.context/"$hash"/"$3"
}

assert_registered() {
  local span="$(resolve_span ".name == \"$1\"")"
  assert_equals "00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(registered_context "$2" "$3" traceparent | cut -d - -f 1-3)"
}

# without the runtime token, without the results url, or without the cache functions of the job-level instrumentation, nothing is registered
OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/a
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b
GITHUB_ACTIONS=true OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url" OTEL_SHELL_GITHUB_FUNCTIONS="$dir/missing.sh" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b2
assert_equals "" "$(\cat "$dir/keys")"

# applications that run git with a reduced environment (renovate only passes on a short list of variables) do not have GITHUB_ACTIONS, only the OTEL_ variables of the instrumentation,
# so everything below runs without it
unset GITHUB_ACTIONS
export OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN=token
export OTEL_GITHUB_ACTIONS_RESULTS_URL="$results_url"

# dry runs, deletions, and only tags push no commit
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --dry-run "$dir/remote.git" HEAD:refs/heads/c
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" :refs/heads/a
\git -C "$dir/local" tag v1
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --tags "$dir/remote.git"
assert_equals "" "$(\cat "$dir/keys")"

# the source of a refspec is registered for the destination ref, the context is the one of the push
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d
assert_equals "opentelemetry context content push refs/heads/d $first" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q $dir/remote.git HEAD~1:refs/heads/d" refs/heads/d "$first"
: >"$dir/keys"

# the same commit pushed to another ref is registered for that ref, and a short destination of a branch is a branch
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d2 +HEAD:short
assert_equals "opentelemetry context content push refs/heads/d2 $first
opentelemetry context content push refs/heads/short $second" "$(\cat "$dir/keys")"
: >"$dir/keys"

# a tag is registered for its ref
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" v1
assert_equals "opentelemetry context content push refs/tags/v1 $second" "$(\cat "$dir/keys")"
: >"$dir/keys"

# without a refspec, the current branch is pushed
branch="$(\git -C "$dir/local" symbolic-ref --short HEAD)"
\git -C "$dir/local" push -q -u "$dir/remote.git" HEAD:refs/heads/"$branch"
$TEST_SHELL auto/git.sh -C "$dir/local" push -q
assert_equals "opentelemetry context content push refs/heads/$branch $second" "$(\cat "$dir/keys")"
assert_registered "git -C $dir/local push -q" refs/heads/"$branch" "$second"
: >"$dir/keys"

OTEL_PROPAGATORS=none $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/e
assert_equals "" "$(\cat "$dir/keys")"
: >"$dir/keys"

# via http, the context is the one of the request that pushes, not the one of the push, which also sends other requests
if ! [ -x "$(\git --exec-path)/git-http-backend" ]; then exit 0; fi
\python3 "$(pwd)/auto/fake_git_http.py" "$dir" &
http_pid="$!"
trap '\kill "$server_pid" "$http_pid" 2>/dev/null; \rm -rf "$dir"' EXIT
while ! [ -s "$dir/http_port" ]; do \sleep 0.1; done
url="http://127.0.0.1:$(\cat "$dir/http_port")/remote.git"
\git -C "$dir/remote.git" config http.receivepack true

registered_span() {
  resolve_span ".context.span_id == \"0x$(registered_context "$1" "$2" traceparent | \cut -d - -f 3)\""
}

requests_of() {
  \jq -r "select(.name != null and .parent_id == \"$1\" and .kind == \"SpanKind.CLIENT\") | .name" "$OTEL_EXPORT_LOCATION" | \sort | \tr '\n' ' '
}

assert_registered_request() {
  local span="$(registered_span "$2" "$3")"
  assert_equals "POST" "$(\echo "$span" | jq -r '.name')"
  assert_equals "SpanKind.CLIENT" "$(\echo "$span" | jq -r '.kind')"
  assert_equals "POST" "$(\echo "$span" | jq -r '.attributes."http.request.method"')"
  assert_equals "/remote.git/git-receive-pack" "$(\echo "$span" | jq -r '.attributes."url.path"')"
  assert_equals "200" "$(\echo "$span" | jq -r '.attributes."http.response.status_code"')"
  assert_equals "application/x-git-receive-pack-request" "$(\echo "$span" | jq -r '.attributes."http.request.header.content-type"[0]')"
  assert_not_equals "4" "$(\echo "$span" | jq -r '.attributes."http.request.header.content-length"[0]')"
  assert_not_equals "null" "$(\echo "$span" | jq -r '.attributes."user_agent.original"')"
  local parent_id="$(resolve_span ".name == \"$1\"" | jq -r '.context.span_id')"
  assert_equals "$parent_id" "$(\echo "$span" | jq -r '.parent_id')"
  assert_equals "$4" "$(requests_of "$parent_id")"
}

$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$url" HEAD:refs/heads/http
assert_registered_request "git -C $dir/local push -q $url HEAD:refs/heads/http" refs/heads/http "$second" "GET POST "

# all refs of a push share the request, and the remote may be the default one
\git -C "$dir/local" config "branch.$branch.remote" http
\git -C "$dir/local" remote add http "$url"
\git -C "$dir/local" config push.default current
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m third
third="$(\git -C "$dir/local" rev-parse HEAD)"
$TEST_SHELL auto/git.sh -C "$dir/local" push
assert_registered_request "git -C $dir/local push" refs/heads/"$branch" "$third" "GET POST "

# a large push is preceded by a probe to the same url
\head -c 3000000 /dev/urandom >"$dir/local/large"
\git -C "$dir/local" add large
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q -m large
large="$(\git -C "$dir/local" rev-parse HEAD)"
$TEST_SHELL auto/git.sh -C "$dir/local" push -q http HEAD:refs/heads/large HEAD~1:refs/heads/large2
assert_registered_request "git -C $dir/local push -q http HEAD:refs/heads/large HEAD~1:refs/heads/large2" refs/heads/large "$large" "GET POST POST "
assert_equals "$(registered_context refs/heads/large "$large" traceparent)" "$(registered_context refs/heads/large2 "$third" traceparent)"

# nothing is pushed (the server has the commit already), but whatever continues the registered context still finds its parent
\git -C "$dir/local" push -q http HEAD:refs/heads/same
$TEST_SHELL auto/git.sh -C "$dir/local" push -q http HEAD:refs/heads/same
span="$(registered_span refs/heads/same "$large")"
assert_equals "git push" "$(\echo "$span" | jq -r '.name')"
assert_equals "null" "$(\echo "$span" | jq -r '.attributes."http.request.method"')"
