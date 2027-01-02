#!/bin/false
# shellcheck shell=bash

# Observes the subprocesses of a command that cannot be instrumented from within.
# It runs the command with strace attached and translates the system calls it reports on the fly:
# new processes become spans, and signals become events on the span of the affected process.

_otel_call_and_record_subprocesses() {
  local span_handle="$1"
  shift
  local call_command="$1"
  shift
  local command="$1"
  shift
  # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
  local strace_data="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.strace.pipe.XXXXXXXXXX)"
  local strace_signal="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell.$$.strace.signal.XXXXXXXXXX)"
  \mkfifo "$strace_data" "$strace_signal"
  _otel_record_subprocesses "$span_handle" "$strace_signal" <"$strace_data" 1>/dev/null 2>/dev/null &
  local exit_code=0
  $call_command '\strace' -D -ttt -f -e trace=process -q -o "$strace_data" -s 8192 "${command#\\}" "$@" || local exit_code="$?"
  : <"$strace_signal"
  \rm "$strace_data" "$strace_signal" 2>/dev/null
  return "$exit_code"
}

# 582398 execve("/usr/bin/apt-get", ["apt-get", "update"], 0x7fff13614290 /* 35 vars */) = 0
# 582398 clone(child_stack=NULL, flags=CLONE_CHILD_CLEARTID|CLONE_CHILD_SETTID|SIGCHLD, child_tidptr=0x7ae277075b50) = 582399
# 582399 execve("/usr/bin/dpkg", ["/usr/bin/dpkg", "--print-foreign-architectures"], 0x7fff7b7e0180 /* 35 vars */) = 0
# 582399 exit_group(0)                    = ?
# 582399 +++ exited with 0 +++
# 582398 --- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=582399, si_uid=0, si_status=0, si_utime=0, si_stime=0} ---
# 582398 wait4(582399, [{WIFEXITED(s) && WEXITSTATUS(s) == 0}], 0, NULL) = 582399
# 582398 clone(child_stack=NULL, flags=CLONE_CHILD_CLEARTID|CLONE_CHILD_SETTID|SIGCHLD, child_tidptr=0x7ae277075b50) = 582400
# 582400 execve("/usr/lib/apt/methods/http", ["/usr/lib/apt/methods/http"], 0x7fff7b7e0180 /* 35 vars */) = 0
# 582398 kill(582400, SIGINT)             = 0
# 582400 --- SIGINT {si_signo=SIGINT, si_code=SI_USER, si_pid=582398, si_uid=0} ---
# 582398 wait4(582400,  <unfinished ...>
# 582400 +++ killed by SIGINT +++
_otel_record_subprocesses() {
  local root_span_handle="$1"
  local signal="$2"
  while \read -r pid time line; do
    if \[ "$pid" = '?' ]; then continue; fi
    if \[ -z "${root_pid:-}" ]; then
      local root_pid="$pid"
      \eval "local span_handle_$root_pid=$root_span_handle"
    fi
    local operation=""
    case "$line" in
      *' (To be restarted)') ;;
      *' (Function not implemented)') ;;
      'clone'*'('*' <unfinished ...>') ;;
      *'fork('*' <unfinished ...>') ;;
      'clone'*'('*) local operation=fork ;;
      *'fork('*) local operation=fork ;;
      '<... clone'*' resumed>'*) local operation=fork ;;
      '<... '*'fork resumed>'*) local operation=fork ;;
      'execve('*) local operation=exec ;;
      '+++ '*) local operation=exit ;;
      '--- '*) local operation=signal ;;
      *) ;;
    esac
    \eval "local span_handle=\"\${span_handle_$pid:-}\"" # could be empty if child process is faster than fork in parent
    case "$operation" in
      fork)
        if \[ "${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-FALSE}" != TRUE ]; then continue; fi
        local new_pid="${line##* }"
        case "$new_pid" in '' | *[!0-9]*) continue ;; esac # skip if not a valid pid (e.g., "?" from unfinished syscall)
        \eval "local span_name=\"\${span_name_$new_pid:-}\""
        if \[ -z "${span_name:-}" ]; then \eval "local span_name=\"\${span_name_$pid:-}\""; fi
        if \[ -z "${span_name:-}" ]; then
          \eval "local parent_pid=\$parent_pid_$pid"
          # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
          \eval "local span_name=\"\${span_name_$parent_pid:-}\""
        fi
        local span_name="${span_name:-<unknown>}"
        \[ -z "${span_handle:-}" ] || otel_span_activate "$span_handle" # span handle could be empty if there is a sequence of rapid forks and the parent fork is not completed yet even though child is already forking again
        local new_span_handle="$(otel_span_start @"$time" INTERNAL "$span_name")"
        \[ -z "${span_handle:-}" ] || otel_span_deactivate
        \eval "local span_handle_$new_pid=$new_span_handle"
        \eval "local parent_pid_$new_pid=$pid"
        \eval "local span_name_$new_pid=\"\$span_name\""
        # TODO immediately end span if stored due to very fast exit (faster than the fork syscall of the parent can actually be finished)
        ;;
      exec)
        case "$line" in
          *'['*']'*)
            local name="$line"
            local name="${name%\]*}"
            local name="${name#*\[}"
            # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
            if \[ "$_otel_shell" = bash ]; then
              local name="${name//\", \"/ }"
            else
              local name="$(\printf '%s' "$name" | \sed 's/", "/ /g')"
            fi
            local name="${name#\"}"
            local name="${name%\"}"
            ;;
          *) local name="<unknown>" ;;
        esac
        \[ -z "$span_handle" ] || \[ "$span_handle" = "$root_span_handle" ] || otel_span_name "$span_handle" "$name"
        \eval "local span_name_$pid=\"\$name\""
        ;;
      exit)
        \[ -n "${span_handle:-}" ] || continue # if the exit is faster than the fork of the parent, then we dont have a handle we are leaking a span - we accept that
        if \[ "$pid" = "$root_pid" ] && \[ "${signaled:-false}" != true ]; then
          : >"$signal"
          local signaled=true
        fi
        if _otel_string_starts_with "$line" "+++ killed by " || (_otel_string_starts_with "$line" "+++ exited with " && ! _otel_string_starts_with "$line" "+++ exited with 0 +++"); then
          otel_span_error "$span_handle"
        fi
        \[ "$span_handle" = "$root_span_handle" ] || otel_span_end "$span_handle" @"$time"
        ;;
      signal)
        \[ -n "${span_handle:-}" ] || continue # this can happen if a child receives a signal before the parent completes forking, in this case, lets drop the signal
        if \[ "${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-FALSE}" != TRUE ]; then continue; fi
        if \[ "$_otel_shell" = bash ]; then
          local name="$line"
          local name=SIG"${name#--- SIG}"
          local name="${name%% *}"
        else
          local name="$(\printf '%s' "$line" | \awk '{ print $2 }')"
        fi
        local event_handle="$(otel_event_create "$name")"
        local kvps="$line"
        local kvps="${kvps%\}*}"
        local kvps="${kvps#*\{}"
        if \[ "$_otel_shell" = bash ]; then
          local kvps="${kvps// /}"
          local kvps="${kvps//,/
}"
          \printf '%s' "$kvps"
        else
          \printf '%s' "$kvps" | \tr -d ' ' | \tr ',' '\n' | \sed -e ':a' -e 's/^\([^=]*\)_/\1./' -e 'ta'
        fi | while \read -r kvp; do
          if \[ "$_otel_shell" = bash ]; then
            local key="${kvp%%=*}"
            local kvp="${key//_/.}${kvp#"$key"}"
          fi
          otel_event_attribute "$event_handle" "$kvp"
        done
        otel_event_add "$event_handle" "$span_handle"
        ;;
      *) ;;
    esac
  done || while \read -r line; do :; done
  if \[ "${signaled:-false}" != true ]; then : >"$signal"; fi
}
