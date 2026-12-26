# shellcheck shell=bash
. ./assert.sh
file="$(mktemp)"
export OTEL_REMOTE_SDK_FD=8
. /usr/bin/opentelemetry_shell_api.sh

otel_init
exec 7>"$file"
span_id=$(otel_span_start CLIENT myspan)
assert_equals 0 $?
otel_span_end "$span_id"
assert_equals 0 $?
echo mine >&7
exec 7>&-
otel_shutdown

span="$(resolve_span)"
assert_equals "myspan" "$(echo "$span" | jq -r '.name')"
assert_equals "mine" "$(cat "$file")"
