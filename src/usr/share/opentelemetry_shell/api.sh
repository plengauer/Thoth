#!/bin/false
# shellcheck shell=bash
##################################################################################################
# This file is providing an API for creating and managing open telemetry spans.                  #
# It should be sourced at the very top of any shell script where the functions are to be used.   #
# All variables are for internal use only and therefore subject to change without notice!        #
##################################################################################################

# translate legacy config
if \[ -n "${OTEL_SHELL_TRACES_ENABLE:-}" ] || \[ -n "${OTEL_SHELL_METRICS_ENABLE:-}" ] || \[ -n "${OTEL_SHELL_LOGS_ENABLE:-}" ]; then
  if \[ "${OTEL_SHELL_TRACES_ENABLE:-FALSE}" = TRUE ]; then \export OTEL_TRACES_EXPORTER=otlp; else \export OTEL_TRACES_EXPORTER=""; fi
  if \[ "${OTEL_SHELL_METRICS_ENABLE:-FALSE}" = TRUE ]; then \export OTEL_METRICS_EXPORTER=otlp; else \export OTEL_METRICS_EXPORTER=""; fi
  if \[ "${OTEL_SHELL_LOGS_ENABLE:-FALSE}" = TRUE ]; then \export OTEL_LOGS_EXPORTER=otlp; else \export OTEL_LOGS_EXPORTER=""; fi
  \export OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE="${OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE:-delta}"
fi

# check environment
case "$-" in
  *r*)
    \echo "WARNING The OpenTelemetry shell API does not support restricted mode (set -r)!" >&2
    exit 1
    ;;
esac

# loadable builtins
if \[ -n "${BASH_VERSION:-}" ] && \[ "${OTEL_SHELL_CONFIG_LOADABLE_BUILTINS:-TRUE}" = TRUE ]; then
  \enable -f /usr/lib/bash/rm rm 2>/dev/null || \true
  \enable -f /usr/lib/bash/mkfifo mkfifo 2>/dev/null || \true
fi

_otel_propagator_enabled() {
  case ",${OTEL_PROPAGATORS:-tracecontext,baggage}," in
    *,"$1",*) \return 0 ;;
    *) \return 1 ;;
  esac
}

# GitHub events without a body to carry a trace context (a push, a label, an assignment, ...) are propagated via the actions cache.
# the key is always "opentelemetry context <thing> <action> <id>...", where the thing is what the event is about (content, issue, pr),
# the action is what happened to it (push, assigned, labeled, ...), and the ids narrow it down (a sha, an issue or pull request number, a login or label name, ...).
# several ids in a row are separated by blanks. the ids are normalized (see below), so that the job-level and workflow-level instrumentation find what was saved here.
# the job-level instrumentation (actions/instrument/job/inject_and_init.sh) and the workflow-level instrumentation (actions/instrument/workflow/main.sh) read it.
# the cache functions of the github actions of this project are reused, the job-level instrumentation tells where to find them.
# they run in a bash that is called with a backslash, so it is not injected, and nothing it calls is instrumented.
# the producer and the consumer do not have to be the same version, a context in a format the consumer does not know is just ignored, and the trace is not joined then.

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
  \[ "${GITHUB_ACTIONS:-}" = true ] && \[ -n "${ACTIONS_RUNTIME_TOKEN:-}" ] && \[ -n "${ACTIONS_RESULTS_URL:-}" ] || \return 1
  \[ -n "${OTEL_SHELL_GITHUB_FUNCTIONS:-}" ] && \[ -r "$OTEL_SHELL_GITHUB_FUNCTIONS" ] || \return 1
  # the cache functions are written for bash, so without it the context is just not saved
  # this runs bash like the save does, because type and command -v also report the alias of the bash instrumentation
  \bash -c : 1>/dev/null 2>/dev/null || \return 1 # SKIP_DEPENDENCY_CHECK
  \[ -n "${TRACEPARENT:-}" ] && _otel_propagator_enabled tracecontext && \return 0
  \[ -n "${B3:-}" ] && _otel_propagator_enabled b3 && \return 0
  \[ -n "${BAGGAGE:-}" ] && _otel_propagator_enabled baggage && \return 0
  \return 1
}

