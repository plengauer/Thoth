# shellcheck shell=bash
. ./assert.sh
. /usr/bin/opentelemetry_shell_api.sh

outer() { otel_observe echo inner; }

otel_init
OTEL_SHELL_SPAN_KIND_OVERRIDE=CLIENT otel_observe outer
otel_shutdown

span="$(resolve_span '.name == "outer"')"
assert_equals "SpanKind.CLIENT" "$(echo "$span" | jq -r '.kind')"
span="$(resolve_span '.name == "echo inner"')"
assert_equals "SpanKind.INTERNAL" "$(echo "$span" | jq -r '.kind')"
