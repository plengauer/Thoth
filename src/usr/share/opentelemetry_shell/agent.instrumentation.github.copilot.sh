#!/bin/false
# shellcheck shell=bash

# Instruments the GitHub Copilot coding agent, which runs as its own runtime on GitHub Actions.
# Once the runtime is available on the runner, it patches the scripts to load the agent
# and the JavaScript code to continue the trace.

if \[ "${GITHUB_ACTIONS:-false}" = true ] && \[ "${GITHUB_EVENT_NAME:-}" = dynamic ] && \[ -n "${COPILOT_AGENT_RUNTIME_VERSION:-}" ] && \[ -n "${GITHUB_COPILOT_ACTION_DOWNLOAD_URL:-}" ]; then
  _otel_instrument_copilot() {
    for script_file in "$1"/*/*.sh; do
      [ -f "$script_file" ] || continue
      \sed -i 's~#!/bin/sh~#!/bin/sh\n. otel.sh~g' "$script_file"
      \sed -i 's~#!/bin/bash~#!/bin/bash\n. otel.sh~g' "$script_file"
      \sed -i 's~#!/usr/bin/env sh~#!/usr/bin/env sh\n. otel.sh~g' "$script_file"
      \sed -i 's~#!/usr/bin/env bash~#!/usr/bin/env bash\n. otel.sh~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~"$RUNNER_PATH/ghcca-node/node/bin/node"~_otel_inject "$RUNNER_PATH/ghcca-node/node/bin/node"~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~"${RUNNER_PATH}/ghcca-node/node/bin/node"~_otel_inject "${RUNNER_PATH}/ghcca-node/node/bin/node"~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~"${target_location}/node/bin/node"~_otel_inject "${target_location}/node/bin/node"~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~^${command_to_execute}$~_otel_inject ${command_to_execute}~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~^"${command_to_execute}"$~_otel_inject "${command_to_execute}"~g' "$script_file"
      # shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by another shell or tool
      \sed -i 's~eval exec \$command_to_execute~eval _otel_inject $command_to_execute~g' "$script_file"
    done
    # The Copilot CLI does not pick up TRACEPARENT from its environment, it only joins a trace if the embedding SDK hands over a trace context with the session requests.
    # The engine never sets the SDK's onGetTraceContext, so the CLI's LLM/tool spans end up in their own detached trace instead of the job trace.
    # Default the provider to the (instrumented) engine process' own trace context.
    for js_file in "$1"/*/*.js; do
      [ -f "$js_file" ] || continue
      \grep -q 'this\.onGetTraceContext = options\.onGetTraceContext;' "$js_file" || continue
      \sed -i 's~this\.onGetTraceContext = options\.onGetTraceContext;~this.onGetTraceContext = options.onGetTraceContext ?? (async () => process.env.TRACEPARENT ? { traceparent: process.env.TRACEPARENT, ...(process.env.TRACESTATE ? { tracestate: process.env.TRACESTATE } : {}) } : {});~g' "$js_file"
    done
  }
  if \[ -n "${COPILOT_AGENT_RUNTIME_VERSION:-}" ] && \[ -n "${GITHUB_COPILOT_ACTION_DOWNLOAD_URL:-}" ] && \[ "${COPILOT_PREINSTALLED_RUNTIME:-}" = false ]; then
    _otel_inject_copilot() {
      local exit_code=0
      _otel_call "$@" || local exit_code=$?
      local cmdline="$*"
      cmdline="${cmdline#\\}"
      if \[ "$exit_code" = 0 ] && (\[ "$cmdline" = 'tar -zxvf ./action.tar.gz' ] || \[ "$cmdline" = 'tar -xzf ./action.tar.gz' ] || \[ "$cmdline" = 'tar -zxf ./action.tar.gz' ] || \[ "$cmdline" = 'tar -zxv' ] || \[ "$cmdline" = 'tar -xzv' ]); then
        _otel_instrument_copilot ./*-action-* || \true
        _otel_instrument_copilot "${RUNNER_TEMP}"/*-action-* || \true
      fi
      return "$exit_code"
    }
    _otel_alias_prepend_function=_otel_alias_prepend
    $_otel_alias_prepend_function tar _otel_inject_copilot
  elif \[ "${COPILOT_PREINSTALLED_RUNTIME:-}" = true ] && ! \[ -f /tmp/thoth.copilot.instrumented ]; then
    (script="$(\declare -f _otel_instrument_copilot 2>/dev/null)" && \sudo bash -c "$script; _otel_instrument_copilot /opt/copilot-runtime/*-action-*" && \touch /tmp/thoth.copilot.instrumented) || \true
  fi
fi