# saves the current trace context under the key of a thing, an action, and ids.
# the context is a directory with one file per value (traceparent, tracestate, b3, baggage), like the contexts the github instrumentation passes between jobs and workflows.
# the directory is named after the key, because it is restored to where it was saved from, and the job-level instrumentation has to find it from the key alone.
_otel_github_context_save() {
  _otel_github_context_registrable || \return 0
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
  \[ -n "$traceparent$b3$baggage" ] || \return 0
  local key="$(_otel_github_context_key "$@")"
  local context_dir="/tmp/opentelemetry_shell.github.context/$(\printf '%s' "$key" | \sha256sum | \cut -d ' ' -f 1)" # SKIP_DEPENDENCY_CHECK
  if \mkdir -p "$context_dir" 2>/dev/null &&
    { \[ -z "$traceparent" ] || \printf '%s\n' "$traceparent" >"$context_dir"/traceparent; } 2>/dev/null &&
    { \[ -z "$tracestate" ] || \printf '%s\n' "$tracestate" >"$context_dir"/tracestate; } 2>/dev/null &&
    { \[ -z "$b3" ] || \printf '%s\n' "$b3" >"$context_dir"/b3; } 2>/dev/null &&
    { \[ -z "$baggage" ] || \printf '%s\n' "$baggage" >"$context_dir"/baggage; } 2>/dev/null; then
    \bash -c '. "$1" && cache_save "$2" "$3"' bash "$OTEL_SHELL_GITHUB_FUNCTIONS" "$key" "$context_dir" 1>/dev/null 2>/dev/null || \true # SKIP_DEPENDENCY_CHECK
  fi
  \rm -rf "$context_dir" 2>/dev/null || \true
  \return 0
}

_otel_propagator_enabled tracecontext || unset TRACEPARENT TRACESTATE
_otel_propagator_enabled b3 || unset B3
_otel_propagator_enabled baggage || unset BAGGAGE

# basic setup
if \[ -z "${TMPDIR:-}" ]; then TMPDIR=/tmp; fi
_otel_shell_pipe_dir="${OTEL_SHELL_PIPE_DIR:-$TMPDIR}"
_otel_remote_sdk_pipe="${OTEL_REMOTE_SDK_PIPE:-$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.sdk.pipe.XXXXXXXXXX)}"
_otel_remote_sdk_fd="${OTEL_REMOTE_SDK_FD:-7}"
_otel_remote_sdk_stdout_redirect="${OTEL_SHELL_SDK_STDOUT_REDIRECT:-${OTEL_SHELL_SDK_OUTPUT_REDIRECT:-/dev/stderr}}"
_otel_remote_sdk_stderr_redirect="${OTEL_SHELL_SDK_STDERR_REDIRECT:-${OTEL_SHELL_SDK_OUTPUT_REDIRECT:-/dev/stderr}}"
if ! \[ -w "$_otel_remote_sdk_stdout_redirect" ]; then _otel_remote_sdk_stdout_redirect=/dev/null; fi
if ! \[ -w "$_otel_remote_sdk_stderr_redirect" ]; then _otel_remote_sdk_stderr_redirect=/dev/null; fi
_otel_shell="$(\readlink "/proc/$$/exe")"
_otel_shell="${_otel_shell##*/}"
if \[ "$_otel_shell" = busybox ]; then _otel_shell="busybox sh"; fi
if \[ "${OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE:-}" = 0 ] || \[ "${OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE:-}" = "$PPID" ] || \[ "${PPID:-}" = 0 ] || { \[ -r /proc/$PPID/cmdline ] && \[ -r "/proc/${OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE:-}/cmdline" ] && \[ "$(\tr '\000-\037' ' ' </proc/$PPID/cmdline)" = "$(\tr '\000-\037' ' ' </proc/"${OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE:-}"/cmdline)" ]; }; then _otel_commandline_override="$OTEL_SHELL_COMMANDLINE_OVERRIDE"; fi
unset OTEL_SHELL_COMMANDLINE_OVERRIDE
unset OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE
unset OTEL_SHELL_COMMAND_TYPE_OVERRIDE
unset OTEL_SHELL_SPAN_KIND_OVERRIDE

