#!/bin/false
# shellcheck shell=bash

_otel_gh_workflow_file() {
  local ref="${3:-$(\gh api repos/"$1" --jq .default_branch 2>/dev/null)}"         # SKIP_DEPENDENCY_CHECK
  local path="$(\gh api repos/"$1"/actions/workflows/"$2" --jq .path 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
  \[ -n "$ref" ] && \[ -n "$path" ] || return 1
  \gh api -H 'Accept: application/vnd.github.raw' "repos/$1/contents/$path?ref=$ref" 2>/dev/null # SKIP_DEPENDENCY_CHECK
}

_otel_workflow_has_input() {
  if \type yq 1>/dev/null 2>/dev/null; then
    \yq -e "(.on // .true).workflow_dispatch.inputs | has(\"$2\")" "$1" 1>/dev/null 2>/dev/null # SKIP_DEPENDENCY_CHECK
    return "$?"
  fi
  \awk -v name="$2" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    /^[ \t]*(#|$)/ { next }
    { i = indent($0); line = $0; sub(/^ */, "", line); sub(/[ \t]+#.*$/, "", line) }
    state == 2 && i <= in_i { state = 1 } # SKIP_DEPENDENCY_CHECK
    state == 1 && i <= wd { state = 0 } # SKIP_DEPENDENCY_CHECK
    state == 0 && line ~ /^["\047]?workflow_dispatch["\047]?:/ { wd = i; state = 1; next } # SKIP_DEPENDENCY_CHECK
    state == 1 && line ~ /^inputs:/ { in_i = i; child = -1; state = 2; next } # SKIP_DEPENDENCY_CHECK
    state == 2 { if (child < 0) child = i; if (i == child) { key = line; sub(/:.*$/, "", key); gsub(/["\047]/, "", key); if (key == name) found = 1 } } # SKIP_DEPENDENCY_CHECK
    END { exit !found } # SKIP_DEPENDENCY_CHECK
  ' "$1"
}

_otel_gh_context_comment() {
  local context=""
  if \[ -n "${TRACEPARENT:-}" ] && _otel_propagator_enabled tracecontext; then
    local context="traceparent=$TRACEPARENT"
    local tracestate="$(\printf '%s' "${TRACESTATE:-}" | \tr -d '[:space:]')"
    if \[ -n "$tracestate" ] && ! _otel_string_contains "$tracestate" -- && ! _otel_string_contains "$tracestate" '>'; then local context="$context tracestate=$tracestate"; fi
  fi
  if \[ -n "${B3:-}" ] && _otel_propagator_enabled b3; then local context="${context:+$context }b3=$B3"; fi
  if \[ -n "${BAGGAGE:-}" ] && _otel_propagator_enabled baggage; then
    local baggage="$(\printf '%s' "$BAGGAGE" | \tr -d '[:space:]')"
    if ! _otel_string_contains "$baggage" -- && ! _otel_string_contains "$baggage" '>'; then local context="${context:+$context }baggage=$baggage"; fi
  fi
  \[ -n "$context" ] || return 1
  \printf '<!-- %s -->' "$context"
}

_otel_gh_body_with_context() {
  local body="$(\cat)"
  if \[ -n "$body" ]; then \printf '%s\n\n%s\n' "$body" "$1"; else \printf '%s\n' "$1"; fi
}

_otel_gh_field_with_context() {
  case "$2 $1" in
    '-F @-' | '--field @-') \cat | _otel_gh_body_with_context "$3" ;;
    '-F @'* | '--field @'*) _otel_gh_body_with_context "$3" <"${1#@}" ;;
    *) \printf '%s' "$1" | _otel_gh_body_with_context "$3" ;;
  esac
}

_otel_gh_url_matches() {
  # shellcheck disable=SC2254 # the pattern is deliberately a glob
  case "$1" in
    $2) \return 0 ;;
    *) \return 1 ;;
  esac
}

# label and assignee changes carry no payload for a trace context either, so it is saved in the actions cache under an id of the event (see _otel_github_propagation_register).
# the id is the number of the issue or pull request, the action as the event has it, and the hash of the lower case label name or user login, which must be the one the job-level github instrumentation derives from the event.
# only what can be derived without asking: the labels and assignees named in the command, events of other repositories do not find the cache of this one, and @me is not resolved.
# an entry is never replaced, so only the first of identical events on the same item is registered.
_otel_gh_percent_decode() {
  \printf '%b' "$(\printf '%s' "$1" | \sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

_otel_gh_register_item_event() {
  _otel_github_propagation_register "item-$1-$2-$(\printf '%s' "$3" | \tr '[:upper:]' '[:lower:]' | \sha256sum | \cut -d ' ' -f 1)"
}

_otel_gh_register_item_events() {
  _otel_github_propagation_available || \return 0
  local repository="${GH_REPO:-}"
  local number=""
  local kind=""
  local method=""
  local path=""
  local items=""
  local previous=""
  local field=""
  local arg
  case "${2:-} ${3:-}" in
    'issue edit' | 'pr edit') local kind=edit ;;
    'api '*) local kind=api ;;
    *) \return 0 ;;
  esac
  shift
  for arg in "$@"; do
    local field=""
    case "$previous" in
      --add-label | --remove-label | --add-assignee | --remove-assignee)
        if \[ "$kind" = edit ]; then local items="$items
