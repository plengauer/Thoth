# shellcheck shell=bash
. /usr/bin/opentelemetry_shell.sh
dtctl "$@"
exit_code="$?"
echo "after=${DTCTL_EXTENDED_OBSERVABILITY:-unset}"
exit "$exit_code"