if \[ -p "$_otel_remote_sdk_pipe" ]; then
  otel_init() {
    _otel_mkfifo_flags="-m 666"
    \eval "\\exec ${_otel_remote_sdk_fd}> \"$_otel_remote_sdk_pipe\""
  }

  otel_shutdown() {
    \eval "\\exec ${_otel_remote_sdk_fd}>&-"
  }
else
  otel_init() {
    _otel_package_version opentelemetry-shell >/dev/null # to build the cache outside a subshell
    _otel_package_version "$_otel_shell" >/dev/null
    \mkfifo "$_otel_remote_sdk_pipe"
    if \[ -n "${USER:-}" ] && \[ -p /tmp/otel_shell/sdk_factory."$USER".pipe ] && \[ "${OTEL_LOGS_EXPORTER:-otlp}" != console ] && \[ "${OTEL_METRICS_EXPORTER:-otlp}" != console ] && \[ "${OTEL_TRACES_EXPORTER:-otlp}" != console ]; then
      \echo shell "$(_otel_package_version opentelemetry-shell)" "$_otel_remote_sdk_pipe" >>/tmp/otel_shell/sdk_factory."$USER".pipe
    else
      # several weird things going on in the next line, (1) using '((' fucks up the syntax highlighting in github while '( (' does not, and (2) &> causes weird buffering / late flushing behavior
      if \env --help 2>&1 | \grep -q 'ignore-signal'; then local extra_env_flags='--ignore-signal=INT --ignore-signal=HUP'; fi
      # shellcheck disable=SC1001 # the backslash intentionally bypasses an alias of the command
      # shellcheck disable=SC2086 # the extra env flags are an optional list of arguments that must be split into words or vanish when empty
      (\exec \env ${extra_env_flags:-} /opt/opentelemetry_shell/venv/bin/python /usr/share/opentelemetry_shell/sdk.py shell "$(_otel_package_version opentelemetry-shell)" <"$_otel_remote_sdk_pipe" 1>"$_otel_remote_sdk_stdout_redirect" 2>"$_otel_remote_sdk_stderr_redirect" &)
    fi
    \eval "\\exec ${_otel_remote_sdk_fd}> \"$_otel_remote_sdk_pipe\""
    _otel_resource_attributes
    _otel_sdk_communicate "INIT"
  }

  otel_shutdown() {
    \eval "\\exec ${_otel_remote_sdk_fd}>&-"
    \rm -f "$_otel_remote_sdk_pipe"
  }
fi

_otel_sdk_communicate() {
  if _otel_string_contains "$*" "
"; then
    local IFS=' '
    _otel_sdk_communicate "$(\printf '%s' "$*" | \tr '\n' ' ')"
  else
    \echo "$@" >&7
  fi
}

_otel_resource_attributes() {
  _otel_resource_attributes_process
  _otel_resource_attributes_service
  _otel_resource_attribute string telemetry.sdk.name=opentelemetry
  _otel_resource_attribute string telemetry.sdk.language=shell
  _otel_resource_attribute string telemetry.sdk.version="$(_otel_package_version opentelemetry-shell)"

  _otel_resource_attributes_custom
}

_otel_resource_attributes_service() {
  _otel_resource_attribute string service.name="${OTEL_SERVICE_NAME:-unknown_service}"
  \[ -z "${OTEL_SERVICE_VERSION:-}" ] || _otel_resource_attribute string service.version="${OTEL_SERVICE_VERSION:-}"
  \[ -z "${OTEL_SERVICE_NAMESPACE:-}" ] || _otel_resource_attribute string service.namespace="${OTEL_SERVICE_NAMESPACE:-}"
  \[ -z "${OTEL_SERVICE_INSTANCE_ID:-}" ] || _otel_resource_attribute string service.instance.id="${OTEL_SERVICE_INSTANCE_ID:-}"
}

