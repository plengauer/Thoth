#!/bin/false
# shellcheck shell=bash

# Instruments commands that are executed by parallel, both the GNU and the moreutils flavor.
# It detects the flavor and rewrites the command, or the list of commands, to run within instrumented shells.

# parallel -j 10 rm -f -- ./file1.txt ./file2.txt ./file3.txt => parallel -j 10 sh -c '. /otel.sh; rm -f "$1"' parallel -- ./file1.txt ./file2.txt ./file3.txt
# parallel -i -j 10 rm -f {} -- ./file1.txt ./file2.txt ./file3.txt => parallel -i -j 10 sh -c '. /otel.sh; rm -f {}' parallel -- ./file1.txt ./file2.txt ./file3.txt
# parallel -j 10 -- 'rm ./file1.txt' 'rm ./file2.txt' 'rm ./file3.txt' => parallel -j 10 -- 'sh -c \'. /otel.sh; rm -f ./file1.txt\' parallel' 'sh -c \'. /otel.sh; rm -f ./file2.txt\' parallel' 'sh -c \'. /otel.sh; rm -f ./file3.txt\' parallel'

_otel_inject_parallel_moreutils_arguments() {
  _otel_escape_arg "$1"
  shift
  local in_exec=0
  local explicit_pos=0
  local inject_all_args=0
  for arg in "$@"; do
    \echo -n ' '
    if \[ "$in_exec" -eq 0 ] && ! \[ "${arg%"${arg#?}"}" = "-" ] && \[ -x "$(\which "$arg")" ]; then
      local in_exec=1
      \echo -n "sh -c '. otel.sh
_otel_inject $arg"
    elif \[ "$in_exec" -eq 1 ] && \[ "$arg" = "--" ]; then
      local in_exec=0
      if \[ "$explicit_pos" = 0 ]; then \echo -n '"$@"'; fi
      \echo -n "' parallel --"
    elif \[ "$in_exec" -eq 0 ] && \[ "$arg" = "--" ]; then
      local inject_all_args=1
      \echo -n "--"
    else
      if \[ "$in_exec" = 1 ]; then
        local normalized_arg="$(_otel_inject_parallel_normalize_argument "$arg")"
        no_quote=1 _otel_escape_arg "$(_otel_escape_arg "$normalized_arg")"
      else
        if \[ "$inject_all_args" = 1 ]; then
          \printf '%s' "'sh -c '\''. otel.sh
_otel_inject $arg'\'' parallel'"
        else
          if \[ "$arg" = "-i" ]; then local explicit_pos=1; fi
          _otel_escape_arg "$arg"
        fi
      fi
    fi
  done
}

# parallel rm -f ::: ./file1.txt ./file2.txt ./file3.txt => parallel sh -c '. ./otel.sh; rm -f "$@"' parallel ::: ./file1.txt ./file2.txt ./file3.txt
# parallel rm -f {} ::: ./file1.txt ./file2.txt ./file3.txt => parallel sh -c '. ./otel.sh; rm -f {} "$@" parallel ::: ./file1.txt ./file2.txt ./file3.txt
# parallel rm -f => parallel sh -c '. ./otel.sh; rm -f "$@"' parallel

# WARNING it looks like the command is not properly quotes when its put in a subbash. meaning, we need to do it manually
# evidence this works: parallel -v sh -c 'echo\ \$0\ A\$1O' parallel ':::' c1 c2 c3
# evidence this doesnt work: parallel -v sh -c 'echo $0 A$1O' parallel ':::' c1 c2 c3

_otel_inject_parallel_gnu_arguments() {
  if _otel_string_ends_with "$1" "/env"; then
    _otel_escape_arg "$1"
    shift
    \echo -n ' '
  fi
  if _otel_string_ends_with "$1" "/perl" || \[ "$1" = perl ]; then
    _otel_escape_arg "$1"
    shift
    \echo -n ' '
  fi
  _otel_escape_args "$1" -q
  shift
  local in_exec=0
  for arg in "$@"; do
    \echo -n ' '
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    if \[ "$in_exec" -eq 0 ] && _otel_string_contains "$arg" =; then
      local additional_code="export '$arg'
${additional_code:-}"
    elif \[ "$in_exec" -eq 0 ] && ! _otel_string_starts_with "$arg" - && ! _otel_string_contains "$arg" = && (\[ -x "$(\which "$arg" 2>/dev/null)" ] || (\[ "$_otel_shell" = bash ] && \type "$arg" 2>/dev/null | \head -n1 | \grep -q ' function$') ); then
      local in_exec=1
      \echo -n "$_otel_shell -c '${additional_code:-}
. otel.sh
_otel_inject "
      no_quote=1 _otel_escape_arg "$arg"
      # even if the command is an exported bash function, the instrumentation works properly because the function is exported with expanded aliases
      # so really the instrumentation hint is irrelevant as long as the necessary otel functions are declared
    elif \[ "$in_exec" -eq 1 ] && _otel_string_starts_with "$arg" ':::'; then
      local in_exec=2
      \echo -n '"$@"'"' 'parallel' '$arg'"
    else
      if \[ "$in_exec" = 1 ]; then
        local normalized_arg="$(_otel_inject_parallel_normalize_argument "$arg")"
        no_quote=1 _otel_escape_arg "$(_otel_escape_arg "$normalized_arg")"
      else
        _otel_escape_arg "$arg"
      fi
    fi
  done
  if \[ "$in_exec" -eq 1 ]; then
    \echo -n ' "$@"'"' 'parallel'"
  fi
}

_otel_inject_parallel_normalize_argument() {
  local first_char="${1%"${1#?}"}"
  local last_char="${1#"${1%?}"}"
  if \[ "$first_char" = '"' ] && \[ "$last_char" = '"' ] && \[ "${#1}" -ge 2 ]; then
    local normalized_arg="${1#\"}"
    \printf '%s' "${normalized_arg%\"}"
  elif \[ "$first_char" = "'" ] && \[ "$last_char" = "'" ] && \[ "${#1}" -ge 2 ]; then
    local normalized_arg="${1#\'}"
    \printf '%s' "${normalized_arg%\'}"
  else
    \printf '%s' "$1"
  fi
}

_otel_inject_parallel_arguments() {
  if _otel_string_ends_with "$1" /perl || (\[ "$#" -ge 2 ] && _otel_string_ends_with "$1" /env && \[ "$2" = perl ]); then
    _otel_inject_parallel_gnu_arguments "$@"
  else
    _otel_inject_parallel_moreutils_arguments "$@"
  fi
}

_otel_inject_parallel() {
  local cmdline="$(_otel_dollar_star "$@")"
  local cmdline="${cmdline#\\}"
  \eval OTEL_SHELL_COMMANDLINE_OVERRIDE="$(_otel_escape_arg "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE=0 OTEL_SHELL_AUTO_INJECTED=TRUE _otel_call "$(_otel_inject_parallel_arguments "$@")"
}

_otel_alias_prepend parallel _otel_inject_parallel
_otel_alias_prepend parallel.moreutils _otel_inject_parallel
