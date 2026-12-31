#!/bin/false
# shellcheck shell=bash

# Instruments git by creating client spans for its HTTP requests, and by instrumenting the ssh connections
# and submodule commands it starts.
# On GitHub Actions, it additionally uses the actions cache to register the trace context of pushed commits,
# so that workflows triggered by a push can continue the trace, as children of the very request that pushes.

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

_otel_github_context_id() {
  \printf '%s' "$1" | \tr '[:upper:]' '[:lower:]' | \tr -s '[:space:]' _ | \sed -e 's/^@//' -e 's/\[bot\]$//' -e 's/^copilot-swe-agent$/copilot/'
}

_otel_github_context_key() {
  local key="opentelemetry context $1 $2"
  shift 2
  while \[ "$#" -gt 0 ]; do
    local key="$key $(_otel_github_context_id "$1")"
    shift
  done
  \printf '%s' "$key"
}

_otel_github_context_registrable() {
  # the credentials only exist if the job-level instrumentation of a github actions job has taken them over, which is why GITHUB_ACTIONS is not checked here. Applications that
  # run git with a reduced environment (renovate, for example, only passes on a short list of variables, plus whatever deep injection adds, which are OTEL_ variables) would never register otherwise.
  \[ -n "${OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN:-}" ] && \[ -n "${OTEL_GITHUB_ACTIONS_RESULTS_URL:-}" ] || \return 1
  \[ -n "${OTEL_SHELL_GITHUB_FUNCTIONS:-}" ] && \[ -r "$OTEL_SHELL_GITHUB_FUNCTIONS" ] || \return 1
  \bash -c : 1>/dev/null 2>/dev/null || \return 1 # SKIP_DEPENDENCY_CHECK
  \[ -n "${TRACEPARENT:-}" ] && _otel_propagator_enabled tracecontext && \return 0
  \[ -n "${B3:-}" ] && _otel_propagator_enabled b3 && \return 0
  \[ -n "${BAGGAGE:-}" ] && _otel_propagator_enabled baggage && \return 0
  \return 1
}

_otel_github_context_save() {
  _otel_github_context_registrable || \return 0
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
  \[ -n "$traceparent$b3$baggage" ] || \return 0
  local key="$(_otel_github_context_key "$@")"
  local context_dir="/tmp/opentelemetry_shell.github.context/$(\printf '%s' "$key" | \sha256sum | \cut -d ' ' -f 1)" # SKIP_DEPENDENCY_CHECK
  if \mkdir -p "$context_dir" 2>/dev/null &&
    { \[ -z "$traceparent" ] || \printf '%s\n' "$traceparent" >"$context_dir"/traceparent; } 2>/dev/null &&
    { \[ -z "$tracestate" ] || \printf '%s\n' "$tracestate" >"$context_dir"/tracestate; } 2>/dev/null &&
    { \[ -z "$b3" ] || \printf '%s\n' "$b3" >"$context_dir"/b3; } 2>/dev/null &&
    { \[ -z "$baggage" ] || \printf '%s\n' "$baggage" >"$context_dir"/baggage; } 2>/dev/null; then
    # the upload must never block the push for long, e.g. if the cache service is not reachable (the timeout is not available everywhere, then there is none)
    local timeout_command=
    \command -v timeout 1>/dev/null 2>/dev/null && timeout_command=timeout # SKIP_DEPENDENCY_CHECK
    # shellcheck disable=SC2016 # the script is meant to be expanded by the inner shell
    if \[ -n "$timeout_command" ]; then
      \timeout 60 bash -c '. "$1" && cache_save "$2" "$3"' bash "$OTEL_SHELL_GITHUB_FUNCTIONS" "$key" "$context_dir" 1>/dev/null 2>/dev/null || \true # SKIP_DEPENDENCY_CHECK
    else
      \bash -c '. "$1" && cache_save "$2" "$3"' bash "$OTEL_SHELL_GITHUB_FUNCTIONS" "$key" "$context_dir" 1>/dev/null 2>/dev/null || \true # SKIP_DEPENDENCY_CHECK
    fi
  fi
  \rm -rf "$context_dir" 2>/dev/null || \true
  \return 0
}

