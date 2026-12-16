#!/bin/false
# shellcheck shell=bash

_otel_inject_dtctl() {
  (
    \export DTCTL_EXTENDED_OBSERVABILITY=1
    _otel_call "$@"
  ) || local exit_code="$?"
  return "${exit_code:-0}"
}

_otel_alias_prepend dtctl _otel_inject_dtctl
