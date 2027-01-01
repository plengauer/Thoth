#!/bin/false
# shellcheck shell=bash

# Instruments curl by creating a client span and metrics for every HTTP request.
# It propagates context via request headers and follows the verbose output of curl to fill in details like the address,
# status, and headers of requests and responses, including redirects.
# Calls to well-known LLM APIs additionally get the generative AI attributes, like model, token usage, and messages.

# curl -v https://www.google.at => curl -v https://www.google.at -H 'traceparent: 00-XXXXXX-01'

_otel_propagate_curl() {
  case "$-" in
    *m*)
      local job_control=1
      \set +m
      ;;
    *) local job_control=0 ;;
  esac
  local file=/usr/share/opentelemetry_shell/agent.instrumentation.http/libinjecthttpheader.so
  local is_injected=0
  # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
  if \[ -f "$file" ] && ! \ldd "$file" 2>/dev/null | \grep -q 'not found' && ! (\[ "$_otel_shell" = 'busybox sh' ] && \help | \tail -n +3 | \grep -q curl); then
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    export OTEL_SHELL_INJECT_HTTP_SDK_PIPE="$_otel_remote_sdk_pipe"
    # shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
    export OTEL_SHELL_INJECT_HTTP_HANDLE_FILE="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.curl.handle.XXXXXXXXXX)"
    is_injected=1
    local OLD_LD_PRELOAD="${LD_PRELOAD:-}"
    export LD_PRELOAD="$file"
    if \[ -n "$OLD_LD_PRELOAD" ]; then
      export LD_PRELOAD="$LD_PRELOAD:$OLD_LD_PRELOAD"
    fi
  fi
  if _otel_curl_is_verbose "$@"; then local is_verbose=1; else local is_verbose=0; fi
  local api="$(_otel_curl_guess_api "$@")"
  if \[ -n "$api" ]; then
    local span_handle_forward="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.span_handle_forward.curl.pipe.XXXXXXXXXX)"
    \mkfifo "$span_handle_forward"
  fi
  local stderr_pipe="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.stderr.curl.pipe.XXXXXXXXXX)"
  \mkfifo "$stderr_pipe"
  _otel_pipe_curl_stderr "$is_verbose" "${OTEL_SHELL_INJECT_HTTP_HANDLE_FILE:-}" "${span_handle_forward:-/dev/null}" <"$stderr_pipe" >&2 &
  local stderr_pid="$!"
  if \[ -n "${TRACEPARENT:-}" ]; then \set -- "$@" -H "traceparent: $TRACEPARENT" -H "tracestate: ${TRACESTATE:-}"; fi
  if \[ -n "${B3:-}" ]; then \set -- "$@" -H "b3: $B3"; fi
  if \[ -n "${BAGGAGE:-}" ]; then \set -- "$@" -H "baggage: $BAGGAGE"; fi
  \set -- "$@" -v --no-progress-meter
  local exit_code=0
  if \[ -n "$api" ]; then _otel_call_curl_api "$span_handle_forward" "$api" "$@"; else _otel_call "$@"; fi 2>"$stderr_pipe" || exit_code="$?"
  if \[ "$is_injected" = 1 ]; then
    if \[ -n "${OLD_LD_PRELOAD:-}" ]; then
      export LD_PRELOAD="$OLD_LD_PRELOAD"
    else
      unset LD_PRELOAD
    fi
    unset OTEL_SHELL_INJECT_HTTP_HANDLE_FILE
    unset OTEL_SHELL_INJECT_HTTP_SDK_PIPE
  fi
  \wait "$stderr_pid" || true
  \rm -rf "$stderr_pipe"
  if \[ -n "$api" ]; then \rm -rf "$span_handle_forward"; fi
  if \[ "$job_control" = 1 ]; then \set -m; fi
  return "$exit_code"
}