# tells whether a push goes via http, arguments: directory, git directory, repository (a remote, a url, or empty for the default of the current branch)
_otel_git_push_is_http() {
  local directory="$1"
  local git_dir="$2"
  local repository="$3"
  if \[ -z "$repository" ]; then
    local branch="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} symbolic-ref --quiet HEAD 2>/dev/null)"                                                               # SKIP_DEPENDENCY_CHECK
    if \[ -n "$branch" ]; then local repository="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} for-each-ref --format='%(push:remotename)' "$branch" 2>/dev/null)"; fi # SKIP_DEPENDENCY_CHECK
    local repository="${repository:-origin}"
  fi
  # only the first command knows the push url of a remote, but it does not take urls
  case "$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} remote get-url --push "$repository" 2>/dev/null || \git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} ls-remote --get-url "$repository" 2>/dev/null)" in # SKIP_DEPENDENCY_CHECK
    http://* | https://*) return 0 ;;
    *) return 1 ;;
  esac
}

# registers the context of a push. The request that pushes is not sent yet, but its span must be the parent of whatever the push triggers.
# So its span is started up front, and its handle is left in _otel_git_push_span_handle for the parser of the trace, which takes it over once the request is sent.
_otel_git_push_register() {
  _otel_git_push_span_handle=""
  _otel_github_context_registrable || \return 0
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
  local repository=""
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
      --repo=*) local repository="${1#--repo=}" ;;
      -o | --push-option | --receive-pack | --exec | --repo)
        \[ "$#" -ge 2 ] || return 0
        if \[ "$1" = --repo ]; then local repository="$2"; fi
        shift
        ;;
      -*) ;;
      *)
        if \[ "$repository_seen" = 0 ]; then local repository_seen=1 repository="$1"; else local refspecs="$refspecs
$1"; fi
        ;;
    esac
    shift
  done
  while \[ "$#" -gt 0 ]; do
    if \[ "$repository_seen" = 0 ]; then local repository_seen=1 repository="$1"; else local refspecs="$refspecs
$1"; fi
    shift
  done
  if \[ "$all" = 1 ]; then
    local revisions="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} for-each-ref --format='%(refname):%(refname)' refs/heads 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
  elif \[ -z "$refspecs" ]; then
    # without a refspec, the current branch is pushed, but not with --tags, which only pushes tags then (and a tag points at a commit pushed earlier)
    if \[ "$tags" = 1 ]; then return 0; fi
    local revisions=HEAD:
  else
    local revisions=""
    while IFS= \read -r refspec; do
      if \[ "$is_tag" = 1 ]; then
        local is_tag=0
        local revisions="$revisions
refs/tags/$refspec:"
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
      local destination=""
      case "$source" in *:*) local destination="${source#*:}" ;; esac
      local source="${source%%:*}"
      \[ -n "$source" ] || continue
      local revisions="$revisions
$source:$destination"
    done <<_otel_git_end_of_input
