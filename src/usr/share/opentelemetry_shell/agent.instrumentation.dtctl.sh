#!/bin/false
# shellcheck shell=bash

# Instruments dtctl, the command line tool for Dynatrace.
# It switches on the extended observability that dtctl offers on its own.

_otel_inject_dtctl() {
  (
    \export DTCTL_EXTENDED_OBSERVABILITY=1
    _otel_call "$@"
  ) || local exit_code="$?"
  return "${exit_code:-0}"
}

_otel_alias_prepend dtctl _otel_inject_dtctl