# * processing: http://www.google.at
# *   Trying 142.250.185.131:80...
# * Connected to www.google.at (142.250.185.131) port 80
# > GET / HTTP/1.1
# > Host: www.google.at
# > User-Agent: curl/8.2.1
# > Accept: */*
# >
# < HTTP/1.1 200 OK
# < Date: Mon, 01 Apr 2024 12:07:04 GMT
# < Expires: -1
# < Cache-Control: private, max-age=0
# < Content-Type: text/html; charset=ISO-8859-1
# < Content-Security-Policy-Report-Only: object-src 'none';base-uri 'self';script-src 'nonce-XyxOUCdoVMoXXWssicVB8w' 'strict-dynamic' 'report-sample' 'unsafe-eval' 'unsafe-inline' https: http:;report-uri https://csp.withgoogle.com/csp/gws/other-hp
# < Server: gws
# < X-XSS-Protection: 0
# < X-Frame-Options: SAMEORIGIN
# < Set-Cookie: AEC=Ae3NU9Nf2b8VcyzvNeUwJ8BRqswj9ZwLzRocK-cNggFOpCvbR23FNIaZnbs; expires=Sat, 28-Sep-2024 12:07:04 GMT; path=/; domain=.google.at; Secure; HttpOnly; SameSite=lax
# < Accept-Ranges: none
# < Vary: Accept-Encoding
# < Transfer-Encoding: chunked
# <
# { [11811 bytes data]
# * Connection #0 to host www.google.at left intact

