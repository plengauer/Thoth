#!/bin/false
# shellcheck shell=bash

# git submodule [--quiet] foreach [--recursive] <command>

_otel_inject_git_arguments() {
  local IFS=' 
'
  local executable="$1"
  _otel_escape_arg "$1"
  shift
  local inject=1
  if \[ "$inject" = 1 ]; then
    if \[ "$1" = submodule ]; then
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    else local inject=0; fi
  fi
  if \[ "$inject" = 1 ]; then
    if \[ "$1" = --quiet ]; then
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    fi
    if \[ "$1" = foreach ]; then
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    else local inject=0; fi
  fi
  if \[ "$inject" = 1 ]; then
    if \[ "$1" = --recursive ]; then
      \echo -n ' '
      _otel_escape_arg "$1"
      shift
    fi
  fi
  if \[ "$inject" = 1 ]; then
    \echo -n ' '
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    # shellcheck disable=SC2086 # the shell may be a command with arguments such as busybox sh and must be split into words
    _otel_escape_args $_otel_shell -c '. otel.sh
'"$1" "$executable"
    shift
  fi
  while \[ "$#" -gt 0 ]; do
    \echo -n ' '
    _otel_escape_arg "$1"
    shift
  done
}

# saves the trace context under a commit in the actions cache, so that workflows triggered by pushing that commit can join the trace (see the job-level github instrumentation).
# the cache functions of the github actions of this project are reused, the job-level instrumentation tells where to find them.
# they run in a bash that is called with a backslash, so it is not injected, and nothing it calls is instrumented.
# the context is a directory with one file per value (traceparent, tracestate, b3, baggage), like the contexts the github instrumentation passes between jobs and workflows.
_otel_git_cache_context() {
  local context_dir="/tmp/opentelemetry_shell.github.push_propagation/$1"
  if \mkdir -p "$context_dir" 2>/dev/null \
    && { \[ -z "$2" ] || \printf '%s\n' "$2" >"$context_dir"/traceparent; } 2>/dev/null \
    && { \[ -z "$3" ] || \printf '%s\n' "$3" >"$context_dir"/tracestate; } 2>/dev/null \
    && { \[ -z "$4" ] || \printf '%s\n' "$4" >"$context_dir"/b3; } 2>/dev/null \
    && { \[ -z "$5" ] || \printf '%s\n' "$5" >"$context_dir"/baggage; } 2>/dev/null; then
    \bash -c '. "$1" && cache_save "$2" "$3"' bash "$OTEL_SHELL_GITHUB_FUNCTIONS" "opentelemetry propagation $1" "$context_dir" 1>/dev/null 2>/dev/null || true # SKIP_DEPENDENCY_CHECK
  fi
  \rm -rf "$context_dir" 2>/dev/null || true
}