$refspecs
_otel_git_end_of_input
  fi
  if \[ -z "$(\printf '%s' "$revisions" | \tr -d '\n')" ]; then return 0; fi
  while IFS= \read -r revision; do
    \[ -n "$revision" ] || continue
    local source="${revision%%:*}"
    local destination="${revision#*:}"
    local sha="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} rev-parse --verify --quiet "$source^{commit}" 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
    case "$sha" in
      '' | *[!0-9a-f]*) continue ;;
    esac
    # the context is registered for the pushed ref and commit, because the same commit can be pushed to many refs, and only the push to the ref that triggers a workflow is its cause
    local source_ref="$(\git ${directory:+-C "$directory"} ${git_dir:+--git-dir="$git_dir"} rev-parse --symbolic-full-name "$source" 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
    case "$destination" in
      refs/*) ;;
      '') local destination="$source_ref" ;;
      *)
        case "$source_ref" in
          refs/tags/*) local destination="refs/tags/$destination" ;;
          *) local destination="refs/heads/$destination" ;;
        esac
        ;;
    esac
    case "$destination" in
      refs/*) ;;
      *) continue ;; # a commit without a name and without a destination cannot be pushed
    esac
    # without a trace of our own, nobody would take over the span
    if \[ -z "$_otel_git_push_span_handle" ] && \[ -z "${GIT_TRACE_CURL:-}" ] && \[ -n "${TRACEPARENT:-}${B3:-}" ] && _otel_git_push_is_http "$directory" "$git_dir" "$repository"; then
      _otel_git_push_span_handle="$(otel_span_start CLIENT 'git push')"
      if \[ -n "$_otel_git_push_span_handle" ]; then otel_span_activate "$_otel_git_push_span_handle"; fi
    fi
    _otel_github_context_save content push "$destination" "$sha" || true
  done <<_otel_git_end_of_input
$revisions
_otel_git_end_of_input
  if \[ -n "$_otel_git_push_span_handle" ]; then otel_span_deactivate; fi
  return 0
}

# the data of the trace can only be filtered with a grep that passes on every line right away (busybox grep, for example, cannot), the answer is kept for the rest of the shell.
_otel_git_trace_can_filter() {
  if \[ -z "${_otel_git_trace_filter:-}" ]; then
    if \echo x | \grep --line-buffered -q x 1>/dev/null 2>/dev/null; then _otel_git_trace_filter=1; else _otel_git_trace_filter=0; fi
  fi
  \[ "$_otel_git_trace_filter" = 1 ]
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
  _otel_git_push_register "$@" || true
  if \[ -z "${GIT_TRACE_CURL:-}" ]; then
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    local trace_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.trace.git.pipe.XXXXXXXXXX)"
    \mkfifo "$trace_pipe"
    if _otel_git_trace_can_filter; then
      # with data, the trace reports the size of every chunk of a body, but also dumps its content, many lines per chunk, which is far too much for the parser in shell.
      # so a grep in between drops the dump and keeps the rest. it must pass on every line right away, so the spans get the right times, which needs --line-buffered.
      # the grep never sees the end of the pipe (it is opened for reading and writing, because every git process opens and closes it on its own), so it is stopped after the parser is done.
      local filtered_trace_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.trace.git.filtered.pipe.XXXXXXXXXX)"
      \mkfifo "$filtered_trace_pipe"
      \grep --line-buffered -v -e '<= Recv data: ' -e '=> Send data: ' -e ' SSL data' <>"$trace_pipe" >"$filtered_trace_pipe" 2>/dev/null &
      local filter_pid="$!"
      _otel_pipe_git_trace "$trace_pipe" 1 "$_otel_git_push_span_handle" <"$filtered_trace_pipe" &
      local trace_pid="$!"
      export GIT_TRACE_CURL="$trace_pipe"
    else
      _otel_pipe_git_trace "$trace_pipe" 0 "$_otel_git_push_span_handle" <>"$trace_pipe" &
      local trace_pid="$!"
      export GIT_TRACE_CURL="$trace_pipe"
      export GIT_TRACE_CURL_NO_DATA=1
    fi
  fi
  local ssh_command="${GIT_SSH_COMMAND:-$(\git config core.sshCommand 2>/dev/null || true)}" # SKIP_DEPENDENCY_CHECK
  case "$1:${ssh_command:-ssh}" in
    -c* | -C*) local ssh_assignment="" ;; # the ssh command may be overridden for this invocation only, which we cannot see
    *:ssh | *:'ssh '*) local ssh_assignment="GIT_SSH_COMMAND=$(_otel_escape_arg "otel4sh ${ssh_command:-ssh}")" ;;
    *) local ssh_assignment="" ;;
  esac
  local exit_code=0
  # shellcheck disable=SC2086 # the variable is either empty or one already escaped assignment word, it must expand to nothing or to exactly that word inside the eval
  \eval OTEL_SHELL_COMMANDLINE_OVERRIDE="$(_otel_escape_arg "$cmdline")" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE=0 OTEL_SHELL_AUTO_INJECTED=TRUE $ssh_assignment _otel_call "$(_otel_inject_git_arguments "$@")" || exit_code="$?"
  if \[ -n "${trace_pid:-}" ]; then
    unset GIT_TRACE_CURL
    unset GIT_TRACE_CURL_NO_DATA
    \echo "$trace_pipe" >"$trace_pipe"
    \wait "$trace_pid" || true
    if \[ -n "${filter_pid:-}" ]; then
      \kill "$filter_pid" 2>/dev/null || true
      \wait "$filter_pid" 2>/dev/null || true
      \rm -f "$filtered_trace_pipe"
    fi
    \rm -f "$trace_pipe"
  fi
  if \[ "$job_control" = 1 ]; then \set -m; fi
  return "$exit_code"
}

# the trace reports the size of every chunk of headers it sends or receives, and, unless GIT_TRACE_CURL_NO_DATA=1, of every chunk of a body (as sent, i.e., compressed, but without the framing of chunked transfers).
# without the data, the size of a body is known only from a content-length header.
# a size printed with leading zeros would be read as octal by the shell, so they are stripped.
_otel_git_trace_number() {
  local number="${1%% *}"
  local number="${number#"${number%%[!0]*}"}"
  case "$number" in
    '') \echo 0 ;;
    *[!0-9]*) ;;
    *) \echo "$number" ;;
  esac
}

# ends a span of the trace, adds the total sizes where they are known, and observes the body sizes in the http client metrics.
# arguments: span handle, method, scheme, host, port, protocol version, response status code, request header bytes, request body size, response header bytes, response body size.
# a body size is empty if it is unknown, i.e., if the body was sent in chunks (or not announced with a length).
_otel_git_trace_span_end() {
  local span_handle="$1"
  local method="$2"
  local scheme="$3"
  local host="$4"
  local port="$5"
  local version="$6"
  local response_code="$7"
  local request_header_size="${8:-0}"
  local request_body_size="$9"
  shift 9
  local response_header_size="${1:-0}"
  local response_body_size="$2"
  # without a response, nothing was received, not even an empty body
  if \[ -z "$response_code" ]; then local response_body_size=""; fi
  if \[ -n "$request_body_size" ] && \[ "$request_body_size" -gt 0 ]; then otel_span_attribute_typed "$span_handle" int http.request.body.size="$request_body_size"; fi
  if \[ -n "$response_body_size" ]; then otel_span_attribute_typed "$span_handle" int http.response.body.size="$response_body_size"; fi
  if \[ -n "$request_body_size" ] && \[ "$request_header_size" -gt 0 ]; then otel_span_attribute_typed "$span_handle" int http.request.size="$((request_header_size + request_body_size))"; fi
  if \[ -n "$response_body_size" ] && \[ "$response_header_size" -gt 0 ]; then otel_span_attribute_typed "$span_handle" int http.response.size="$((response_header_size + response_body_size))"; fi
  otel_span_end "$span_handle"
  if \[ -n "$request_body_size" ] && \[ "$request_body_size" -gt 0 ]; then
    if \[ -z "${_otel_git_http_client_request_body_size_handle:-}" ]; then _otel_git_http_client_request_body_size_handle="$(otel_counter_create histogram http.client.request.body.size By '' 'Size of HTTP client request bodies')"; fi
    local observation_handle="$(otel_observation_create "$request_body_size")"
    _otel_git_trace_observation_attributes "$observation_handle" "$method" "$scheme" "$host" "$port" "$version" "$response_code"
    otel_counter_observe "$_otel_git_http_client_request_body_size_handle" "$observation_handle"
  fi
  if \[ -n "$response_body_size" ]; then
    if \[ -z "${_otel_git_http_client_response_body_size_handle:-}" ]; then _otel_git_http_client_response_body_size_handle="$(otel_counter_create histogram http.client.response.body.size By '' 'Size of HTTP client response bodies')"; fi
    local observation_handle="$(otel_observation_create "$response_body_size")"
    _otel_git_trace_observation_attributes "$observation_handle" "$method" "$scheme" "$host" "$port" "$version" "$response_code"
    otel_counter_observe "$_otel_git_http_client_response_body_size_handle" "$observation_handle"
  fi
}

_otel_git_trace_observation_attributes() {
  otel_observation_attribute_typed "$1" string http.request.method="$2"
  otel_observation_attribute_typed "$1" string url.scheme="$3"
  otel_observation_attribute_typed "$1" string server.address="$4"
  otel_observation_attribute_typed "$1" int server.port="$5"
  otel_observation_attribute_typed "$1" string network.protocol.name=http
  otel_observation_attribute_typed "$1" string network.protocol.version="$6"
  if \[ -n "$7" ]; then otel_observation_attribute_typed "$1" int http.response.status_code="$7"; fi
}

# turns a header line of the trace into a span attribute, like the curl instrumentation does, but leaves out headers that may carry credentials (git redacts most of them in the trace, but not all).
_otel_git_trace_header() {
  local span_handle="$1"
  local direction="$2"
  local name="$(\printf '%s' "${3%%:*}" | \tr '[:upper:]' '[:lower:]')"
  local value="${3#*:}"
  local value="${value# }"
  case "$name" in
    '' | *' '* | authorization | proxy-authorization | cookie | set-cookie | *token | *key | *secret) return 0 ;;
  esac
  otel_span_attribute_typed "$span_handle" +string[1] http."$direction".header."$name"="$value"
}

_otel_git_trace_request() {
  local span_handle="$1"
  local url_path="${8%%\?*}"
  local query="${8#"$url_path"}"
  otel_span_attribute_typed "$span_handle" string network.transport=tcp
  otel_span_attribute_typed "$span_handle" string network.protocol.name=http
  otel_span_attribute_typed "$span_handle" string network.protocol.version="$6"
  otel_span_attribute_typed "$span_handle" string server.address="$4"
  otel_span_attribute_typed "$span_handle" int server.port="$5"
  if \[ -n "$7" ]; then
    otel_span_attribute_typed "$span_handle" string network.peer.address="$7"
    otel_span_attribute_typed "$span_handle" int network.peer.port="$5"
  fi
  otel_span_attribute_typed "$span_handle" string url.full="$3://$4:$5$8"
  otel_span_attribute_typed "$span_handle" string url.path="$url_path"
  otel_span_attribute_typed "$span_handle" string url.query="${query#\?}"
  otel_span_attribute_typed "$span_handle" string url.scheme="$3"
  otel_span_attribute_typed "$span_handle" string http.request.method="$2"
}

_otel_git_trace_request_header() {
  _otel_git_trace_header "$1" request "$2"
  case "${2%% *}" in
    [Uu]ser-[Aa]gent:) otel_span_attribute_typed "$1" string user_agent.original="${2#* }" ;;
  esac
}

# the second argument tells whether the trace has the data (1) or not (0), see above. The third one is the span started up front for the request that pushes, if any.
_otel_pipe_git_trace() {
  local sentinel="$1"
  local with_data="${2:-0}"
  local push_span_handle="${3:-}"
  local is_push=0
  local request_headers=""
  local span_handle=""
  local host=""
  local ip=""
  local port=""
  local scheme=http
  local method=""
  local version=""
  local response_code=""
  local header_size=0
  local request_header_size=0
  local request_body_size=""
  local response_header_size=0
  local response_body_size=""
  while \read -r line; do
    if \[ "$line" = "$sentinel" ]; then break; fi
    case "$line" in
      *'== Info: Connected to '* | *'== Info: Established connection to '* | *'== Info: Closing connection'* | *'== Info: closing connection'* | *'== Info: shutting down connection'* | *'== Info: Connection #'*' left intact')
        if \[ -n "$span_handle" ]; then
          _otel_git_trace_span_end "$span_handle" "$method" "$scheme" "$host" "$port" "$version" "$response_code" "$request_header_size" "$request_body_size" "$response_header_size" "$response_body_size"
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
      *'=> Send header, '*' bytes'*)
        # the size of the request headers comes right before them, so it is kept until the request line starts the span
        local header_size="$(_otel_git_trace_number "${line#*'=> Send header, '}")"
        ;;
      *'=> Send header:'*)
        local message="${line#*'=> Send header:'}"
        local message="${message# }"
        local first="${message%% *}"
        case "$first" in
          '')
            # the headers are complete
            if \[ "$is_push" = 1 ] && \[ -n "$span_handle" ]; then
              otel_span_cancel "$span_handle"
              local span_handle="$push_span_handle"
              local push_span_handle=""
              otel_span_name "$span_handle" "$method"
              _otel_git_trace_request "$span_handle" "$method" "$scheme" "$host" "$port" "$version" "$ip" "$target"
              while \read -r header; do
                if \[ -n "$header" ]; then _otel_git_trace_request_header "$span_handle" "$header"; fi
              done <<_otel_git_end_of_input
$request_headers
_otel_git_end_of_input
            fi
            local is_push=0
            ;;
          CONNECT) ;;
          *:)
            if \[ -n "$span_handle" ]; then
              _otel_git_trace_request_header "$span_handle" "$message"
              if \[ "$is_push" = 1 ]; then
                local request_headers="$request_headers$message
"
              fi
              case "$first" in
                [Cc]ontent-[Ll]ength:)
                  # before a large push, git probes for authentication with an empty request (a single flush packet of 4 bytes) to the same url
                  if \[ "$(_otel_git_trace_number "${message#* }")" = 4 ]; then local is_push=0; fi
                  if \[ "$with_data" = 0 ]; then local request_body_size="$(_otel_git_trace_number "${message#* }")"; fi
                  ;;
              esac
            fi
            ;;
          *)
            if \[ -n "$span_handle" ]; then _otel_git_trace_span_end "$span_handle" "$method" "$scheme" "$host" "$port" "$version" "$response_code" "$request_header_size" "$request_body_size" "$response_header_size" "$response_body_size"; fi
            local method="$first"
            local version="${message##*HTTP/}"
            local response_code=""
            local request_header_size="$header_size"
            local header_size=0
            # a request without a content-length has no body, unless it is sent in chunks, then its size stays unknown
            local request_body_size=0
            local response_header_size=0
            if \[ "$with_data" = 1 ]; then local response_body_size=0; else local response_body_size=""; fi
            local target="${message#* }"
            local target="${target%% *}"
            local span_handle="$(otel_span_start CLIENT "$method")"
            _otel_git_trace_request "$span_handle" "$method" "$scheme" "$host" "$port" "$version" "$ip" "$target"
            local request_headers=""
            # the time is only right now, but whether it is the request that pushes is only known after its headers
            local is_push=0
            if \[ -n "$push_span_handle" ] && \[ "$method" = POST ]; then
              case "${target%%\?*}" in
                */git-receive-pack)
                  local is_push=1
                  otel_span_restart "$push_span_handle"
                  ;;
              esac
            fi
            ;;
        esac
        ;;
      *'=> Send data, '*' bytes'*)
        if \[ -n "$span_handle" ]; then
          local size="$(_otel_git_trace_number "${line#*'=> Send data, '}")"
          local request_body_size="$((${request_body_size:-0} + ${size:-0}))"
        fi
        ;;
      *'<= Recv data, '*' bytes'*)
        if \[ -n "$span_handle" ]; then
          local size="$(_otel_git_trace_number "${line#*'<= Recv data, '}")"
          local response_body_size="$((${response_body_size:-0} + ${size:-0}))"
        fi
        ;;
      *'<= Recv header, '*' bytes'*)
        if \[ -n "$span_handle" ]; then
          local size="$(_otel_git_trace_number "${line#*'<= Recv header, '}")"
          local response_header_size="$((response_header_size + ${size:-0}))"
        fi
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
      *'<= Recv header: '*)
        if \[ -n "$span_handle" ]; then
          local message="${line#*'<= Recv header: '}"
          _otel_git_trace_header "$span_handle" response "$message"
          case "${message%% *}" in
            [Cc]ontent-[Ll]ength:) if \[ "$with_data" = 0 ]; then local response_body_size="$(_otel_git_trace_number "${message#* }")"; fi ;;
          esac
        fi
        ;;
    esac
    case "$line" in
      *'=> Send header: '[Tt]ransfer-[Ee]ncoding:*[Cc]hunked*) if \[ "$with_data" = 0 ]; then local request_body_size=""; fi ;;
    esac
  done
  if \[ -n "$span_handle" ]; then _otel_git_trace_span_end "$span_handle" "$method" "$scheme" "$host" "$port" "$version" "$response_code" "$request_header_size" "$request_body_size" "$response_header_size" "$response_body_size"; fi
  # nothing was pushed (rejected, up to date, ...), but the context is registered already and wins over the one of a retry, so the span must exist
  if \[ -n "$push_span_handle" ]; then otel_span_end "$push_span_handle"; fi
}

_otel_alias_prepend git _otel_inject_git