$previous $arg"; fi
        local previous=""
        continue
        ;;
      -R | --repo)
        local repository="$arg"
        local previous=""
        continue
        ;;
      -X | --method)
        local method="$arg"
        local previous=""
        continue
        ;;
      -f | -F | --field | --raw-field) local field="$arg" ;;
    esac
    case "$arg" in
      --add-label=* | --remove-label=* | --add-assignee=* | --remove-assignee=*) if \[ "$kind" = edit ]; then local items="$items
${arg%%=*} ${arg#*=}"; fi ;;
      --repo=*) local repository="${arg#--repo=}" ;;
      --method=*) local method="${arg#--method=}" ;;
      -X?*) local method="${arg#-X}" ;;
      -f?* | -F?*) if \[ -z "$field" ]; then local field="${arg#-?}"; fi ;;
      --field=* | --raw-field=*) local field="${arg#*=}" ;;
    esac
    case "$field" in
      labels=* | 'labels[]='*) local items="$items
--add-label ${field#*=}" ;;
      assignees=* | 'assignees[]='*) local items="$items
--add-assignee ${field#*=}" ;;
    esac
    case "$arg" in
      -*) ;;
      *)
        if \[ -z "$field" ]; then
          # the first number of an edit and the first repos path of an api call, not the values of other options
          case "$kind $arg" in
            'edit #'[0-9]* | 'edit '[0-9]*) if \[ -z "$number" ]; then local number="${arg#\#}"; fi ;;
            'api repos/'* | 'api /repos/'*) if \[ -z "$path" ]; then local path="${arg#/}"; fi ;;
          esac
        fi
        ;;
    esac
    local previous="$arg"
    case "$arg" in
      --add-label | --remove-label | --add-assignee | --remove-assignee | -R | --repo | -X | --method | -f | -F | --field | --raw-field) ;;
      *) local previous="" ;;
    esac
  done
  if \[ "$kind" = api ]; then
    # repos/<owner>/<repo>/issues/<number>/labels or assignees, a label to remove is part of the path
    case "$path" in
      repos/*/*/issues/*/labels | repos/*/*/issues/*/assignees | repos/*/*/issues/*/labels/*) ;;
      *) \return 0 ;;
    esac
    local rest="${path#repos/}"
    local repository="${rest%%/issues/*}"
    local rest="${rest#*/issues/}"
    local number="${rest%%/*}"
    local rest="${rest#*/}"
    local method="$(\printf '%s' "${method:-POST}" | \tr '[:lower:]' '[:upper:]')"
    case "$rest $method" in
      'labels POST') ;;
      'labels/'* | 'assignees DELETE') ;;
      'assignees POST') ;;
      *) \return 0 ;;
    esac
    case "$rest $method" in
      'labels/'*DELETE) local items="--remove-label $(_otel_gh_percent_decode "${rest#labels/}")" ;;
      'labels/'*) \return 0 ;;
      'assignees DELETE') local items="$(\printf '%s' "$items" | \sed 's/^--add-assignee /--remove-assignee /')" ;;
    esac
  fi
  case "$number" in
    '' | *[!0-9]*) \return 0 ;;
  esac
  # the cache is the one of this repository, so only events of this repository can find what is saved
  \[ -z "$repository" ] || \[ "$(\printf '%s' "$repository" | \tr '[:upper:]' '[:lower:]')" = "$(\printf '%s' "${GITHUB_REPOSITORY:-}" | \tr '[:upper:]' '[:lower:]')" ] || \return 0
  local item flag value
  while IFS= \read -r item; do
    \[ -n "$item" ] || continue
    local flag="${item%% *}"
    local list="${item#* }"
    while \[ -n "$list" ]; do
      local value="${list%%,*}"
      case "$list" in
        *,*) local list="${list#*,}" ;;
        *) local list="" ;;
      esac
      case "$value" in
        '' | @*) continue ;;
      esac
      case "$flag" in
        --add-label) _otel_gh_register_item_event "$number" labeled "$value" ;;
        --remove-label) _otel_gh_register_item_event "$number" unlabeled "$value" ;;
        --add-assignee) _otel_gh_register_item_event "$number" assigned "$value" ;;
        --remove-assignee) _otel_gh_register_item_event "$number" unassigned "$value" ;;
      esac
    done
  done <<_otel_gh_end_of_input