_otel_pipe_curl_stderr() {
  local is_verbose="$1"
  local span_handle_file="$2"
  local span_handle_file_forward="${3:-/dev/null}"
  local span_handle=""
  local host=""
  local ip=""
  local port=""
  local is_tls=0
  local response_code=""
  local is_receiving=1
  local terminated=0
  local http_client_request_duration_handle="$(otel_counter_create histogram http.client.request.duration s '0.005,0.01,0.025,0.05,0.075,0.1,0.25,0.5,0.75,1,2.5,5,7.5,10' 'Duration of HTTP client requests')"
  local http_client_request_body_size_handle="$(otel_counter_create histogram http.client.request.body.size By '' 'Size of HTTP client request bodies')"
  local http_client_response_body_size_handle="$(otel_counter_create histogram http.client.response.body.size By '' 'Size of HTTP client response bodies')"
  local http_client_open_connections_handle="$(otel_counter_create up_down_counter http.client.open_connections '{connection}' 'Number of outbound HTTP connections that are currently active or idle on the client')"
  local http_client_connection_duration_handle="$(otel_counter_create histogram http.client.connection.duration s '0.01,0.02,0.05,0.1,0.2,0.5,1,2,5,10,30,60,120,300' 'The duration of the successfully established outbound HTTP connections')"
  local http_client_active_requests="$(otel_counter_create up_down_counter http.client.active_requests '{request}' 'Number of active HTTP requests')"
  while \read -r line; do
    if _otel_string_starts_with "$line" "*   Trying "; then
      local is_tls=0
    elif _otel_string_starts_with "$line" "* SSL connection using "; then
      local is_tls=1
    elif _otel_string_starts_with "$line" "* Connected to "; then # * Connected to www.google.at (142.250.185.131) port 80
      local host="$(\printf '%s' "$line" | \cut -d ' ' -f 4)"
      local ip="$(\printf '%s' "$line" | \cut -d ' ' -f 5 | \tr -d '()')"
      local port="$(\printf '%s' "$line" | \cut -d ' ' -f 7)"
    elif _otel_string_starts_with "$line" "* Established connection to "; then # * Established connection to www.google.com (172.217.18.4 port 443) from 172.31.41.64 port 39476
      local host="$(\printf '%s' "$line" | \cut -d ' ' -f 5)"
      local ip="$(\printf '%s' "$line" | \cut -d ' ' -f 6 | \tr -d '()')"
      local port="$(\printf '%s' "$line" | \cut -d ' ' -f 8 | \tr -d '()')"
    fi
    if \[ -n "$span_handle" ] && (_otel_string_starts_with "$line" "* shutting down connection " || _otel_string_starts_with "$line" "* closing connection " || _otel_string_starts_with "$line" "* Closing connection" || (_otel_string_starts_with "$line" "* Connection " && _otel_string_ends_with "$line" " left intact") || _otel_string_starts_with "$line" "* Connected to " || _otel_string_starts_with "$line" "* processing: " || (\[ "$is_receiving" = 1 ] && _otel_string_starts_with "$line" "> ") ); then
      local time_end="$(\date +%s.%N)"
      {
        if \[ -n "$response_code" ]; then \echo "END"; else \echo "TERMINATE"; fi >"$span_handle_file_forward"
        otel_span_end "$span_handle"
      } &
      local terminated=1
      local span_handle_file_forward=/dev/null
      local span_handle=""
      local observation_handle="$(otel_observation_create "$(\python3 -c "print(str($time_end - $time_start))")")"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_observation_attribute_typed "$observation_handle" string http.request.method="$method"
      otel_observation_attribute_typed "$observation_handle" int http.response.status_code="$response_code"
      otel_counter_observe "$http_client_request_duration_handle" "$observation_handle"
      local observation_handle="$(otel_observation_create "$(\python3 -c "print(str($time_end - $time_start))")")"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_counter_observe "$http_client_connection_duration_handle" "$observation_handle"
      local observation_handle="$(otel_observation_create -1)"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_observation_attribute_typed "$observation_handle" string http.request.method="$method"
      otel_counter_observe "$http_client_active_requests" "$observation_handle"
      local observation_handle="$(otel_observation_create -1)"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
      otel_observation_attribute_typed "$observation_handle" string network.peer.address="$ip"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_observation_attribute_typed "$observation_handle" string http.connection.state=active
      otel_counter_observe "$http_client_open_connections_handle" "$observation_handle"
    fi
    if \[ -z "$span_handle" ] && \[ -n "$host" ] && \[ -n "$ip" ] && \[ -n "$port" ] && _otel_string_starts_with "$line" "> " && \[ "$is_receiving" = 1 ]; then
      local is_receiving=0
      local time_start="$(\date +%s.%N)"
      local protocol="$(\printf '%s' "$line" | \cut -d ' ' -f 4 | \cut -d / -f 1 | \tr '[:upper:]' '[:lower:]')"
      local version="$(\printf '%s' "$line" | \cut -d ' ' -f 4 | \cut -d / -f 2)"
      if \[ "$protocol" = http ] && (\[ "$is_tls" = 1 ] || \[ "$port" = 443 ]); then local protocol=https; fi
      local path_and_query="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
      local method="$(\printf '%s' "$line" | \cut -d ' ' -f 2)"
      local response_code=""
      local observation_handle="$(otel_observation_create 1)"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
      otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
      otel_observation_attribute_typed "$observation_handle" string network.peer.address="$ip"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_observation_attribute_typed "$observation_handle" string http.connection.state=active
      otel_counter_observe "$http_client_open_connections_handle" "$observation_handle"
      local observation_handle="$(otel_observation_create 1)"
      otel_observation_attribute_typed "$observation_handle" string server.address="$host"
      otel_observation_attribute_typed "$observation_handle" int server.port="$port"
      otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
      otel_observation_attribute_typed "$observation_handle" string http.request.method="$method"
      otel_counter_observe "$http_client_active_requests" "$observation_handle"
      if \[ -n "$span_handle_file" ] && \[ -f "$span_handle_file" ]; then
        local span_handle="$(\cat "$span_handle_file")"
        \rm "$span_handle_file"
      fi
      if \[ -z "$span_handle" ]; then
        local span_handle="$(otel_span_start CLIENT "$(\printf '%s' "$line" | \cut -d ' ' -f 2)")"
      else
        otel_span_name "$span_handle" "$(\printf '%s' "$line" | \cut -d ' ' -f 2)"
      fi
      \echo "$span_handle" >"$span_handle_file_forward"
      otel_span_attribute_typed "$span_handle" string network.transport=tcp
      otel_span_attribute_typed "$span_handle" string network.protocol.name="${protocol%s}"
      otel_span_attribute_typed "$span_handle" string network.protocol.version="$version"
      otel_span_attribute_typed "$span_handle" string network.peer.address="$ip"
      otel_span_attribute_typed "$span_handle" int network.peer.port="$port"
      otel_span_attribute_typed "$span_handle" string server.address="$host"
      otel_span_attribute_typed "$span_handle" int server.port="$port"
      otel_span_attribute_typed "$span_handle" string url.full="$protocol://$host:$port$path_and_query"
      otel_span_attribute_typed "$span_handle" string url.path="$(\printf '%s' "$path_and_query" | \cut -d '?' -f 1)"
      otel_span_attribute_typed "$span_handle" string url.query="$(\printf '%s' "$path_and_query" | \cut -sd '?' -f 2-)"
      otel_span_attribute_typed "$span_handle" string url.scheme="$protocol"
      otel_span_attribute_typed "$span_handle" string http.request.method="$method"
      otel_span_attribute_typed "$span_handle" string user_agent.original=curl
    fi
    # The parsing of the verbose output below is duplicated in agent.instrumentation.gh.sh, because gh prints the same curl-style trace lines.
    # Sharing it would need a function that takes about ten shell variables by name, which is a refactoring of both instrumentations, so until then the copy is accepted.
    # jscpd:ignore-start
    if \[ -n "$span_handle" ]; then
      if _otel_string_starts_with "$line" "< HTTP/"; then
        local response_code="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
        otel_span_attribute_typed "$span_handle" int http.response.status_code="$response_code"
        if \[ "$response_code" -ge 400 ]; then otel_span_error "$span_handle"; fi
        \echo "$response_code" >"$span_handle_file_forward"
        #     elif _otel_string_starts_with "$line" "} [" && _otel_string_contains "bytes data]"; then
        #       otel_span_attribute_typed "$span_handle" +int http.request.body.size="$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d '[')"
        #     elif _otel_string_starts_with "$line" "{ [" && _otel_string_contains "bytes data]"; then
        #       otel_span_attribute_typed "$span_handle" +int http.response.body.size="$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d '[')"
      elif _otel_string_starts_with "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "> user-agent: "; then
        otel_span_attribute_typed "$span_handle" string user_agent.original="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      elif _otel_string_starts_with "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "> content-length: "; then
        otel_span_attribute_typed "$span_handle" int http.request.body.size="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
        local observation_handle="$(otel_observation_create "$(\printf '%s' "$line" | \cut -d ' ' -f 3)")"
        otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
        otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
        otel_observation_attribute_typed "$observation_handle" string server.address="$host"
        otel_observation_attribute_typed "$observation_handle" int server.port="$port"
        otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
        otel_observation_attribute_typed "$observation_handle" string http.request.method="$method"
        otel_observation_attribute_typed "$observation_handle" int http.response.status_code="$response_code"
        otel_counter_observe "$http_client_request_body_size_handle" "$observation_handle"
      elif _otel_string_starts_with "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "< content-length: "; then
        otel_span_attribute_typed "$span_handle" int http.response.body.size="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
        local observation_handle="$(otel_observation_create "$(\printf '%s' "$line" | \cut -d ' ' -f 3)")"
        otel_observation_attribute_typed "$observation_handle" string network.protocol.name="${protocol%s}"
        otel_observation_attribute_typed "$observation_handle" string network.protocol.version="$version"
        otel_observation_attribute_typed "$observation_handle" string server.address="$host"
        otel_observation_attribute_typed "$observation_handle" int server.port="$port"
        otel_observation_attribute_typed "$observation_handle" string url.scheme="$protocol"
        otel_observation_attribute_typed "$observation_handle" string http.request.method="$method"
        otel_observation_attribute_typed "$observation_handle" int http.response.status_code="$response_code"
        otel_counter_observe "$http_client_response_body_size_handle" "$observation_handle"
      fi
      if _otel_string_starts_with "$line" "> " && _otel_string_contains "$line" ": " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "authorization: " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "token: " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "key: " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "cookie: "; then
        otel_span_attribute_typed "$span_handle" +string[1] http.request.header."$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d ':' | \tr '[:upper:]' '[:lower:]')"="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      elif _otel_string_starts_with "$line" "< " && _otel_string_contains "$line" ": " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "cookie: "; then
        otel_span_attribute_typed "$span_handle" +string[1] http.response.header."$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d ':' | \tr '[:upper:]' '[:lower:]')"="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      fi
    fi
    # jscpd:ignore-end
    if _otel_string_starts_with "$line" "< "; then local is_receiving=1; fi
    if \[ "$is_verbose" = 1 ] || ! (_otel_string_starts_with "$line" "* " || _otel_string_starts_with "$line" "> " || _otel_string_starts_with "$line" "< " || _otel_string_starts_with "$line" "{ " || _otel_string_starts_with "$line" "} "); then
      \echo "$line"
    fi
  done
  if \[ "$terminated" = 0 ]; then \echo "TERMINATE" >"$span_handle_file_forward"; fi
  if \[ -n "$span_handle" ]; then otel_span_end "$span_handle"; fi
  \wait
}