_otel_resource_attributes_process() {
  local process_command="$(_otel_command_self)"
  local process_executable_path="$(\readlink -f "/proc/$$/exe")"
  local process_executable_name="${process_executable_path##*/}" # "$(\printf '%s' "$process_executable_path" | \rev | \cut -d / -f 1 | \rev)"
  _otel_resource_attribute int process.pid="$$"
  _otel_resource_attribute int process.parent_pid="$PPID"
  _otel_resource_attribute string process.executable.name="$process_executable_name"
  _otel_resource_attribute string process.executable.path="$process_executable_path"
  _otel_resource_attribute string process.command_line="$process_command"
  _otel_resource_attribute string process.command="${process_command%% *}" # "$(\printf '%s' "$process_command" | \cut -d ' ' -f 1)"
  _otel_resource_attribute string process.owner="${USER:-"$(\whoami)"}"
  _otel_resource_attribute string process.runtime.name="$_otel_shell"
  case "$_otel_shell" in
    sh) _otel_resource_attribute string process.runtime.description="Bourne Shell" ;;
    ash) _otel_resource_attribute string process.runtime.description="Almquist Shell" ;;
    dash) _otel_resource_attribute string process.runtime.description="Debian Almquist Shell" ;;
    bash) _otel_resource_attribute string process.runtime.description="Bourne Again Shell" ;;
    zsh) _otel_resource_attribute string process.runtime.description="Z Shell" ;;
    ksh) _otel_resource_attribute string process.runtime.description="Korn Shell" ;;
    pdksh) _otel_resource_attribute string process.runtime.description="Public Domain Korn Shell" ;;
    posh) _otel_resource_attribute string process.runtime.description="Policy-compliant Ordinary Shell" ;;
    yash) _otel_resource_attribute string process.runtime.description="Yet Another Shell" ;;
    bosh) _otel_resource_attribute string process.runtime.description="Bourne Shell" ;;
    fish) _otel_resource_attribute string process.runtime.description="Friendly Interactive Shell" ;;
    'busybox sh') _otel_resource_attribute string process.runtime.description="Busy Box" ;;
  esac
  _otel_resource_attribute string process.runtime.version="$(_otel_package_version "$process_executable_name")"
  _otel_resource_attribute string process.runtime.options="$-"
}

_otel_resource_attributes_custom() {
  : # this is intentionally empty to declare after import
}

_otel_resource_attribute() {
  _otel_sdk_communicate RESOURCE_ATTRIBUTE "$@"
}

_otel_command_self() {
  if \[ -n "${_otel_commandline_override:-}" ]; then
    \echo "$_otel_commandline_override" | \tr '\000-\037' ' '
  else
    _otel_resolve_command_self
  fi
}

_otel_resolve_command_self() {
  \tr '\000-\037' ' ' <"/proc/$$/cmdline"
}

_otel_package_version() {
  local varname
  varname="OTEL_SHELL_PACKAGE_VERSION_CACHE_$(\printf '%s' "$1" | LC_ALL=C \tr -c 'a-zA-Z0-9_' '_')"
  local varvalue
  \eval "varvalue=\${$varname:-}"
  if \[ -z "$varvalue" ]; then
    varvalue="$(_otel_resolve_package_version "$1")"
    \export "$varname=$varvalue"
  fi
  \echo "$varvalue"
}

_otel_resolve_package_version() {
  (\dpkg -s "$1" || \rpm -qi "$1" || {
    _apk_package="$1"
    _apk_version="$(\apk info -e -v "$_apk_package" | \head -n 1)" # SKIP_DEPENDENCY_CHECK
    case "$_apk_version" in
      "$_apk_package"-*) _apk_version="${_apk_version#"$_apk_package"-}" ;;
    esac
    case "$_apk_version" in
      *-r[0-9]*) _apk_version="${_apk_version%-r*}" ;;
    esac
    [ -z "$_apk_version" ] || \echo "Version: $_apk_version"
  }) 2>/dev/null | \grep Version | \cut -d : -f 2 | \tr -d ' ' || \true
}

