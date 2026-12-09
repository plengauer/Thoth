# shellcheck shell=bash
. ./assert.sh
. /usr/bin/opentelemetry_shell_api.sh

export OTEL_DISABLE_RESOURCE_DETECTION=TRUE
export OTEL_RESOURCE_ATTRIBUTES=

otel_init
span_id=$(otel_span_start INTERNAL myspan)
otel_span_end "$span_id"
otel_shutdown

span="$(resolve_span)"
assert_equals "shell" "$(echo "$span" | jq -r '.resource.attributes."telemetry.sdk.language"')"
assert_not_equals "null" "$(echo "$span" | jq -r '.resource.attributes."telemetry.sdk.version"')"
assert_equals "null" "$(echo "$span" | jq -r '.resource.attributes."host.name"')"
assert_not_equals "null" "$(echo "$span" | jq -r '.resource.attributes."process.pid"')"