_otel_curl_is_verbose() {
  while \[ "$#" -gt 0 ]; do
    case "$1" in
      --verbose) return 0 ;;
      --*) ;;
      -*v*)
        case "${1%%v*}" in
          -*[!aBfgGiIjJklLMnNOpqRsSVZ012346#:]*) ;;
          *) return 0 ;;
        esac
        ;;
    esac
    shift
  done
  return 1
}

_otel_curl_guess_api() {
  while \[ "$#" -gt 0 ]; do
    case "$1" in
      'https://api.openai.com/'*)
        \echo llm_openai
        break
        ;;
      'https://models.github.ai/inference/'*)
        \echo llm_openai
        break
        ;;
      'https://models.github.ai/'*'/inference/'*)
        \echo llm_openai
        break
        ;;
      'https://api.githubcopilot.com/responses')
        \echo llm_openai
        break
        ;;
    esac
    shift
  done
}

_otel_call_curl_api() {
  local span_handle_file="$1"
  shift
  local api="$1"
  shift
  local request_file="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.api.request.curl.pipe.XXXXXXXXXX)"
  case "$api" in
    llm_openai) local response_processor=_otel_curl_record_api_response_llm_openai ;;
  esac
  local request="$(_otel_curl_get_input_type "$@")"
  local exit_code_file="$(\mktemp)"
  \echo 0 >"$exit_code_file"
  case "$request" in
    @-) \tee "$request_file" | { _otel_call "$@" || \echo "$?" >"$exit_code_file"; } ;;
    @*)
      if \[ -f "${request#@}" ]; then \cat <"${request#@}"; fi >"$request_file"
      { _otel_call "$@" || \echo "$?" >"$exit_code_file"; }
      ;;
    *)
      \printf '%s' "$request" >"$request_file"
      { _otel_call "$@" || \echo "$?" >"$exit_code_file"; }
      ;;
  esac | if \[ -n "${response_processor:-}" ]; then $response_processor "$request_file" "$span_handle_file"; else
    while IFS= \read -r _otel_msg <"$span_handle_file"; do \[ "$_otel_msg" = "TERMINATE" ] && break; done
    \cat
  fi
  local exit_code="$(\cat "$exit_code_file")"
  \rm -rf "$exit_code_file" "$request_file"
  return "$exit_code"
}

