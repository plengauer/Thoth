#!/bin/false
# shellcheck shell=bash

# Instruments containers started with docker.
# It passes the trace context and configuration into the container. If the image is supported, it also mounts the agent
# and wraps the entrypoint, so that everything inside the container is instrumented and reports to the SDK outside.

# /usr/bin/docker run --rm --privileged tonistiigi/binfmt:latest --install all

_otel_is_boolean_docker_option() {
  case "$1" in
    -[a-zA-Z]*)
      local short_options="${1#-}"
      while \[ -n "$short_options" ]; do
        case "${short_options%"${short_options#?}"}" in
          d | i | P | t) ;;
          *) return 1 ;;
        esac
        short_options="${short_options#?}"
      done
      return 0
      ;;
    --interactive) return 0 ;;
    --init) return 0 ;;
    --detach) return 0 ;;
    --tty) return 0 ;;
    --disable-content-trust) return 0 ;;
    --no-healthcheck) return 0 ;;
    --oom-kill-disable) return 0 ;;
    --publish-all) return 0 ;;
    --quiet) return 0 ;;
    --read-only) return 0 ;;
    --rm) return 0 ;;
    --sig-proxy) return 0 ;;
    --privileged) return 0 ;;
    --version) return 0 ;;
    --help) return 0 ;;
    -*[!itd-]*) return 1 ;;
    -*) return 0 ;;
    *) return 1 ;;
  esac
}

_otel_is_docker_detach_option() {
  case "$1" in
    -d) return 0 ;;
    --detach) return 0 ;;
    --detach=true) return 0 ;;
    --detach=*) return 1 ;;
    -*[!itdP-]*) return 1 ;;
    -*d*) return 0 ;;
    *) return 1 ;;
  esac
}

_otel_is_docker_image_injectable() {
  local executable="$1"
  local image="$2"
  "$executable" run --rm --entrypoint cat "$image" /etc/os-release 2>/dev/null | \grep -E '^NAME=' | \grep -qE 'Debian|Ubuntu|Alpine Linux|Fedora Linux|Red Hat Enterprise Linux|openSUSE'
}

_otel_is_docker_image_injected() {
  local executable="$1"
  local image="$2"
  "$executable" run --rm --entrypoint which "$image" otel.sh 1>/dev/null 2>/dev/null
}

_otel_is_docker_image_github_input_injectable() {
  local executable="$1"
  local image="$2"
  ! \[ "${GITHUB_ACTIONS:-${OTEL_GITHUB_ACTIONS:-}}" = true ] || ! \printenv | \cut -d = -f 1 | \grep -E '^INPUT_' | \grep -q - || "$executable" run --rm --entrypoint which "$image" bash 1>/dev/null 2>/dev/null
}

_otel_resolve_docker_image_shell() {
  local executable="$1"
  local image="$2"
  \[ "${GITHUB_ACTIONS:-${OTEL_GITHUB_ACTIONS:-}}" = true ] && \printenv | \cut -d = -f 1 | \grep -E '^INPUT_' | \grep -q - && \echo bash || \echo sh
}

