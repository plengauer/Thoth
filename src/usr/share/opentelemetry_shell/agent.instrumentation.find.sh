#!/bin/false
# shellcheck shell=bash

# Instruments commands that find executes for the files it finds.
# It rewrites the arguments so that these commands run within an instrumented shell. Every other use of find stays as is.

# find . => find .
# find . -iname "*.txt" => find . -iname "*.txt"
# find . -exec rm {} ';' -iname "*.txt" => find . -exec sh -c '. /otel.sh; rm "$@"' find {} ';' -iname "*.txt"
# find . -exec rm {} + -iname "*.txt" => find . -exec sh -c '. /otel.sh; rm "$@"' find {} + -iname "*.txt"
# find . -execdir rm {} ';' -iname "*.txt" => find . -execdir sh -c '. /otel.sh; rm "$@"' find {} ';' -iname "*.txt"
# find . -execdir rm {} + -iname "*.txt" => find . -execdir sh -c '. /otel.sh; rm "$@"' find {} + -iname "*.txt"

_otel_inject_find_arguments() {
  local IFS=' 
'
  _otel_escape_arg "$1"
  shift
  local in_exec=0
  for arg in "$@"; do
    \echo -n ' '
    if \[ "$in_exec" -eq 0 ] && (\[ "$arg" = "-exec" ] || \[ "$arg" = "-execdir" ]); then
      local in_exec=1
      # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
      \echo -n "$arg $_otel_shell -c '. otel.sh
_otel_inject "
    elif \[ "$in_exec" -eq 1 ] && \[ "$arg" = "{}" ]; then
      \echo -n '"$@"'
    elif \[ "$in_exec" -eq 1 ] && (\[ "$arg" = ";" ] || \[ "$arg" = "+" ]); then
      local in_exec=0
      \echo -n "' find {} ';'" # intentionally do not support + due to too long commandlines
    else
      if \[ "$in_exec" = 1 ]; then
        no_quote=1 _otel_escape_arg "$(_otel_escape_arg "$arg")"
      else
        _otel_escape_arg "$arg"
      fi
    fi
  done
}

_otel_inject_find() {
  if \[ "$(\expr "$*" : ".* -exec .*")" -gt 0 ] || \[ "$(\expr "$*" : ".* -execdir .*")" -gt 0 ]; then
    local cmdline="$(_otel_dollar_star "$@")"
    local cmdline="${cmdline#\\}"
    \eval OTEL_SHELL_AUTO_INSTRUMENTATION_HINT="$(_otel_escape_args "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE="$(_otel_escape_args "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE=0 OTEL_SHELL_AUTO_INJECTED=TRUE _otel_call "$(_otel_inject_find_arguments "$@")"
  else
    _otel_call "$@"
  fi
}

_otel_alias_prepend find _otel_inject_find