otel_span_current() {
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.span_handle.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "SPAN_HANDLE" "$response_pipe" "${TRACEPARENT:-}" "${B3:-}" END
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_span_start() {
  if _otel_string_starts_with "${1:-}" @; then
    local time="${1#@}"
    shift
  else local time=auto; fi
  local kind="$1"
  local name="$2"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.span_handle.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "SPAN_START" "$response_pipe" "${TRACEPARENT:-}" "${TRACESTATE:-}" "${B3:-}" "$time" "$kind" "$name"
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_span_end() {
  local span_handle="$1"
  if _otel_string_starts_with "${2:-}" @; then local time="${2#@}"; else local time=auto; fi
  _otel_sdk_communicate "SPAN_END" "$span_handle" "$time"
}

otel_span_name() {
  local span_handle="$1"
  local span_name="$2"
  _otel_sdk_communicate "SPAN_NAME" "$span_handle" "$span_name"
}

otel_span_restart() {
  local span_handle="$1"
  if _otel_string_starts_with "${2:-}" @; then local time="${2#@}"; else local time=auto; fi
  _otel_sdk_communicate "SPAN_RESTART" "$span_handle" "$time"
}

otel_span_cancel() {
  local span_handle="$1"
  _otel_sdk_communicate "SPAN_CANCEL" "$span_handle"
}

otel_span_error() {
  local span_handle="$1"
  _otel_sdk_communicate "SPAN_ERROR" "$span_handle"
}

otel_span_attribute() {
  local span_handle="$1"
  local kvp="$2"
  otel_span_attribute_typed "$span_handle" auto "$kvp"
}

otel_span_attribute_typed() {
  local span_handle="$1"
  local type="$2"
  local kvp="$3"
  _otel_sdk_communicate "SPAN_ATTRIBUTE" "$span_handle" "$type" "$kvp"
}

otel_span_traceparent() {
  local span_handle="$1"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.traceparent.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "SPAN_TRACEPARENT" "$response_pipe" "$span_handle"
  local traceparent
  \read -r traceparent <"$response_pipe" || \true
  \echo "$traceparent"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_span_b3() {
  local span_handle="$1"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.b3.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "SPAN_B3" "$response_pipe" "$span_handle"
  local b3
  \read -r b3 <"$response_pipe" || \true
  \echo "$b3"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_span_activate() {
  local span_handle="$1"
  if _otel_propagator_enabled tracecontext; then
    TRACEPARENT_STACK="${TRACEPARENT:-}/${TRACEPARENT_STACK:-}"
    local traceparent="$(otel_span_traceparent "$span_handle")"
    if \[ -n "$traceparent" ]; then \export TRACEPARENT="$traceparent"; fi
    if \[ -z "${TRACESTATE:-}" ]; then \export TRACESTATE=""; fi
  fi
  if _otel_propagator_enabled b3; then
    B3_STACK="${B3:-}/${B3_STACK:-}"
    local b3="$(otel_span_b3 "$span_handle")"
    if \[ -n "$b3" ]; then \export B3="$b3"; fi
  fi
}

otel_span_deactivate() {
  if _otel_propagator_enabled tracecontext; then
    \export TRACEPARENT="${TRACEPARENT_STACK%%/*}"
    TRACEPARENT_STACK="${TRACEPARENT_STACK#*/}"
    if \[ -z "$TRACEPARENT" ]; then unset TRACEPARENT TRACESTATE; fi
    if \[ -z "$TRACEPARENT_STACK" ]; then unset TRACEPARENT_STACK; fi
  fi
  if _otel_propagator_enabled b3; then
    \export B3="${B3_STACK%%/*}"
    B3_STACK="${B3_STACK#*/}"
    if \[ -z "$B3" ]; then unset B3; fi
    if \[ -z "$B3_STACK" ]; then unset B3_STACK; fi
  fi
}

otel_event_create() {
  local event_name="$1"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.event_handle.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "EVENT_CREATE" "$response_pipe" "$event_name"
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_event_attribute() {
  local event_handle="$1"
  local kvp="$2"
  otel_event_attribute_typed "$event_handle" auto "$kvp"
}

otel_event_attribute_typed() {
  local event_handle="$1"
  local type="$2"
  local kvp="$3"
  _otel_sdk_communicate "EVENT_ATTRIBUTE" "$event_handle" "$type" "$kvp"
}

otel_event_add() {
  local event_handle="$1"
  local span_handle="$2"
  _otel_sdk_communicate "EVENT_ADD" "$event_handle" "$span_handle"
}

otel_link_create() {
  local traceparent="$1"
  local tracestate="$2"
  local b3="${3:-}"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.link_handle.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "LINK_CREATE" "$response_pipe" "$traceparent" "$tracestate" "$b3" END
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_link_attribute() {
  local link_handle="$1"
  local kvp="$2"
  otel_link_attribute_typed "$link_handle" auto "$kvp"
}

otel_link_attribute_typed() {
  local link_handle="$1"
  local type="$2"
  local kvp="$3"
  _otel_sdk_communicate "LINK_ATTRIBUTE" "$link_handle" "$type" "$kvp"
}

otel_link_add() {
  local link_handle="$1"
  local span_handle="$2"
  _otel_sdk_communicate "LINK_ADD" "$link_handle" "$span_handle"
}

otel_counter_create() {
  local type="$1"
  local name="$2"
  local unit="${3:-1}"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.counter_handle.pipe.XXXXXXXXXX)"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  if \[ "$type" = histogram ]; then
    local buckets="${4:-}"
    local description="${5:-}"
    _otel_sdk_communicate "COUNTER_CREATE" "$response_pipe" "$type" "$name" "$unit" "$buckets" "$description"
  else
    local description="${4:-}"
    _otel_sdk_communicate "COUNTER_CREATE" "$response_pipe" "$type" "$name" "$unit" "$description"
  fi
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_counter_observe() {
  local counter_handle="$1"
  local observation_handle="$2"
  _otel_sdk_communicate "COUNTER_OBSERVE" "$counter_handle" "$observation_handle"
}

otel_observation_create() {
  local value="$1"
  local response_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir")_opentelemetry_shell_$$.observation_handle.pipe"
  # shellcheck disable=SC2086 # the mkfifo flags are an optional list of arguments that must be split into words or vanish when empty
  \mkfifo ${_otel_mkfifo_flags:-} "$response_pipe"
  _otel_sdk_communicate "OBSERVATION_CREATE" "$response_pipe" "$value"
  local handle
  \read -r handle <"$response_pipe" || \true
  \echo "$handle"
  \rm "$response_pipe" 1>/dev/null 2>/dev/null
}

otel_observation_attribute_typed() {
  local observation_handle="$1"
  local type="$2"
  local kvp="$3"
  _otel_sdk_communicate "OBSERVATION_ATTRIBUTE" "$observation_handle" "$type" "$kvp"
}

otel_observation_attribute() {
  local observation_handle="$1"
  local kvp="$2"
  otel_observation_attribute_typed "$observation_handle" auto "$kvp"
}

otel_observe() {
  local IFS=' 
'
  # validate and clean arguments
  local dollar_star="$(_otel_dollar_star "$@")"
  local command="$dollar_star"
  while _otel_string_starts_with "$command" "_otel_"; do local command="${command#* }"; done
  local command="${command#\\}"
  local kind="${OTEL_SHELL_SPAN_KIND_OVERRIDE:-INTERNAL}"
  local attributes="${OTEL_SHELL_SPAN_ATTRIBUTES_OVERRIDE:-}"
  local command_type="${OTEL_SHELL_COMMAND_TYPE_OVERRIDE:-}"
  local command="${OTEL_SHELL_COMMAND_OVERRIDE:-$command}"
  unset OTEL_SHELL_COMMAND_OVERRIDE
  unset OTEL_SHELL_SPAN_ATTRIBUTES_OVERRIDE
  unset OTEL_SHELL_COMMAND_TYPE_OVERRIDE
  unset OTEL_SHELL_COMMAND_OVERRIDE

  # create span, set initial attributes
  local span_handle="$(otel_span_start "$kind" "$command")"
  otel_span_attribute_typed "$span_handle" string shell.command_line="$command"
  if _otel_string_contains "$command" " "; then local command_name="${command%% *}"; else local command_name="$command"; fi # "$(\printf '%s' "$command" | \cut -sd ' ' -f 2-)" # this returns the command if there are no args, its the cut -s that cant be done via expansion alone
  if \[ -z "${command_type:-}" ]; then local command_type="$(_otel_command_type "$command_name")"; fi
  otel_span_attribute_typed "$span_handle" string shell.command="$command_name"
  otel_span_attribute_typed "$span_handle" string shell.command.type="$command_type"
  if _otel_string_contains "$command_name" /; then
    otel_span_attribute_typed "$span_handle" string shell.command.name="${command_name##*/}"
  else
    otel_span_attribute_typed "$span_handle" string shell.command.name="$command_name"
  fi
  if \[ "$command_type" = file ]; then
    local executable_path="$(if _otel_string_contains "$command_name" /; then \echo "$command_name"; else \which "$command_name"; fi)"
    otel_span_attribute_typed "$span_handle" string subprocess.executable.path="$executable_path"
    otel_span_attribute_typed "$span_handle" string subprocess.executable.name="${executable_path##*/}" # "$(\printf '%s' "$command" | \cut -d' ' -f1 | \rev | \cut -d / -f 1 | \rev)"
  fi

  # run command
  otel_span_activate "$span_handle"
  local exit_code=0
  local call_command=_otel_call
  if \[ "${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-FALSE}" = TRUE ] || \[ "${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-FALSE}" = TRUE ]; then if \[ -z "${WSL_DISTRO_NAME:-}" ] && ! _otel_string_starts_with "$1" _otel_ && \[ "$command_type" = file ] && \type strace 1>/dev/null 2>/dev/null; then local call_command="_otel_call_and_record_subprocesses $span_handle $call_command"; fi; fi
  if ! \[ -t 2 ] && ! _otel_string_contains "$-" x && \[ "${OTEL_SHELL_CONFIG_OBSERVE_STDERR:-TRUE}" = TRUE ]; then local call_command="_otel_call_and_record_logs $call_command"; fi
  if ! \[ -t 0 ] && ! \[ -t 1 ] && ! \[ -t 2 ] && ! _otel_string_contains "$-" x && \[ "${OTEL_SHELL_CONFIG_OBSERVE_PIPES:-FALSE}" = TRUE ]; then local call_command="_otel_call_and_record_pipes $span_handle $command_type $call_command"; fi
  $call_command "$@" || local exit_code="$?"
  otel_span_deactivate "$span_handle"

  # set custom attributes, set final attributes, finish span
  otel_span_attribute_typed "$span_handle" int shell.command.exit_code="$exit_code"
  if \[ "$exit_code" -ne 0 ]; then
    otel_span_error "$span_handle"
  fi
  if \[ -n "$attributes" ]; then
    local OLD_IFS="$IFS"
    local IFS=','
    # shellcheck disable=SC2086 # the attributes are a whitespace separated list that is deliberately split into positional parameters
    set -- $attributes
    IFS="$OLD_IFS"
    for attribute in "$@"; do
      if \[ -n "$attribute" ]; then
        otel_span_attribute "$span_handle" "$attribute"
      fi
    done
  fi
  otel_span_end "$span_handle"

  return "$exit_code"
}

if ! \type which 1>/dev/null 2>/dev/null; then
  if \[ "$_otel_shell" = bash ]; then
    which() {
      \type -P "$1"
    }
  else
    which() {
      if \[ -x "$1" ]; then
        \echo "$1"
        return 0
      fi
      local IFS=:
      for directory in $PATH; do
        local path="$directory"/"$1"
        if \[ -x "$path" ]; then
          \echo "$path"
          return 0
        fi
      done
      return 1
    }
  fi
fi

_otel_call() {
  local command="$1"
  shift
  if \alias "$command" 1>/dev/null 2>/dev/null; then \eval "$(_otel_escape_args "${command#\\}" "$@")"; else "${command#\\}" "$@"; fi
}

\. /usr/share/opentelemetry_shell/api.observe.logs.sh
\. /usr/share/opentelemetry_shell/api.observe.pipes.sh
\. /usr/share/opentelemetry_shell/api.observe.subprocesses.sh

if \[ "$_otel_shell" = bash ]; then
  _otel_command_type() {
    \type -t "$1" || \echo file
  }
else
  _otel_command_type() {
    case "$(\type "$1" 2>/dev/null)" in
      "$1 is a shell keyword") \echo keyword ;;
      "$1 is a shell alias for "*) \echo alias ;;
      "$1 is an alias for "*) \echo alias ;;
      "$1 is aliased to "*) \echo alias ;;
      "$1 is a shell function") \echo 'function' ;;
      "$1 is a function") \echo 'function' ;;
      "$1 is a shell builtin") \echo builtin ;;
      "$1 is $1") \[ "$_otel_shell" = 'busybox sh' ] && \help | \tail -n +3 | \grep -q "$1" && \echo builtin || \echo file ;;
      "$1 is hashed (/"*"/$1)") \echo file ;;
      *) \echo file ;;
    esac
  }
