# shellcheck shell=bash
. /usr/bin/opentelemetry_shell.sh
# like gh.sh, but logs all commands to the sdk, so a test can tell which spans were started, ended, and cancelled
_otel_sdk_communicate() {
  \echo "$(\printf '%s' "$*" | \tr '\n' ' ')" >&7
  case "$1" in SPAN_START | SPAN_END | SPAN_CANCEL) \echo "$@" >>"$SDK_LOG" ;; esac
}
gh "$@"