_otel_inject_docker_args() {
  # docker command
  local executable="$1"
  local executable="${executable#\\}"
  _otel_escape_arg "$1"
  shift
  # skip arguments
  while \[ "$#" -gt 0 ] && _otel_string_starts_with "$1" -; do
    \echo -n ' '
    _otel_escape_arg "$1"
    if ! _otel_is_boolean_docker_option "$1" && ! _otel_string_contains "$1" =; then
      shift
      \echo -n ' '
      _otel_escape_arg "$1"
    fi
    shift
  done
  # extract and skip command
  local command="$1"
  \echo -n ' '
  _otel_escape_arg "$1"
  shift
  # early abort
  if \[ "$command" != run ]; then
    while \[ "$#" -gt 0 ]; do
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    done
    return 0
  fi
  # skip more arguments
  while \[ "$#" -gt 0 ] && _otel_string_starts_with "$1" -; do
    if _otel_string_starts_with "$1" --entrypoint=; then local entrypoint_override="${1#*=}"; fi
    if _otel_string_starts_with "$1" --network=; then local docker_network="${1#*=}"; fi
    if _otel_is_docker_detach_option "$1"; then local docker_detached=true; fi
    \echo -n ' '
    _otel_escape_arg "$1"
    if ! _otel_is_boolean_docker_option "$1" && ! _otel_string_contains "$1" =; then
      if \[ "$1" = --entrypoint ]; then local entrypoint_override="$2"; fi
      if \[ "$1" = --network ]; then local docker_network="$2"; fi
      shift
      \echo -n ' '
      _otel_escape_arg "$1"
    fi
    shift
  done
  if \[ "$#" = 0 ]; then return 0; fi
  # extract image
  local image="$1"
  if \[ "${docker_detached:-}" != true ] && _otel_is_docker_image_injectable "$executable" "$image" && ! _otel_is_docker_image_injected "$executable" "$image" && _otel_is_docker_image_github_input_injectable "$executable" "$image"; then
    \echo -n ' '
    _otel_escape_args --env TRACEPARENT="${TRACEPARENT:-}" --env TRACESTATE="${TRACESTATE:-}" ${B3:+--env} ${B3:+"B3=$B3"} ${BAGGAGE:+--env} ${BAGGAGE:+"BAGGAGE=$BAGGAGE"}
    {
      find /usr/bin -executable -iname 'otel*.sh'
      find /usr/bin -executable -iname 'opentelemetry_shell*.sh'
    } | while read -r file; do
      \echo -n ' '
      _otel_escape_args --mount type=bind,source="$file",target="$file",readonly
    done
    \echo -n ' '
    _otel_escape_args --mount type=bind,source=/usr/share/opentelemetry_shell,target=/usr/share/opentelemetry_shell
    \echo -n ' '
    _otel_escape_args --mount type=bind,source=/opt/opentelemetry_shell,target=/opt/opentelemetry_shell
    for kvp in $(\printenv | \grep '^OTEL_' | \grep -v '^OTEL_GITHUB_ACTIONS_' | \cut -d = -f 1); do
      \echo -n ' '
      _otel_escape_args --env "$kvp"
    done
    # contexts of pushes and pull requests are saved to the cache of the run (see the github instrumentations), which needs the cache functions and credentials of the job;
    # the values are inherited from the environment of docker, so they never show up in the command line
    if \[ "${GITHUB_ACTIONS:-${OTEL_GITHUB_ACTIONS:-}}" = true ] && \[ -n "${OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN:-}" ] && \[ -n "${OTEL_GITHUB_ACTIONS_RESULTS_URL:-}" ] && \[ -n "${OTEL_SHELL_GITHUB_FUNCTIONS:-}" ] && \[ -r "$OTEL_SHELL_GITHUB_FUNCTIONS" ]; then
      \echo -n ' '
      _otel_escape_args --mount type=bind,source="$OTEL_SHELL_GITHUB_FUNCTIONS",target="$OTEL_SHELL_GITHUB_FUNCTIONS",readonly
      for name in GITHUB_ACTIONS GITHUB_REPOSITORY GITHUB_API_URL GITHUB_SERVER_URL GITHUB_RUN_ID GITHUB_RUN_ATTEMPT; do
        local value="$(\printenv "$name" || \printenv OTEL_"$name")"
        if \[ -n "$value" ]; then
          \echo -n ' '
          _otel_escape_args --env OTEL_"$name"="$value"
        fi
      done
      for name in OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN OTEL_GITHUB_ACTIONS_RESULTS_URL; do
        if \[ -n "$(\printenv "$name")" ]; then
          \echo -n ' '
          _otel_escape_args --env "$name"
        fi
      done
    fi
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    \chmod 666 "$_otel_remote_sdk_pipe"
    \echo -n ' '
    _otel_escape_args --mount type=bind,source="$_otel_remote_sdk_pipe",target=/var/opentelemetry_shell"$_otel_remote_sdk_pipe"
    \echo -n ' '
    _otel_escape_args --env OTEL_REMOTE_SDK_PIPE=/var/opentelemetry_shell"$_otel_remote_sdk_pipe"
    local pipes_dir="$(\mktemp -u)_opentelemetry_shell_$$.docker"
    \mkdir -p "$pipes_dir"
    \chmod 777 "$pipes_dir"
    \echo -n ' '
    _otel_escape_args --mount type=bind,source="$pipes_dir",target="$pipes_dir"
    \echo -n ' '
    _otel_escape_args --env OTEL_SHELL_PIPE_DIR="$pipes_dir"
    \echo -n ' '
    _otel_escape_args --env OTEL_SHELL_AUTO_INJECTED=TRUE --env OTEL_SHELL_CONFIG_OBSERVE_PIPES=FALSE --env OTEL_SHELL_CONFIG_LOADABLE_BUILTINS=FALSE
    if \[ -z "${docker_network:-}" ] && \[ "${GITHUB_ACTIONS:-${OTEL_GITHUB_ACTIONS:-}}" = true ]; then
      \echo -n ' '
      _otel_escape_args --network host
    fi
    \echo -n ' '
    _otel_escape_args --entrypoint "$(_otel_resolve_docker_image_shell "$executable" "$image")"
    \echo -n ' '
    _otel_escape_arg "$1"
    shift
    \echo -n ' '
    # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
    _otel_escape_args -c '. otel.sh
eval _otel_inject "$(_otel_escape_args "$@")"' sh
    \echo -n ' '
    if \[ -n "${entrypoint_override:-}" ]; then \echo "$entrypoint_override" | _otel_line_split; else "$executable" inspect "$image" | \jq -r '.[0].Config.Entrypoint[]?'; fi | _otel_escape_stdin
    if \[ "$#" = 0 ]; then
      \echo -n ' '
      "$executable" inspect "$image" | \jq -r '.[0].Config.Cmd[]?' | _otel_escape_stdin
    fi
  else
    \echo -n ' '
    _otel_escape_args --env TRACEPARENT="${TRACEPARENT:-}" --env TRACESTATE="${TRACESTATE:-}" ${B3:+--env} ${B3:+"B3=$B3"} ${BAGGAGE:+--env} ${BAGGAGE:+"BAGGAGE=$BAGGAGE"}
    \echo -n ' '
    _otel_escape_arg "$1"
    shift
  fi
  # just skip the rest
  while \[ "$#" -gt 0 ]; do
    \echo -n ' '
    _otel_escape_arg "$1"
    shift
  done
}

