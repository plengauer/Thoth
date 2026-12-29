#!/bin/false
# shellcheck shell=bash

# Observes the error output of a command as logs.
# It runs the command, passes every line of stderr on untouched, and records each one as a log record of the current trace.

_otel_call_and_record_logs() {
  local call_command="$1"
  shift
  # shellcheck disable=SC2153 # TRACEPARENT is a different variable than the lowercase local
  local traceparent="${TRACEPARENT:-}"
  local b3="${B3:-}"
  # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
  local stderr_logs="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.stderr.logs.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$stderr_logs"
  while IFS=$'\n' \read -r line; do
    _otel_log_record "$traceparent" "$b3" auto 0 "$line"
    \printf '%s\n' "$line" >&2
  done <"$stderr_logs" 1>/dev/null &
  local exit_code=0
  $call_command "$@" 2>"$stderr_logs" || local exit_code="$?"
  # we accept, by not waiting for the background job above, that there is slight chance of the last few lines of stderr may be interleaved with the next few lines of the parent.
  # alternatively, we would have to wait, but we do not know if the stderr stream is not opened by a background job of the child and will never close
  # the control flow of this must continue when the command terminates, which is not the same as when the stream closes (the stream may be inherited to others)
  \rm "$stderr_logs" 2>/dev/null
  return "$exit_code"
}

_otel_log_record() {
  local traceparent="$1"
  shift
  local b3="$1"
  shift
  local time="$1"
  shift
  local severity="$1"
  shift
  local line="$(_otel_dollar_star "$@")"
  _otel_sdk_communicate "LOG_RECORD" "$traceparent" "$b3" "$time" "$severity" "$line"
}
