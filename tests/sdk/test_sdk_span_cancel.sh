# shellcheck shell=bash
. ./assert.sh
. /usr/bin/opentelemetry_shell_api.sh

otel_init
span_id=$(otel_span_start CLIENT cancelled)
assert_equals 0 $?
otel_span_cancel "$span_id"
assert_equals 0 $?
span_id=$(otel_span_start CLIENT kept)
assert_equals 0 $?
otel_span_end "$span_id"
assert_equals 0 $?
# spans that are still open at shutdown are ended and exported, a cancelled span must not be among them
_otel_sdk_communicate SPAN_AUTO_END
otel_shutdown

span="$(resolve_span)"
assert_equals "kept" "$(echo "$span" | jq -r '.name')"
assert_equals "0" "$(cat "$OTEL_EXPORT_LOCATION" | jq -r 'select(.name == "cancelled") | .name' | wc -l)"
