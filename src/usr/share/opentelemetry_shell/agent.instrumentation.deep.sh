#!/bin/false
# shellcheck shell=bash

# Instruments programs that start many subprocesses but cannot load the agent themselves,
# like build tools, other scripting languages, and shells that are not supported.
# It observes them from the outside, so that their subprocesses still show up in the trace.

_otel_inject_deep() {
  if \[ -z "${WSL_DISTRO_NAME:-}" ] && \type strace 1>/dev/null 2>/dev/null; then
    OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES=TRUE _otel_call_and_record_subprocesses "$(otel_span_current)" _otel_call "$@"
  else
    _otel_call "$@"
  fi
}

_otel_alias_prepend perl _otel_inject_deep

_otel_alias_prepend csh _otel_inject_deep
_otel_alias_prepend tcsh _otel_inject_deep
_otel_alias_prepend ksh _otel_inject_deep
_otel_alias_prepend zsh _otel_inject_deep
_otel_alias_prepend pdksh _otel_inject_deep
_otel_alias_prepend posh _otel_inject_deep
_otel_alias_prepend yash _otel_inject_deep
_otel_alias_prepend bosh _otel_inject_deep
_otel_alias_prepend fish _otel_inject_deep
_otel_alias_prepend rbash _otel_inject_deep

_otel_alias_prepend make _otel_inject_deep
_otel_alias_prepend cmake _otel_inject_deep
_otel_alias_prepend bazel _otel_inject_deep
_otel_alias_prepend ninja _otel_inject_deep
_otel_alias_prepend rake _otel_inject_deep
