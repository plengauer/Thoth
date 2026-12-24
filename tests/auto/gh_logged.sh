# shellcheck shell=bash
. /usr/bin/opentelemetry_shell.sh
# like gh.sh, but logs all commands to the sdk, so a test can tell which spans were started, ended, and cancelled
_otel_sdk_communicate() {
  local command="$(\printf '%s' "$*" | \tr '\n' ' ')"
  \echo "$command" >&7
  case "$1" in SPAN_START | SPAN_END | SPAN_CANCEL) \echo "$@" >>"$SDK_LOG" ;; esac
}
gh "$@"
