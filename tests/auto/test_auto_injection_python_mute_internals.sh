# shellcheck shell=bash
if ! which python3; then exit 0; fi
if ! [ -d /usr/share/opentelemetry_shell/agent.instrumentation.python/"$(python3 --version | cut -d ' ' -f 2 | cut -d . -f -2)" ]; then exit 0; fi
. ./assert.sh

export OTEL_SHELL_CONFIG_MUTE_INTERNALS=TRUE
export OTEL_SHELL_CONFIG_INJECT_DEEP=TRUE
. otel.sh

# the commands are injected, but when internals are muted, neither the command nor the shell that injection wraps it into records a span
echo '
import subprocess
subprocess.run(["/bin/echo", "hello", "world", "muted-run"])
subprocess.run("echo hello world muted-shell", shell=True)
' | python3
assert_equals 0 $?

sleep 5
spans="$(\cat "$OTEL_EXPORT_LOCATION" | \jq -r 'select(.name != null) | .name')"
case "$spans" in
  *muted-run* | *muted-shell*)
    \echo "ASSERT FAILED internal spans were recorded although internals are muted: $spans" 1>&2
    exit 1
    ;;
esac