fi

_otel_escape_stdin() {
  local first=1
  while IFS= \read -r line; do
    if \[ "$first" = 1 ]; then local first=0; else \echo -n " "; fi
    _otel_escape_arg "$line"
  done
}

_otel_escape_args() {
  # for arg in "$@"; do \echo "$arg"; done | _otel_escape_in # this may seem correct, but it doesnt handle linefeeds in arguments correctly
  local first=1
  for _otel_escape_args__arg in "$@"; do
    if \[ "$first" = 1 ]; then local first=0; else \echo -n " "; fi
    _otel_escape_arg "$_otel_escape_args__arg"
  done
  unset _otel_escape_args__arg
}

_otel_escape_arg() {
  local do_escape=0
  case "$1" in
    '') local do_escape=1 ;;
    *[[:space:]\&\<\>\|\'\"\(\)\`\!\$\;\\\*]*) local do_escape=1 ;;
    *) local do_escape=0 ;;
  esac
  if \[ "$do_escape" = 1 ]; then
    if \[ "${no_quote:-0}" = 1 ]; then local format_string='%s'; else local format_string="'%s'"; fi
    _otel_escape_arg_format "$format_string" "$1"
  else
    \printf '%s' "$1"
  fi
}

if \[ "$_otel_shell" = bash ]; then
  _otel_escape_arg_format() {
    # shellcheck disable=SC2059 # the format string is intentionally composed from variables
    \printf "$1" "${2//\'/\'\\\'\'}"
  }
else
  _otel_escape_arg_format() {
    local escaped="$(\printf '%s' "$2X" | \sed "s/'/'\\\\''/g")" # need the extra X to preserve trailing linefeeds (yay)
    # shellcheck disable=SC2059 # the format string is intentionally composed from variables
    \printf "$1" "${escaped%X}"
  }
fi

_otel_line_join() {
  \sed '/^$/d' | \tr '\n' ' ' | \sed 's/ $//'
}

_otel_line_split() {
  \tr ' ' '\n'
}

# this is functionally equivalent with "$*" but does not require IFS to be set properly
_otel_dollar_star() {
  # \echo "$*" # dont do this because it uses the IFS which may not be set properly (and we dont wanna reset and cause a sideeffect, especially because we would have to set empty and unset state of IFS properly)
  # \echo "$@" # dont do this because it starts interpreting backslashes
  local IFS=' '
  \printf '%s' "$*"
}

_otel_string_contains() {
  case "$1" in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

_otel_string_starts_with() {
  case "$1" in
    "$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

_otel_string_ends_with() {
  case "$1" in
    *"$2") return 0 ;;
    *) return 1 ;;
  esac
}