_otel_inject_docker() {
  # some docker commands have otel built-in and do not support console exporters. EDIT: this cannot be reproduced anymore
  # local command_string="$(_otel_inject_docker_args "$@")"
  # if _otel_string_contains "$OTEL_LOGS_EXPORTER" console; then local otel_logs_exporter="$(\echo "$OTEL_LOGS_EXPORTER" | \tr ',' '\n' | \grep -vE '^console$' | \head --lines=1)"; fi
  # if _otel_string_contains "$OTEL_METRICS_EXPORTER" console; then local otel_metrics_exporter="$(\echo "$OTEL_METRICS_EXPORTER" | \tr ',' '\n' | \grep -vE '^console$' | \head --lines=1)"; fi
  # if _otel_string_contains "$OTEL_TRACES_EXPORTER" console; then local otel_traces_exporter="$(\echo "$OTEL_TRACES_EXPORTER" | \tr ',' '\n' | \grep -vE '^console$' | \head --lines=1)"; fi
  # OTEL_LOGS_EXPORTER="$otel_logs_exporter" OTEL_METRICS_EXPORTER="$otel_metrics_exporter" OTEL_TRACES_EXPORTER="$otel_traces_exporter"
  \eval _otel_call "$(_otel_inject_docker_args "$@")"
}

_otel_alias_prepend docker _otel_inject_docker
_otel_alias_prepend podman _otel_inject_docker