# registers the trace context for every commit a push is about to send, right before it is sent.
# this needs the runtime token of github actions in the environment, without it, no context is propagated.
_otel_git_push_register() {
  \[ "${GITHUB_ACTIONS:-}" = true ] && \[ -n "${ACTIONS_RUNTIME_TOKEN:-}" ] && \[ -n "${ACTIONS_RESULTS_URL:-}" ] || return 0
  \[ -n "${OTEL_SHELL_GITHUB_FUNCTIONS:-}" ] && \[ -r "$OTEL_SHELL_GITHUB_FUNCTIONS" ] || return 0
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
  \[ -n "$traceparent$b3$baggage" ] || return 0
  local executable="$1"
  shift
  local directory=""
  local git_dir=""
  while \[ "$#" -gt 0 ]; do
    case "$1" in
      -C)
        case "${2:-}" in
          /*) local directory="$2" ;;
          *) local directory="${directory:+$directory/}${2:-}" ;;
        esac
        \[ "$#" -ge 2 ] || return 0
        shift 2
        ;;
      -c | --work-tree | --namespace | --config-env)
        \[ "$#" -ge 2 ] || return 0
        shift 2
        ;;
      --git-dir=*)
        local git_dir="${1#--git-dir=}"
        shift
        ;;
      --git-dir)
        \[ "$#" -ge 2 ] || return 0
        local git_dir="$2"
        shift 2
        ;;
      -*) shift ;;
      *) break ;;
    esac
  done
  \[ "${1:-}" = push ] || return 0
  shift
  local all=0
  local tags=0
  local repository_seen=0
  local refspecs=""
  local is_tag=0
  while \[ "$#" -gt 0 ]; do
    case "$1" in
      --)
        shift
        break
        ;;
      -n | --dry-run | -d | --delete | --mirror | --prune) return 0 ;;
      --all | --branches) local all=1 ;;
      --tags) local tags=1 ;;
      -o | --push-option | --receive-pack | --exec | --repo)
        \[ "$#" -ge 2 ] || return 0
        shift
        ;;
      -*) ;;
      *)
        if \[ "$repository_seen" = 0 ]; then local repository_seen=1; else local refspecs="$refspecs
$1"; fi
        ;;
    esac
    shift
  done
  while \[ "$#" -gt 0 ]; do
    if \[ "$repository_seen" = 0 ]; then local repository_seen=1; else local refspecs="$refspecs
$1"; fi
    shift
  done
  if \[ "$all" = 1 ]; then
    local revisions="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} for-each-ref --format='%(objectname)' refs/heads 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
  elif \[ -z "$refspecs" ]; then
    # without a refspec, the current branch is pushed, but not with --tags, which only pushes tags then (and a tag points at a commit pushed earlier)
    if \[ "$tags" = 1 ]; then return 0; fi
    local revisions=HEAD
  else
    local revisions=""
    while IFS= \read -r refspec; do
      if \[ "$is_tag" = 1 ]; then
        local is_tag=0
        local revisions="$revisions
refs/tags/$refspec"
        continue
      fi
      case "$refspec" in
        '') continue ;;
        tag)
          local is_tag=1
          continue
          ;;
        :* | +:* | *'*'*) continue ;; # deletions and patterns
      esac
      local source="${refspec#+}"
      local source="${source%%:*}"
      \[ -n "$source" ] || continue
      local revisions="$revisions
$source"
    done <<_otel_git_end_of_input
$refspecs
_otel_git_end_of_input
  fi
  if \[ -z "$(\printf '%s' "$revisions" | \tr -d '\n')" ]; then return 0; fi
  # the cache functions are written for bash (called without injection, see above), so without it the context is just not saved
  # this runs bash like the save does, because type and command -v also report the alias of the bash instrumentation
  \bash -c : 1>/dev/null 2>/dev/null || return 0 # SKIP_DEPENDENCY_CHECK
  while IFS= \read -r revision; do
    \[ -n "$revision" ] || continue
    local sha="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} rev-parse --verify --quiet "$revision^{commit}" 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
    case "$sha" in
      '' | *[!0-9a-f]*) continue ;;
    esac
    _otel_git_cache_context "$sha" "$traceparent" "$tracestate" "$b3" "$baggage" || true
  done <<_otel_git_end_of_input
$revisions
_otel_git_end_of_input
  return 0
}

_otel_inject_git() {
  case "$-" in
    *m*)
      local job_control=1
      \set +m
      ;;
    *) local job_control=0 ;;
  esac
  local cmdline="$(_otel_dollar_star "$@")"
  local cmdline="${cmdline#\\}"
  if \[ -z "${GIT_TRACE_CURL:-}" ]; then
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    local trace_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.trace.git.pipe.XXXXXXXXXX)"
    \mkfifo "$trace_pipe"
    _otel_pipe_git_trace "$trace_pipe" <>"$trace_pipe" &
    local trace_pid="$!"
    export GIT_TRACE_CURL="$trace_pipe"
    export GIT_TRACE_CURL_NO_DATA=1
  fi
  local ssh_command="${GIT_SSH_COMMAND:-$(\git config core.sshCommand 2>/dev/null || true)}" # SKIP_DEPENDENCY_CHECK
  case "$1:${ssh_command:-ssh}" in
    -c* | -C*) local ssh_assignment="" ;; # the ssh command may be overridden for this invocation only, which we cannot see
    *:ssh | *:'ssh '*) local ssh_assignment="GIT_SSH_COMMAND=$(_otel_escape_arg "otel4sh ${ssh_command:-ssh}")" ;;
    *) local ssh_assignment="" ;;
  esac
  _otel_git_push_register "$@" || true
  local exit_code=0
  # shellcheck disable=SC2086 # the variable is either empty or one already escaped assignment word, it must expand to nothing or to exactly that word inside the eval
  \eval OTEL_SHELL_COMMANDLINE_OVERRIDE="$(_otel_escape_arg "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE=0 OTEL_SHELL_AUTO_INJECTED=TRUE $ssh_assignment _otel_call "$(_otel_inject_git_arguments "$@")" || exit_code="$?"
  if \[ -n "${trace_pid:-}" ]; then
    unset GIT_TRACE_CURL
    unset GIT_TRACE_CURL_NO_DATA
    \echo "$trace_pipe" >"$trace_pipe"
    \wait "$trace_pid" || true
    \rm -f "$trace_pipe"
  fi
  if \[ "$job_control" = 1 ]; then \set -m; fi
  return "$exit_code"
}

_otel_pipe_git_trace() {
  local sentinel="$1"
  local span_handle=""
  local host=""
  local ip=""
  local port=""
  local scheme=http
  while \read -r line; do
    if \[ "$line" = "$sentinel" ]; then break; fi
    case "$line" in
      *'== Info: Connected to '* | *'== Info: Established connection to '* | *'== Info: Closing connection'* | *'== Info: closing connection'* | *'== Info: shutting down connection'* | *'== Info: Connection #'*' left intact')
        if \[ -n "$span_handle" ]; then
          otel_span_end "$span_handle"
          local span_handle=""
        fi
        ;;
    esac
    case "$line" in
      *'== Info: Connected to '*)
        local rest="${line#*'== Info: Connected to '}"
        local host="${rest%% *}"
        local rest="${rest#* (}"
        local ip="${rest%%)*}"
        local port="${rest#*) port }"
        local port="${port%% *}"
        ;;
      *'== Info: Established connection to '*)
        local rest="${line#*'== Info: Established connection to '}"
        local host="${rest%% *}"
        local rest="${rest#* (}"
        local ip="${rest%% *}"
        local port="${rest#* port }"
        local port="${port%%)*}"
        ;;
      *'== Info: Establish HTTP proxy tunnel to '*)
        local rest="${line#*'== Info: Establish HTTP proxy tunnel to '}"
        local host="${rest%:*}"
        local port="${rest##*:}"
        local ip=""
        ;;
      *'== Info: SSL connection using '*) local scheme=https ;;
      *'=> Send header:'*)
        local message="${line#*'=> Send header:'}"
        local message="${message# }"
        local method="${message%% *}"
        case "$method" in
          '' | CONNECT) ;;
          [Uu]ser-[Aa]gent:)
            if \[ -n "$span_handle" ]; then otel_span_attribute_typed "$span_handle" string user_agent.original="${message#* }"; fi
            ;;
          *:) ;;
          *)
            if \[ -n "$span_handle" ]; then otel_span_end "$span_handle"; fi
            local target="${message#* }"
            local target="${target%% *}"
            local url_path="${target%%\?*}"
            local query="${target#"$url_path"}"
            local query="${query#\?}"
            local span_handle="$(otel_span_start CLIENT "$method")"
            otel_span_attribute_typed "$span_handle" string network.transport=tcp
            otel_span_attribute_typed "$span_handle" string network.protocol.name=http
            otel_span_attribute_typed "$span_handle" string network.protocol.version="${message##*HTTP/}"
            otel_span_attribute_typed "$span_handle" string server.address="$host"
            otel_span_attribute_typed "$span_handle" int server.port="$port"
            if \[ -n "$ip" ]; then
              otel_span_attribute_typed "$span_handle" string network.peer.address="$ip"
              otel_span_attribute_typed "$span_handle" int network.peer.port="$port"
            fi
            otel_span_attribute_typed "$span_handle" string url.full="$scheme://$host:$port$target"
            otel_span_attribute_typed "$span_handle" string url.path="$url_path"
            otel_span_attribute_typed "$span_handle" string url.query="$query"
            otel_span_attribute_typed "$span_handle" string url.scheme="$scheme"
            otel_span_attribute_typed "$span_handle" string http.request.method="$method"
            ;;
        esac
        ;;
      *'<= Recv header: HTTP/'*)
        if \[ -n "$span_handle" ]; then
          local message="${line#*'<= Recv header: '}"
          local response_code="${message#* }"
          local response_code="${response_code%% *}"
          otel_span_attribute_typed "$span_handle" int http.response.status_code="$response_code"
          if \[ "$response_code" -ge 400 ]; then otel_span_error "$span_handle"; fi
        fi
        ;;
    esac
  done
  if \[ -n "$span_handle" ]; then otel_span_end "$span_handle"; fi
}

_otel_alias_prepend git _otel_inject_git
