# shellcheck shell=bash
. ./assert.sh
export OTEL_SHELL_SDK_STDERR_REDIRECT="$(mktemp)"
. /usr/bin/opentelemetry_shell_api.sh

export TRACEPARENT=00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-00
otel_init
span_id=$(otel_span_start INTERNAL myspan)
assert_equals 0 $?
otel_span_attribute "$span_id" key=value
otel_span_activate "$span_id"
assert_ends_with "-00" "$TRACEPARENT"
assert_equals "$span_id" "$(otel_span_current)"
otel_span_deactivate "$span_id"
otel_span_end "$span_id"
otel_shutdown

sleep 5
assert_equals "" "$(cat "$OTEL_SHELL_SDK_STDERR_REDIRECT")"
assert_equals "" "$(cat "$OTEL_EXPORT_LOCATION")"
