# shellcheck shell=bash
set -e
. ./assert.sh

dir="$(\mktemp -d)"
trap '\rm -rf "$dir"' EXIT
# the fake has no shebang on purpose, so it is run like the real binary rather than rewritten into an injected shell script
\cat >"$dir/dtctl" <<'FAKE'
echo "extended=${DTCTL_EXTENDED_OBSERVABILITY:-unset} args=$*"
exit "${DTCTL_FAKE_EXIT_CODE:-0}"
FAKE
\chmod +x "$dir/dtctl"
export PATH="$dir:$PATH"

# set for the invocation, but not leaked into the calling shell
assert_equals "extended=1 args=get workflows
after=unset" "$(env -u DTCTL_EXTENDED_OBSERVABILITY $TEST_SHELL auto/dtctl.sh get workflows)"
# always forced to 1
assert_equals "extended=1 args=get workflows
after=0" "$(DTCTL_EXTENDED_OBSERVABILITY=0 $TEST_SHELL auto/dtctl.sh get workflows)"
# the exit code is preserved
exit_code=0
DTCTL_FAKE_EXIT_CODE=3 $TEST_SHELL auto/dtctl.sh version 1>/dev/null || exit_code="$?"
assert_equals 3 "$exit_code"
