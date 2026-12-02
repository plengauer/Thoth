# shellcheck shell=bash
set -e
. ./assert.sh

if ! type git 1>/dev/null 2>/dev/null; then exit 0; fi

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
\git init -q --bare "$dir/remote.git"
\git init -q "$dir/local"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m first
first="$(\git -C "$dir/local" rev-parse HEAD)"
\git -C "$dir/local" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m second
second="$(\git -C "$dir/local" rev-parse HEAD)"
\mkdir "$dir/spool"

assert_registered() {
  local span="$(resolve_span ".name == \"$1\"")"
  assert_equals "TRACEPARENT=00-$(\echo "$span" | jq -r '.context.trace_id' | cut -d x -f 2)-$(\echo "$span" | jq -r '.context.span_id' | cut -d x -f 2)" "$(cut -d - -f 1-3 "$dir/spool/$2")"
}

# outside of github actions, or without the spool directory of the job-level instrumentation, nothing is registered
GITHUB_ACTIONS=false OTEL_SHELL_GITHUB_PUSH_PROPAGATION_DIR="$dir/spool" $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/a
GITHUB_ACTIONS=true $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/b
assert_equals "" "$(\ls -A "$dir/spool")"

export GITHUB_ACTIONS=true
export OTEL_SHELL_GITHUB_PUSH_PROPAGATION_DIR="$dir/spool"

# dry runs and deletions push no commit
$TEST_SHELL auto/git.sh -C "$dir/local" push -q --dry-run "$dir/remote.git" HEAD:refs/heads/c
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" :refs/heads/a
assert_equals "" "$(\ls -A "$dir/spool")"

# the source of a refspec is registered, the context is the one of the push
$TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD~1:refs/heads/d
assert_equals "$first" "$(\ls -A "$dir/spool")"
assert_registered "git -C $dir/local push -q $dir/remote.git HEAD~1:refs/heads/d" "$first"
\rm "$dir/spool/$first"

# without a refspec, the current branch is pushed
\git -C "$dir/local" push -q -u "$dir/remote.git" HEAD:refs/heads/"$(\git -C "$dir/local" symbolic-ref --short HEAD)"
$TEST_SHELL auto/git.sh -C "$dir/local" push -q
assert_equals "$second" "$(\ls -A "$dir/spool")"
\rm "$dir/spool/$second"

OTEL_PROPAGATORS=none $TEST_SHELL auto/git.sh -C "$dir/local" push -q "$dir/remote.git" HEAD:refs/heads/e
assert_equals "" "$(\ls -A "$dir/spool")"