$items
_otel_gh_end_of_input
}

_otel_propagate_gh() {
  case "$-" in
    *m*)
      local job_control=1
      \set +m
      ;;
    *) local job_control=0 ;;
  esac
  local is_dispatch=0
  local request_url_pattern=""
  local request_methods=POST
  local is_body_api=0
  local input=""
  local input_file=""
  local previous=""
  local keys=""
  local key
  local workflow_path=""
  local workflow_repo="${GH_REPO:-}"
  local workflow_ref=""
  local api_ref=""
  local run_keys=""
  local api_keys=""
  local is_json=0
  local stdin_file=""
  local arg
  for arg in "$@"; do
    case "$arg" in
      repos/*/actions/workflows/*/dispatches | /repos/*/actions/workflows/*/dispatches)
        local workflow_path="${arg#/}"
        local request_url_pattern="*/repos/*/actions/workflows/*/dispatches" # gh expands placeholders like {owner} and encodes names, and GitHub Enterprise Server prefixes /api/v3, so match generically
        ;;
      repos/*/dispatches | /repos/*/dispatches)
        local is_dispatch=1
        local request_url_pattern="*/repos/*/dispatches" # gh expands placeholders like {owner} and {repo}, and GitHub Enterprise Server prefixes /api/v3, so match generically
        ;;
      repos/*/issues | repos/*/issues/* | repos/*/pulls | repos/*/pulls/* | repos/*/releases | repos/*/releases/* | repos/*/commits/*/comments | repos/*/comments/* | /repos/*/issues | /repos/*/issues/* | /repos/*/pulls | /repos/*/pulls/* | /repos/*/releases | /repos/*/releases/* | /repos/*/commits/*/comments | /repos/*/comments/*)
        local is_body_api=1
        local request_url_pattern="*/repos/*" # gh api sends a single request, the one that writes the body
        local request_methods="POST PATCH PUT"
        ;;
      --input=*) local input="${arg#--input=}" ;;
      --repo=*) local workflow_repo="${arg#--repo=}" ;;
      --ref=*) local workflow_ref="${arg#--ref=}" ;;
      --json) local is_json=1 ;;
      ref=*) local api_ref="${arg#ref=}" ;;
      *inputs\[*)
        local key="${arg#*inputs\[}"
        local api_keys="$api_keys/${key%%]*}"
        ;;
      *client_payload\[*)
        local key="${arg#*client_payload\[}"
        local keys="$keys/${key%%]*}"
        ;;
      --field=* | --raw-field=*)
        local key="${arg#*=}"
        local run_keys="$run_keys/${key%%=*}"
        ;;
      -f?* | -F?*)
        local key="${arg#-?}"
        local run_keys="$run_keys/${key%%=*}"
        ;;
    esac
    if \[ "$previous" = --input ]; then local input="$arg"; fi
    case "$previous" in
      -R | --repo) local workflow_repo="$arg" ;;
      -r | --ref) local workflow_ref="$arg" ;;
      -f | -F | --field | --raw-field) local run_keys="$run_keys/${arg%%=*}" ;;
    esac
    local previous="$arg"
  done
  # The context that is injected into a dispatch must be the one of the HTTP request that performs the dispatch.
  # That request is only known once gh logged it (after it was sent), so a span is created up front, injected, and then claimed by the first request that looks like the dispatch.
  # The same goes for the context comment in a body that is written via the REST API (gh api, gh release). The other commands that write bodies use GraphQL,
  # where the request that writes the body cannot be told apart from other queries by its URL, so they inject the context of the gh command instead.
  case "${2:-} ${3:-}" in
    'workflow run') local request_url_pattern="*/repos/*/actions/workflows/*/dispatches" ;;
    'release create') local request_url_pattern="*/repos/*/releases" ;; # not .../releases/generate-notes, which gh may call first
    'release edit')
      local request_url_pattern="*/repos/*/releases/*" # after a GET of the release by its tag
      local request_methods=PATCH
      ;;
    'api '* | 'workflow '*) ;;
    *) local request_url_pattern="" ;;
  esac
  local request_span_handle=""
  if \[ -n "$request_url_pattern" ] && \[ -n "${TRACEPARENT:-}${B3:-}" ]; then
    local request_span_handle="$(otel_span_start CLIENT POST)"
    if \[ -z "$request_span_handle" ]; then local request_url_pattern=""; fi
  fi
  local stderr_pipe="$(\mktemp -u)_opentelemetry_shell_$$.stderr.gh.pipe"
  \mkfifo "$stderr_pipe"
  _otel_pipe_gh_stderr "$request_span_handle" "$request_url_pattern" "$request_methods" <"$stderr_pipe" >&2 &
  local stderr_pid="$!"
  if \[ -n "$request_span_handle" ]; then otel_span_activate "$request_span_handle"; fi
  if \[ "${2:-}" = api ] && \[ "$is_dispatch" = 1 ] && \[ -n "${TRACEPARENT:-}${B3:-}${BAGGAGE:-}" ]; then
    if \[ -n "$input" ]; then
      local input_file="$(\mktemp)"
      if \[ "$input" = - ]; then
        \jq --arg traceparent "${TRACEPARENT:-}" --arg tracestate "${TRACESTATE:-}" --arg b3 "${B3:-}" --arg baggage "${BAGGAGE:-}" '(.client_payload // {} | has("traceparent") or has("tracestate")) as $has_tracecontext | [if $traceparent != "" and ($has_tracecontext | not) then ["traceparent", $traceparent] else empty end, if $b3 != "" then ["b3", $b3] else empty end, if $traceparent != "" and ($has_tracecontext | not) then ["tracestate", $tracestate] else empty end, if $baggage != "" then ["baggage", $baggage] else empty end] as $context | reduce $context[] as $entry (.; if (.client_payload // {} | has($entry[0])) or (.client_payload // {} | length) >= 10 then . else .client_payload[$entry[0]] = $entry[1] end)' >"$input_file"
      else
        \jq --arg traceparent "${TRACEPARENT:-}" --arg tracestate "${TRACESTATE:-}" --arg b3 "${B3:-}" --arg baggage "${BAGGAGE:-}" '(.client_payload // {} | has("traceparent") or has("tracestate")) as $has_tracecontext | [if $traceparent != "" and ($has_tracecontext | not) then ["traceparent", $traceparent] else empty end, if $b3 != "" then ["b3", $b3] else empty end, if $traceparent != "" and ($has_tracecontext | not) then ["tracestate", $tracestate] else empty end, if $baggage != "" then ["baggage", $baggage] else empty end] as $context | reduce $context[] as $entry (.; if (.client_payload // {} | has($entry[0])) or (.client_payload // {} | length) >= 10 then . else .client_payload[$entry[0]] = $entry[1] end)' <"$input" >"$input_file"
      fi && \set -- "$@" --input "$input_file"
    else
      local count="$(\printf '%s' "$keys" | \tr '/' '\n' | \sort -u | \grep -c . || \true)"
      if \[ -n "${TRACEPARENT:-}" ] && ! _otel_string_contains "$keys/" /traceparent/ && \[ "$count" -lt 10 ]; then
        \set -- "$@" -f "client_payload[traceparent]=$TRACEPARENT"
        local count="$((count + 1))"
      fi
      if \[ -n "${B3:-}" ] && ! _otel_string_contains "$keys/" /b3/ && \[ "$count" -lt 10 ]; then
        \set -- "$@" -f "client_payload[b3]=$B3"
        local count="$((count + 1))"
      fi
      if \[ -n "${TRACEPARENT:-}" ] && ! _otel_string_contains "$keys/" /traceparent/ && ! _otel_string_contains "$keys/" /tracestate/ && \[ "$count" -lt 10 ]; then
        \set -- "$@" -f "client_payload[tracestate]=${TRACESTATE:-}"
        local count="$((count + 1))"
      fi
      if \[ -n "${BAGGAGE:-}" ] && ! _otel_string_contains "$keys/" /baggage/ && \[ "$count" -lt 10 ]; then \set -- "$@" -f "client_payload[baggage]=$BAGGAGE"; fi
    fi
  fi
  if \[ -n "${TRACEPARENT:-}${B3:-}${BAGGAGE:-}" ] && { { \[ "${2:-}" = workflow ] && \[ "${3:-}" = run ] && ! _otel_string_starts_with "${4:--}" - && ! { \[ -t 0 ] && \[ -z "$run_keys" ] && \[ "$is_json" = 0 ]; }; } || { \[ "${2:-}" = api ] && \[ -n "$workflow_path" ]; }; }; then
    if \[ "$2" = api ]; then
      local workflow_repo="$(\printf '%s' "$workflow_path" | \cut -d / -f 2-3)"
      local workflow="$(\printf '%s' "$workflow_path" | \cut -d / -f 6)"
      local workflow_ref="$api_ref"
      local keys="$api_keys"
    else
      local workflow="$4"
      local keys="$run_keys"
    fi
    case "$workflow_repo" in
      '' | *\{*) local workflow_repo="$(\gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null)" ;; # SKIP_DEPENDENCY_CHECK
      */*/*) local workflow_repo="${workflow_repo#*/}" ;;
    esac
    if \[ "$is_json" = 1 ] || \[ -n "$input" ]; then
      local input_file="$(\mktemp)"
      if \[ "$is_json" = 1 ] || \[ "$input" = - ]; then \cat >"$input_file"; else \cat "$input" >"$input_file"; fi
      if \[ "$is_json" = 1 ]; then
        local count="$(\jq 'length' "$input_file" 2>/dev/null || \echo 25)"
      else
        local count="$(\jq '.inputs // {} | length' "$input_file" 2>/dev/null || \echo 25)"
        local workflow_ref="$(\jq -r '.ref // empty' "$input_file" 2>/dev/null)"
      fi
    else
      local count="$(\printf '%s' "$keys" | \tr '/' '\n' | \sort -u | \grep -c . || \true)"
    fi
    local add_traceparent=false
    local add_b3=false
    local add_tracestate=false
    local add_baggage=false
    local workflow_file="$(\mktemp)"
    if _otel_gh_workflow_file "$workflow_repo" "$workflow" "$workflow_ref" >"$workflow_file"; then
      if \[ -n "${TRACEPARENT:-}" ] && ! { \[ "$2" = api ] && _otel_string_contains "$keys/" /traceparent/; } && _otel_workflow_has_input "$workflow_file" traceparent && \[ "$count" -lt 25 ]; then
        local add_traceparent=true
        local count="$((count + 1))"
      fi
      if \[ -n "${B3:-}" ] && ! _otel_string_contains "$keys/" /b3/ && _otel_workflow_has_input "$workflow_file" b3 && \[ "$count" -lt 25 ]; then
        local add_b3=true
        local count="$((count + 1))"
      fi
      if \[ "$add_traceparent" = true ] && ! { \[ "$2" = api ] && _otel_string_contains "$keys/" /tracestate/; } && _otel_workflow_has_input "$workflow_file" tracestate && \[ "$count" -lt 25 ]; then
        local add_tracestate=true
        local count="$((count + 1))"
      fi
      if \[ -n "${BAGGAGE:-}" ] && ! _otel_string_contains "$keys/" /baggage/ && _otel_workflow_has_input "$workflow_file" baggage && \[ "$count" -lt 25 ]; then local add_baggage=true; fi
    fi
    \rm -f "$workflow_file"
    if \[ -n "$input_file" ]; then
      if \[ "$is_json" = 1 ]; then local inputs_path=''; else local inputs_path='.inputs'; fi
      \jq --argjson add_traceparent "$add_traceparent" --argjson add_b3 "$add_b3" --argjson add_tracestate "$add_tracestate" --argjson add_baggage "$add_baggage" --arg baggage "${BAGGAGE:-}" --arg traceparent "${TRACEPARENT:-}" --arg b3 "${B3:-}" --arg tracestate "${TRACESTATE:-}" "(${inputs_path:-.} // {} | has(\"traceparent\") or has(\"tracestate\")) as \$has_tracecontext | if \$add_traceparent and (\$has_tracecontext | not) then $inputs_path.traceparent = \$traceparent else . end | if \$add_b3 then $inputs_path.b3 //= \$b3 else . end | if \$add_tracestate and (\$has_tracecontext | not) then $inputs_path.tracestate = \$tracestate else . end | if \$add_baggage then $inputs_path.baggage //= \$baggage else . end" "$input_file" >"$input_file".tmp && \mv "$input_file".tmp "$input_file"
      if \[ "$is_json" = 1 ]; then local stdin_file="$input_file"; else \set -- "$@" --input "$input_file"; fi
    else
      if \[ "$2" = api ]; then
        local prefix='inputs['
        local suffix=']'
      else
        local prefix=''
        local suffix=''
      fi
      if \[ "$add_traceparent" = true ]; then \set -- "$@" -f "${prefix}traceparent${suffix}=$TRACEPARENT"; fi
      if \[ "$add_b3" = true ]; then \set -- "$@" -f "${prefix}b3${suffix}=$B3"; fi
      if \[ "$add_tracestate" = true ]; then \set -- "$@" -f "${prefix}tracestate${suffix}=${TRACESTATE:-}"; fi
      if \[ "$add_baggage" = true ]; then \set -- "$@" -f "${prefix}baggage${suffix}=$BAGGAGE"; fi
    fi
  fi
  local body_file=""
  local context_comment=""
  local text_flag=""
  local text_short=""
  local file_flag=""
  case "${2:-} ${3:-}" in
    'issue create' | 'issue comment' | 'issue edit' | 'pr create' | 'pr comment' | 'pr edit' | 'pr review') local text_flag=--body text_short=-b file_flag=--body-file ;;
    'issue close' | 'issue reopen' | 'pr close' | 'pr reopen') local text_flag=--comment text_short=-c ;;
    'release create' | 'release edit') local text_flag=--notes text_short=-n file_flag=--notes-file ;;
  esac
  if \[ -n "$text_flag" ] && context_comment="$(_otel_gh_context_comment)"; then
    local body_mode=""
    local body_value=""
    local is_generated=0
    local previous=""
    for arg in "$@"; do
      case "$previous" in
        "$text_flag" | "$text_short")
          local body_mode=text body_value="$arg" previous=""
          continue
          ;;
        "${file_flag:-"$text_flag"}" | -F)
          if \[ -n "$file_flag" ]; then local body_mode=file body_value="$arg"; fi
          local previous=""
          continue
          ;;
      esac
      case "$arg" in
        --)
          local body_mode=""
          break
          ;;
        "$text_flag"=*) local body_mode=text body_value="${arg#*=}" ;;
        "$text_short"?*) local body_mode=text body_value="${arg#"$text_short"}" ;;
        "${file_flag:-"$text_flag"}"=*) if \[ -n "$file_flag" ]; then local body_mode=file body_value="${arg#*=}"; fi ;;
        -F?*) if \[ -n "$file_flag" ]; then local body_mode=file body_value="${arg#-F}"; fi ;;
        --generate-notes | --generate-notes=true | --notes-from-tag | --notes-from-tag=true) if \[ "$3" = create ]; then local is_generated=1; fi ;;
      esac
      local previous="$arg"
    done
    # gh and the API put given notes in front of generated ones, so the context comment ends up first rather than last in that case
    if \[ -z "$body_mode" ] && \[ "$is_generated" = 1 ]; then local body_mode=text; fi
    case "$body_mode" in
      text) \set -- "$@" "$text_flag" "$(\printf '%s' "$body_value" | _otel_gh_body_with_context "$context_comment")" ;;
      file)
        local body_file="$(\mktemp)"
        if \[ "$body_value" = - ]; then \cat; else \cat "$body_value"; fi | _otel_gh_body_with_context "$context_comment" >"$body_file" && \set -- "$@" "$file_flag" "$body_file"
        ;;
    esac
  fi
  if \[ "${2:-}" = api ]; then
    if \[ "$is_body_api" = 1 ] && context_comment="$(_otel_gh_context_comment)"; then
      local count="$#"
      local previous=""
      local input=""
      local has_body=0
      local is_generated=0
      while \[ "$count" -gt 0 ]; do
        local arg="$1"
        shift
        local count="$((count - 1))"
        case "$previous" in
          -f | -F | --field | --raw-field)
            case "$arg" in
              body=*) \set -- "$@" --raw-field "body=$(_otel_gh_field_with_context "${arg#body=}" "$previous" "$context_comment")" && local has_body=1 ;;
              generate_release_notes=true) \set -- "$@" "$previous" "$arg" && local is_generated=1 ;;
              *) \set -- "$@" "$previous" "$arg" ;;
            esac
            local previous=""
            continue
            ;;
          --input) local input="$arg" ;;
        esac
        case "$arg" in
          -f | -F | --field | --raw-field) ;;
          -fbody=* | --raw-field=body=*) \set -- "$@" --raw-field "body=$(_otel_gh_field_with_context "${arg#*body=}" -f "$context_comment")" && local has_body=1 ;;
          -Fbody=* | --field=body=*) \set -- "$@" --raw-field "body=$(_otel_gh_field_with_context "${arg#*body=}" -F "$context_comment")" && local has_body=1 ;;
          -fgenerate_release_notes=true | -Fgenerate_release_notes=true | --field=generate_release_notes=true | --raw-field=generate_release_notes=true) \set -- "$@" "$arg" && local is_generated=1 ;;
          --input=*) local input="${arg#--input=}" && \set -- "$@" "$arg" ;;
          *) \set -- "$@" "$arg" ;;
        esac
        local previous="$arg"
      done
      if \[ -n "$previous" ] && { \[ "$previous" = -f ] || \[ "$previous" = -F ] || \[ "$previous" = --field ] || \[ "$previous" = --raw-field ]; }; then \set -- "$@" "$previous"; fi
      if \[ "$is_generated" = 1 ] && \[ "$has_body" = 0 ] && \[ -z "$input" ]; then \set -- "$@" --raw-field "body=$context_comment"; fi
      if \[ -n "$input" ]; then
        local body_file="$(\mktemp)"
        if \[ "$input" = - ]; then \cat; else \cat "$input"; fi | \jq --arg context "$context_comment" 'if (type == "object") and ((.body | type) == "string") then .body |= (if . == "" then $context else . + "\n\n" + $context end) elif (type == "object") and .generate_release_notes == true and .body == null then .body = $context else . end' >"$body_file" && \set -- "$@" --input "$body_file"
      fi
    fi
  fi
  _otel_gh_register_item_events "$@" || \true
  if \[ -n "$request_span_handle" ]; then otel_span_deactivate; fi
  local exit_code=0
  if \[ -n "$stdin_file" ]; then
    GH_DEBUG=api _otel_call "$@" 2>"$stderr_pipe" <"$stdin_file" || exit_code="$?"
  else
    GH_DEBUG=api _otel_call "$@" 2>"$stderr_pipe" || exit_code="$?"
  fi
  \wait "$stderr_pid"
  \rm "$stderr_pipe"
  if \[ -n "$input_file" ]; then \rm -f "$input_file"; fi
  if \[ -n "$body_file" ]; then \rm -f "$body_file"; fi
  if \[ "$job_control" = 1 ]; then \set -m; fi
  return "$exit_code"
}