_otel_curl_get_input_type() {
  while \[ "$#" -ge 2 ]; do
    case "$1" in
      -d | --data | --data-* | --json)
        \echo "$2"
        break
        ;;
      -d*)
        \echo "${1#-d}"
        break
        ;;
    esac
    shift
  done
}

_otel_curl_genai_capture_message_content_mode() {
  \printf '%s' "${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-NO_CONTENT}" | \tr '[:upper:]' '[:lower:]'
}

_otel_curl_genai_capture_prompt_on_spans() {
  case "$(_otel_curl_genai_capture_message_content_mode)" in
    true | span_only | span_and_event) return 0 ;;
    *) return 1 ;;
  esac
}

_otel_curl_genai_normalize_messages() {
  \jq -c '.messages // null' 2>/dev/null |
    \jq -c 'if type == "array" then . else null end' 2>/dev/null |
    \jq -c '
      map(
        if .tool_call_id? != null then
          {
            "role": (.role // "user"),
            "parts": [ { "type": "tool_call_response", "id": .tool_call_id, "result": (.content // .result // "") } ]
          }
        else
          {
            "role": (.role // "user"),
            "parts":
              (
                if (.content? | type) == "array" then
                  [ .content[] |
                    if type == "string" then
                      { "type": "text", "content": . }
                    elif type == "object" and ((.type? == "text") or (.type? == "input_text")) and ((.text? != null) or (.content? != null)) then
                      { "type": "text", "content": (.text // .content | tostring) }
                    elif type == "object" and .type? != null then
                      .
                    elif type == "object" then
                      { "type": "text", "content": tojson }
                    else
                      { "type": "text", "content": tostring }
                    end # SKIP_DEPENDENCY_CHECK
                  ]
                elif (.tool_calls? | type) == "array" and .content? == null then
                  [ .tool_calls[] |
                    {
                      "type": "tool_call",
                      "id": (.id // .tool_call_id // null),
                      "name": (.function.name // .name // null),
                      "arguments": (if .function.arguments? == null then (.arguments // null) else (.function.arguments | (try fromjson catch .)) end)
                    } | with_entries(select(.value != null))
                  ]
                elif (.content? | type) == "string" then
                  [ { "type": "text", "content": .content } ]
                elif .content? == null then
                  []
                else
                  [ { "type": "text", "content": (.content | tostring) } ]
                end # SKIP_DEPENDENCY_CHECK
              )
          }
        end # SKIP_DEPENDENCY_CHECK
      )
    ' 2>/dev/null || \echo null
}

_otel_curl_genai_extract_prompt_messages() {
  local request_file="$1"
  local prompt_source
  prompt_source="$(
    \jq <"$request_file" -r '
      if .messages != null then "messages"
      elif .input != null then "input"
      elif .prompt != null then "prompt"
      else "null"
      end # SKIP_DEPENDENCY_CHECK
    ' 2>/dev/null
  )" || prompt_source=null
  case "$prompt_source" in
    messages)
      \cat "$request_file" | _otel_curl_genai_normalize_messages
      ;;
    input)
      if \jq <"$request_file" -e '.input | type == "array" and ([ .[] | (type == "object" and .role != null) ] | all)' >/dev/null 2>&1; then
        \jq <"$request_file" -c '{ "messages": .input }' 2>/dev/null | _otel_curl_genai_normalize_messages
      elif \jq <"$request_file" -e '.input | type == "string"' >/dev/null 2>&1; then
        \jq <"$request_file" -c '[ { "role": "user", "parts": [ { "type": "text", "content": .input } ] } ]' 2>/dev/null || \echo null
      else
        \jq <"$request_file" -c '[ { "role": "user", "parts": [ { "type": "text", "content": (.input | tojson) } ] } ]' 2>/dev/null || \echo null
      fi
      ;;
    prompt)
      \jq <"$request_file" -c '[ { "role": "user", "parts": [ { "type": "text", "content": (.prompt | tostring) } ] } ]' 2>/dev/null || \echo null
      ;;
    *)
      \echo null
      ;;
  esac
}

_otel_curl_genai_extract_output_messages() {
  local response="$(\cat)"
  case "$(\printf '%s' "$response" | \jq -r '.object // ""' 2>/dev/null)" in
    chat.completion)
      local finish_reasons="$(\printf '%s' "$response" | \jq -c '[ .choices[] | .finish_reason ]' 2>/dev/null)"
      \printf '%s' "$response" | \jq -c '{ "messages": [ .choices[] | .message ] }' 2>/dev/null | _otel_curl_genai_normalize_messages | \jq -c --argjson finish_reasons "${finish_reasons:-[]}" '
        if type == "array" then to_entries | map(.value + (if $finish_reasons[.key] != null then { "finish_reason": $finish_reasons[.key] } else {} end)) else null end # SKIP_DEPENDENCY_CHECK
      ' 2>/dev/null || \echo null
      ;;
    response)
      \printf '%s' "$response" | \jq -c '
        [ { "role": "assistant",
            "parts": [ .output[]? |
              if .type == "message" then
                (.content[]? |
                  if .type == "output_text" then { "type": "text", "content": .text }
                  elif .type == "refusal" then { "type": "text", "content": .refusal }
                  else empty end # SKIP_DEPENDENCY_CHECK
                )
              elif .type == "function_call" then
                { "type": "tool_call", "id": .call_id, "name": .name, "arguments": (.arguments | (try fromjson catch .)) } | with_entries(select(.value != null))
              else empty end # SKIP_DEPENDENCY_CHECK
            ]
          } + (( .incomplete_details.reason // (if .status == "completed" then "stop" else .status end) ) as $finish_reason | if $finish_reason != null then { "finish_reason": $finish_reason } else {} end) ]
      ' 2>/dev/null || \echo null
      ;;
    *)
      \echo null
      ;;
  esac
}

_otel_curl_record_api_response_llm_openai() {
  local request_file="$1"
  local span_handle_file="$2"
  local time_start="$(\date +%s.%N)"
  local gen_ai_client_operation_duration_handle="$(otel_counter_create histogram gen_ai.client.operation.duration s '0.01,0.02,0.04,0.08,0.16,0.32,0.64,1.28,2.56,5.12,10.24,20.48,40.96,81.92' 'GenAI operation duration')"
  local gen_ai_client_token_usage_handle="$(otel_counter_create counter gen_ai.client.token.usage '{token}' 'Number of input and output tokens used')"
  local prompt_messages=null
  if _otel_curl_genai_capture_prompt_on_spans; then
    prompt_messages="$(_otel_curl_genai_extract_prompt_messages "$request_file")"
  fi
  local stdout="$(\mktemp -u -p "$_otel_shell_pipe_dir" opentelemetry_shell_$$.api.request.curl.pipe.XXXXXXXXXX)"
  \mkfifo "$stdout"
  local process_stdout=0
  while true; do
    local span_handle
    IFS= \read -r span_handle <"$span_handle_file"
    if \[ "$span_handle" = "TERMINATE" ]; then
      if \[ "$process_stdout" = 0 ]; then \cat; fi
      break
    fi
    otel_span_attribute_typed "$span_handle" string gen_ai.provider.name=openai
    \jq <"$request_file" '[ .model // "null", .service_tier // "null", .seed // "null", .n // "null", .max_completion_tokens // .max_tokens // "null", .temperature // "null", .top_k // "null", .top_p // "null", .frequency_penalty // "null", .presence_penalty // "null", ( . | tostring ) ] | @tsv' -c -r --unbuffered | while IFS="$(\printf '\t')" read -r model service_tier seed n max_tokens temperature top_k top_p frequency_penalty presence_penalty _; do
      \[ "$model" = null ] || otel_span_name "$span_handle" "generate_content $model"
      \[ "$model" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.request.model="$model"
      \[ "$service_tier" = null ] || otel_span_attribute_typed "$span_handle" string openai.request.service_tier="$service_tier"
      \[ "$seed" = null ] || otel_span_attribute_typed "$span_handle" int gen_ai.request.seed="$seed"
      \[ "$n" = null ] || otel_span_attribute_typed "$span_handle" int gen_ai.request.choice.count="$n"
      \[ "$max_tokens" = null ] || otel_span_attribute_typed "$span_handle" int gen_ai.request.max_tokens="$max_tokens"
      \[ "$temperature" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.temperature="$temperature"
      \[ "$top_k" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.top_k="$top_k"
      \[ "$top_p" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.top_p="$top_p"
      \[ "$frequency_penalty" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.frequency_penalty="$frequency_penalty"
      \[ "$presence_penalty" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.presence_penalty="$presence_penalty"
      \[ "$prompt_messages" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.input.messages="$prompt_messages"
    done
    local status_code
    IFS= \read -r status_code <"$span_handle_file"
    if \[ "$status_code" = "TERMINATE" ]; then
      if \[ "$process_stdout" = 0 ]; then \cat; fi
      break
    fi
    if \[ "${status_code%"${status_code#?}"}" = "2" ]; then
      process_stdout=1
      \cat "$stdout" &
      \tee "$stdout" | { \jq '[ .object // "null", .id // "null", .model // "null", .system_fingerprint // "null", .service_tier // "null", .temperature // "null", .top_k // "null", .top_p // "null", .frequency_penalty // "null", .presence_penalty // "null", .usage.prompt_tokens // .usage.input_tokens // "null", .usage.completion_tokens // .usage.output_tokens // "null", ( if .object == "response" then ( .incomplete_details.reason // (if .status == "completed" then "stop" else .status end) // "null" ) else ( [ .choices[]? | select(.finish_reason != null) | .finish_reason ] | if length > 0 then join(",") else "null" end ) end ), ( . | tojson | @base64 ) ] | @tsv' -c -r --unbuffered || \cat >/dev/null; } | while IFS="$(\printf '\t')" read -r object id model system_fingerprint service_tier temperature top_k top_p frequency_penalty presence_penalty prompt_tokens completion_tokens finish_reasons response_base64; do
        case "$object" in
          'response' | 'response.chunk')
            local operation_name=chat
            local output_type=text
            ;;
          'chat.completion' | 'chat.completion.chunk')
            local operation_name=chat
            local output_type=text
            ;;
          *)
            local operation_name=null
            local output_type=null
            ;;
        esac
        \[ "$operation_name" = null ] || otel_span_name "$span_handle" "$operation_name $(\jq <"$request_file" .model -r)"
        \[ "$operation_name" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.operation.name="$operation_name"
        \[ "$id" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.response.id="$id"
        \[ "$model" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.response.model="$model"
        \[ "$system_fingerprint" = null ] || otel_span_attribute_typed "$span_handle" string openai.response.system_fingerprint="$system_fingerprint"
        \[ "$service_tier" = null ] || otel_span_attribute_typed "$span_handle" string openai.response.service_tier="$service_tier"
        \[ "$temperature" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.temperature="$temperature"
        \[ "$top_k" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.top_k="$top_k"
        \[ "$top_p" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.top_p="$top_p"
        \[ "$frequency_penalty" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.frequency_penalty="$frequency_penalty"
        \[ "$presence_penalty" = null ] || otel_span_attribute_typed "$span_handle" float gen_ai.request.presence_penalty="$presence_penalty"
        \[ "$output_type" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.output.type="$output_type"
        if \[ "$operation_name" != null ] && \[ "$finish_reasons" != null ]; then
          \printf '%s\n' "$finish_reasons" | \tr ',' '\n' | while \read -r finish_reason; do otel_span_attribute_typed "$span_handle" +string[1] gen_ai.response.finish_reasons="$finish_reason"; done
        fi
        if \[ "$operation_name" != null ] && _otel_curl_genai_capture_prompt_on_spans; then
          local output_messages="$(\printf '%s' "$response_base64" | \jq -R -r '@base64d' 2>/dev/null | _otel_curl_genai_extract_output_messages)"
          \[ -z "$output_messages" ] || \[ "$output_messages" = null ] || otel_span_attribute_typed "$span_handle" string gen_ai.output.messages="$output_messages"
        fi
        if \[ "$prompt_tokens" != null ]; then
          otel_span_attribute_typed "$span_handle" int gen_ai.usage.input_tokens="$prompt_tokens"
          local observation_handle="$(otel_observation_create "$prompt_tokens")"
          otel_observation_attribute_typed "$observation_handle" string gen_ai.provider.name=openai
          \[ "$operation_name" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.operation.name="$operation_name"
          \[ "$system_fingerprint" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.system_fingerprint="$system_fingerprint"
          \[ "$service_tier" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.service_tier="$service_tier"
          otel_observation_attribute_typed "$observation_handle" string gen_ai.token.type=input
          \[ "$model" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.response.model="$model"
          otel_counter_observe "$gen_ai_client_token_usage_handle" "$observation_handle"
        fi
        if \[ "$completion_tokens" != null ]; then
          otel_span_attribute_typed "$span_handle" int gen_ai.usage.output_tokens="$completion_tokens"
          local observation_handle="$(otel_observation_create "$completion_tokens")"
          otel_observation_attribute_typed "$observation_handle" string gen_ai.provider.name=openai
          \[ "$operation_name" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.operation.name="$operation_name"
          \[ "$system_fingerprint" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.system_fingerprint="$system_fingerprint"
          \[ "$service_tier" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.service_tier="$service_tier"
          otel_observation_attribute_typed "$observation_handle" string gen_ai.token.type=output
          \[ "$model" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.response.model="$model"
          otel_counter_observe "$gen_ai_client_token_usage_handle" "$observation_handle"
        fi
        if \[ "$prompt_tokens" != null ] || \[ "$completion_tokens" != null ]; then
          local time_end="$(\date +%s.%N)"
          local observation_handle="$(otel_observation_create "$(\python3 -c "print(str($time_end - $time_start))")")"
          otel_observation_attribute_typed "$observation_handle" string gen_ai.provider.name=openai
          \[ "$operation_name" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.operation.name="$operation_name"
          \[ "$system_fingerprint" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.system_fingerprint="$system_fingerprint"
          \[ "$service_tier" = null ] || otel_observation_attribute_typed "$observation_handle" string openai.response.service_tier="$service_tier"
          \[ "$model" = null ] || otel_observation_attribute_typed "$observation_handle" string gen_ai.response.model="$model"
          otel_counter_observe "$gen_ai_client_operation_duration_handle" "$observation_handle"
        fi
      done
    fi
    local drain_pid=
    if \[ "$process_stdout" = 0 ]; then
      { \cat <&3 & } 3<&0
      drain_pid=$!
    fi
    until IFS= \read -r _ <"$span_handle_file"; do \true; done
    \[ -z "$drain_pid" ] || wait "$drain_pid"
    break
  done
  \rm -rf "$stdout"
}

_otel_alias_prepend curl _otel_propagate_curl
