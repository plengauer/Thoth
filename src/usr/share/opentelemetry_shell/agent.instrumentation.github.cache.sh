#!/bin/false
# shellcheck shell=bash

# Events without a body to carry a trace context (a push, an assignment, a label, ...) are propagated via the actions cache.
# The key is always "opentelemetry context <thing> <action> <id>...", where the thing is what the event is about (content, issue, pr),
# the action is what happened to it (push, assigned, labeled, ...), and the ids narrow it down (a sha, an issue or pull request number, a login or label name, ...).
# Several ids in a row are separated by blanks. The ids are normalized (see below), so that the job-level and workflow-level instrumentation find what was saved here.
# The job-level instrumentation (actions/instrument/job/inject_and_init.sh) and the workflow-level instrumentation (actions/instrument/workflow/main.sh) read it.
# The cache functions of the github actions of this project are reused, the job-level instrumentation tells where to find them.
# They run in a bash that is called with a backslash, so it is not injected, and nothing it calls is instrumented.

# lowercase, no bot suffix, no @ prefix, and no blanks, so that a login or label written by a user is the one that github reports in the event
_otel_github_context_id() {
  \printf '%s' "$1" | \tr '[:upper:]' '[:lower:]' | \tr -s '[:space:]' _ | \sed -e 's/^@//' -e 's/\[bot\]$//' -e 's/^copilot-swe-agent$/copilot/'
}

# prints the cache key for a thing, an action, and ids
_otel_github_context_key() {
  local key="opentelemetry context $1 $2"
  shift 2
  while \[ "$#" -gt 0 ]; do
    local key="$key $(_otel_github_context_id "$1")"
    shift
  done
  \printf '%s' "$key"
}

# whether there is anything to register and a place to register it, this needs the runtime token of github actions in the environment, without it, no context is propagated.
_otel_github_context_registrable() {
  \[ "${GITHUB_ACTIONS:-}" = true ] && \[ -n "${ACTIONS_RUNTIME_TOKEN:-}" ] && \[ -n "${ACTIONS_RESULTS_URL:-}" ] || return 1
  \[ -n "${OTEL_SHELL_GITHUB_FUNCTIONS:-}" ] && \[ -r "$OTEL_SHELL_GITHUB_FUNCTIONS" ] || return 1
  \[ -n "${TRACEPARENT:-}" ] && _otel_propagator_enabled tracecontext && return 0
  \[ -n "${B3:-}" ] && _otel_propagator_enabled b3 && return 0
  \[ -n "${BAGGAGE:-}" ] && _otel_propagator_enabled baggage && return 0
  return 1
}

# saves the current trace context under the key of a thing, an action, and ids.
# the context is a directory with one file per value (traceparent, tracestate, b3, baggage), like the contexts the github instrumentation passes between jobs and workflows.
# the directory is named after the key, because it is restored to where it was saved from, and the job-level instrumentation has to find it from the key alone.
_otel_github_context_save() {
  _otel_github_context_registrable || return 0
  local traceparent=""
  local tracestate=""
  local b3=""
  local baggage=""
  if \[ -n "${TRACEPARENT:-}" ] && _otel_propagator_enabled tracecontext; then
    local traceparent="$TRACEPARENT"
    if \[ -n "${TRACESTATE:-}" ]; then local tracestate="$(\printf '%s' "$TRACESTATE" | \tr -d '\r\n')"; fi
  fi
  if \[ -n "${B3:-}" ] && _otel_propagator_enabled b3; then local b3="$B3"; fi
  if \[ -n "${BAGGAGE:-}" ] && _otel_propagator_enabled baggage; then local baggage="$(\printf '%s' "$BAGGAGE" | \tr -d '\r\n')"; fi
  \[ -n "$traceparent$b3$baggage" ] || return 0
  # the cache functions are written for bash (called without injection, see above), so without it the context is just not saved
  # this runs bash like the save does, because type and command -v also report the alias of the bash instrumentation
  \bash -c : 1>/dev/null 2>/dev/null || return 0 # SKIP_DEPENDENCY_CHECK
  local key="$(_otel_github_context_key "$@")"
  local context_dir="/tmp/opentelemetry_shell.github.context/$(\printf '%s' "$key" | \sha256sum | \cut -d ' ' -f 1)" # SKIP_DEPENDENCY_CHECK
  if \mkdir -p "$context_dir" 2>/dev/null &&
    { \[ -z "$traceparent" ] || \printf '%s\n' "$traceparent" >"$context_dir"/traceparent; } 2>/dev/null &&
    { \[ -z "$tracestate" ] || \printf '%s\n' "$tracestate" >"$context_dir"/tracestate; } 2>/dev/null &&
    { \[ -z "$b3" ] || \printf '%s\n' "$b3" >"$context_dir"/b3; } 2>/dev/null &&
    { \[ -z "$baggage" ] || \printf '%s\n' "$baggage" >"$context_dir"/baggage; } 2>/dev/null; then
    \bash -c '. "$1" && cache_save "$2" "$3"' bash "$OTEL_SHELL_GITHUB_FUNCTIONS" "$key" "$context_dir" 1>/dev/null 2>/dev/null || true # SKIP_DEPENDENCY_CHECK
  fi
  \rm -rf "$context_dir" 2>/dev/null || true
  return 0
}