# * Request at 2025-07-06 12:14:59.947451832 +0000 UTC m=+0.127444188
# * Request to https://api.github.com/graphql
# > POST /graphql HTTP/1.1
# > Host: api.github.com
# > Accept: application/vnd.github.merge-info-preview+json, application/vnd.github.nebula-preview
# > Authorization: token ...
# > Content-Length: 527
# > Content-Type: application/json; charset=utf-8
# > Graphql-Features: merge_queue
# > Time-Zone: Etc/UTC
# > User-Agent: GitHub CLI v2.74.0-19-gea8fc856e
#
# < HTTP/2.0 200 OK
# < Access-Control-Allow-Origin: *
# < Access-Control-Expose-Headers: ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset
# < Content-Security-Policy: default-src 'none'
# < Content-Type: application/json; charset=utf-8
# < Date: Sun, 06 Jul 2025 12:15:00 GMT
# < Referrer-Policy: origin-when-cross-origin, strict-origin-when-cross-origin
# < Server: github.com
# < Strict-Transport-Security: max-age=31536000; includeSubdomains; preload
# < Vary: Accept-Encoding, Accept, X-Requested-With
# < X-Accepted-Oauth-Scopes: repo
# < X-Content-Type-Options: nosniff
# < X-Frame-Options: deny
# < X-Github-Media-Type: github.v4; param=merge-info-preview.nebula-preview; format=json
# < X-Github-Request-Id: B7FE:6162E:9A5A59A:9F4E62B:686A68C3
# < X-Oauth-Scopes: repo, workflow
# < X-Ratelimit-Limit: 5000
# < X-Ratelimit-Remaining: 4870
# < X-Ratelimit-Reset: 1751805068
# < X-Ratelimit-Resource: graphql
# < X-Ratelimit-Used: 130
# < X-Xss-Protection: 0

