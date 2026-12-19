#!/bin/false
# shellcheck shell=bash

# Bun is not node, but it is (mostly) compatible with it: it understands --require (an alias for --preload), it loads the same CommonJS files, and it implements child_process.
# That means we can re-use the files and node_modules of the node instrumentation as they are.
# Bun reports the node version it is compatible with, so the resources are selected by that version rather than by the version of bun itself.
# Note that bun does not honor NODE_OPTIONS, so the options have to be injected into the command line.

_otel_inject_bun_args() {
  while ! \[ "$1" = bun ] && ! \[ "$1" = "\\bun" ] && ! _otel_string_ends_with "$1" /bun; do
    _otel_escape_arg "$1"
    shift
    \echo -n ' '
  done # SKIP_DEPENDENCY_CHECK
  local command="$1"
  _otel_escape_arg "$1"
  shift
  local version="$("${command#\\}" -p process.versions.node)"
  local version="${version%%.*}"
  local dir=/usr/share/opentelemetry_shell/agent.instrumentation.node/"$version"
  if ! \[ -d "$dir" ]; then
    while \[ "$#" -gt 0 ]; do
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    done
    return 0
  fi
  local injected=FALSE
  while \[ "$#" -gt 0 ] && \[ "$injected" = FALSE ]; do
    \echo -n ' '
    if \[ "$1" = -r ] || \[ "$1" = --require ] || \[ "$1" = --preload ] || \[ "$1" = --import ]; then
      _otel_escape_arg "$1"
      shift
      if \[ "$#" -gt 0 ]; then
        \echo -n ' '
        _otel_escape_arg "$1"
        shift
      fi
    elif \[ "$1" = -e ] || \[ "$1" = --eval ] || \[ "$1" = -p ] || \[ "$1" = --print ] || _otel_string_starts_with "$1" --eval= || _otel_string_starts_with "$1" --print=; then
      _otel_inject_bun_options "$dir"
      \echo -n ' '
      local injected=TRUE
    elif _otel_string_starts_with "$1" - && ! \[ "$1" = - ] && ! \[ "$1" = -- ]; then
      _otel_escape_arg "$1"
      shift
    elif \[ "$1" = run ]; then
      # bun does not take the options in front of the subcommand
      _otel_escape_arg "$1"
      shift
      \echo -n ' '
      _otel_inject_bun_options "$dir"
      local injected=TRUE
    elif _otel_is_bun_script "$1"; then
      _otel_inject_bun_options "$dir"
      \echo -n ' '
      local injected=TRUE
    else
      # some other subcommand like install, add, test, x, ... that does not execute any application code
      break
    fi
  done
  while \[ "$#" -gt 0 ]; do
    \echo -n ' '
    _otel_escape_arg "$1"
    shift
  done
}

_otel_is_bun_script() {
  case "$1" in
    *.js | *.mjs | *.cjs | *.jsx | *.ts | *.mts | *.cts | *.tsx) return 0 ;;
    *) \[ -f "$1" ] ;;
  esac
}

_otel_inject_bun_options() {
  local dir="$1"
  _otel_escape_args --require "$dir"/deep.inject.js
  if \[ "${OTEL_SHELL_CONFIG_INJECT_DEEP:-FALSE}" = TRUE ] && \[ -d "$dir"/node_modules ] && (\[ -z "${OTEL_TRACES_EXPORTER:-}" ] || \[ "${OTEL_TRACES_EXPORTER:-}" = console ] || \[ "${OTEL_TRACES_EXPORTER:-}" = otlp ]); then
    \echo -n ' '
    _otel_escape_args --require "$dir"/deep.instrument.js
  fi
}

_otel_inject_bun() {
  local cmdline="$(_otel_dollar_star "$@")"
  local cmdline="${cmdline#\\}"
  local args="$(_otel_inject_bun_args "$@")"
  case "$args" in
    *agent.instrumentation.node/*/deep.inject.js*) \eval OTEL_SHELL_COMMANDLINE_OVERRIDE="$(_otel_escape_arg "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE="0" OTEL_SHELL_AUTO_INJECTED=TRUE _otel_call "$args" ;;
    *) \eval _otel_call "$args" ;;
  esac
}

_otel_alias_prepend bun _otel_inject_bun
