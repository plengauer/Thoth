# shellcheck shell=bash
. ./assert.sh
. /usr/bin/opentelemetry_shell_api.sh

otel_init
span_id=$(otel_span_start CLIENT myspan)
assert_equals 0 $?
sleep 3
otel_span_restart "$span_id"
assert_equals 0 $?
sleep 1
otel_span_end "$span_id"
assert_equals 0 $?
otel_shutdown

span="$(resolve_span)"
assert_equals "myspan" "$(echo "$span" | jq -r '.name')"
duration="$(echo "$span" | jq -r '((.end_time | sub("\\.[0-9]+Z?$"; "Z") | fromdate) - (.start_time | sub("\\.[0-9]+Z?$"; "Z") | fromdate))')"
# the 3 seconds before the restart must not be part of the span anymore
if [ "$duration" -ge 3 ]; then
  echo "ASSERT FAILED span duration $duration >= 3" 1>&2
  exit 1
fi