_otel_pipe_gh_stderr() {
  local request_span_handle="${1:-}"
  local request_url_pattern="${2:-}"
  local request_methods="${3:-POST}"
  case "${GH_DEBUG:-false}" in
    true) is_verbose=1 ;;
    yes) is_verbose=1 ;;
    on) is_verbose=1 ;;
    api) is_verbose=1 ;;
    *) is_verbose=0 ;;
  esac
  local span_handle=""
  local host="api.github.com"
  local ip=""
  local port=""
  local protocol=""
  local version=""
  local method=""
  local response_code=""
  local time_start=""
  local is_receiving=1
  local http_client_request_duration_handle="$(otel_counter_create histogram http.client.request.duration s '0.005,0.01,0.025,0.05,0.075,0.1,0.25,0.5,0.75,1,2.5,5,7.5,10' 'Duration of HTTP client requests')"
  local http_client_request_body_size_handle="$(otel_counter_create histogram http.client.request.body.size By '' 'Size of HTTP client request bodies')"
  local http_client_response_body_size_handle="$(otel_counter_create histogram http.client.response.body.size By '' 'Size of HTTP client response bodies')"
  local http_client_open_connections_handle="$(otel_counter_create up_down_counter http.client.open_connections '{connection}' 'Number of outbound HTTP connections that are currently active or idle on the client')"
  local http_client_connection_duration_handle="$(otel_counter_create histogram http.client.connection.duration s '0.01,0.02,0.05,0.1,0.2,0.5,1,2,5,10,30,60,120,300' 'The duration of the successfully established outbound HTTP connections')"
  local http_client_active_requests_handle="$(otel_counter_create up_down_counter http.client.active_requests '{request}' 'Number of active HTTP requests')"
  while \read -r line; do
    if _otel_string_starts_with "$line" "* Request to "; then
      local host="$(\printf '%s' "$line" | \cut -d ' ' -f 4 | \cut -d / -f 3)"
      local ip=""
      local port="443"
    fi
    if \[ -n "$span_handle" ] && \[ "$is_receiving" = 1 ] && _otel_string_starts_with "$line" "> "; then
      local time_end="$(\date +%s.%N)"
      otel_span_end "$span_handle"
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
      otel_counter_observe "$http_client_active_requests_handle" "$observation_handle"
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
    if \[ -z "$span_handle" ] && _otel_string_starts_with "$line" "> " && \[ "$is_receiving" = 1 ]; then
      local is_receiving=0
      local protocol="$(\printf '%s' "$line" | \cut -d ' ' -f 4 | \cut -d / -f 1 | \tr '[:upper:]' '[:lower:]')"
      if \[ "$protocol" = http ] && \[ "$port" = 443 ]; then local protocol=https; fi
      local version="$(\printf '%s' "$line" | \cut -d ' ' -f 4 | \cut -d / -f 2)"
      local method="$(\printf '%s' "$line" | \cut -d ' ' -f 2)"
      local response_code=""
      local path_and_query="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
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
      otel_counter_observe "$http_client_active_requests_handle" "$observation_handle"
      if \[ -n "$request_span_handle" ] && _otel_string_contains " $request_methods " " $method " && _otel_gh_url_matches "${path_and_query%%\?*}" "$request_url_pattern"; then
        local span_handle="$request_span_handle"
        local request_span_handle=""
        otel_span_restart "$span_handle"
        otel_span_name "$span_handle" "$method"
      else
        local span_handle="$(otel_span_start CLIENT "$method")"
      fi
      local time_start="$(\date +%s.%N)"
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
    if \[ -n "$span_handle" ]; then
      if _otel_string_starts_with "$line" "< HTTP/"; then
        local response_code="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
        otel_span_attribute_typed "$span_handle" int http.response.status_code="$response_code"
        if \[ "$response_code" -ge 400 ]; then otel_span_error "$span_handle"; fi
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
      if _otel_string_starts_with "$line" "> " && _otel_string_contains "$line" ": " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "authorization: " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "token: " && ! _otel_string_contains "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "key: "; then
        otel_span_attribute_typed "$span_handle" +string[1] http.request.header."$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d ':' | \tr '[:upper:]' '[:lower:]')"="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      elif _otel_string_starts_with "$line" "< " && _otel_string_contains "$line" ": "; then
        otel_span_attribute_typed "$span_handle" +string[1] http.response.header."$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d ':' | \tr '[:upper:]' '[:lower:]')"="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      fi
    fi
    if _otel_string_starts_with "$line" "< "; then local is_receiving=1; fi
    if \[ "$is_verbose" = 1 ]; then
      \echo "$line"
    fi
  done
  # This block repeats the metric recording of the loop above for the request that is still open when the stream ends, there is no following request line to trigger it.
  # Sharing it would need a function that takes about ten shell variables by name, which is a refactoring of the gh instrumentation, so until then the copy is accepted.
  # jscpd:ignore-start
  if \[ -n "$span_handle" ]; then
    local time_end="$(\date +%s.%N)"
    otel_span_end "$span_handle"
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
    otel_counter_observe "$http_client_active_requests_handle" "$observation_handle"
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
  # jscpd:ignore-end
  if \[ -n "$request_span_handle" ]; then otel_span_cancel "$request_span_handle"; fi
}

_otel_alias_prepend gh _otel_propagate_gh
