#!/bin/false
# shellcheck shell=bash

# Instruments the GitHub CLI by creating client spans and metrics for its HTTP requests.
# It also propagates context to the workflows a command triggers: as input of dispatched workflows, as invisible comment
# in the body of issues, pull requests, comments, and releases, and via the GitHub Actions cache for everything else.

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

_otel_gh_percent_decode() {
  \printf '%b' "$(\printf '%s' "$1" | \sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

_otel_gh_is_graphql() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      graphql | /graphql) return 0 ;; # SKIP_DEPENDENCY_CHECK
    esac
  done
  return 1
}

_otel_gh_event_save() {
  local things="$1"
  local action="$2"
  local thing
  shift 2
  for thing in $things; do _otel_github_context_save "$thing" "$action" "$@"; done
}

_otel_gh_event_save_list() {
  local things="$1"
  local action="$2"
  local number="$3"
  local id
  \printf '%s\n' "$4" | \tr ',' '\n' | while IFS= \read -r id; do
    case "$id" in
      '' | @me | */*) ;;
      *) _otel_gh_event_save "$things" "$action" "$number" "$id" ;;
    esac
  done
}

_otel_gh_event_number() {
  local number=""
  case "$1" in
    '' | *[!0-9a-zA-Z/:.#_-]*) ;;
    http*://*/issues/* | http*://*/pull/*)
      local repository="$(\printf '%s' "$1" | \cut -d / -f 4-5)"
      if \[ "$(\printf '%s' "$repository" | \tr '[:upper:]' '[:lower:]')" = "$(\printf '%s' "${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}" | \tr '[:upper:]' '[:lower:]')" ]; then local number="$(\printf '%s' "$1" | \cut -d / -f 7)"; fi
      ;;
    '#'*) local number="${1#\#}" ;;
    *) local number="$1" ;;
  esac
  case "$number" in
    '' | *[!0-9]*) ;;
    *) \printf '%s' "$number" ;;
  esac
}

# the link of statuses and check runs is what leads from them to the context of the run that reported them, see the job-level instrumentation
_otel_gh_run_url() {
  local repository="${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}"
  local run_id="${GITHUB_RUN_ID:-${OTEL_GITHUB_RUN_ID:-}}"
  local run_attempt="${GITHUB_RUN_ATTEMPT:-${OTEL_GITHUB_RUN_ATTEMPT:-1}}"
  \[ "${GITHUB_ACTIONS:-${OTEL_GITHUB_ACTIONS:-}}" = true ] && \[ -n "$repository" ] && \[ -n "$run_id" ] || return 1
  case "$1" in
    *\{*) ;;
    *) \[ "$(\printf '%s' "$1" | \tr '[:upper:]' '[:lower:]')" = "$(\printf '%s' "$repository" | \tr '[:upper:]' '[:lower:]')" ] || return 1 ;;
  esac
  \printf '%s' "${GITHUB_SERVER_URL:-${OTEL_GITHUB_SERVER_URL:-https://github.com}}/$repository/actions/runs/$run_id/attempts/$run_attempt"
}

# the request that gh api graphql sends for the given arguments, everything but the query is a variable, and values from files are unknown (an object)
_otel_gh_graphql_request() {
  local arg
  local previous=""
  local input=""
  for arg in "$@"; do
    case "$arg" in
      --input=*) local input="${arg#--input=}" ;;
    esac
    if \[ "$previous" = --input ]; then local input="$arg"; fi
    local previous="$arg"
  done
  if \[ "$input" = - ]; then return 1; fi
  if \[ -n "$input" ]; then
    \jq -c '{ query: .query, variables: (.variables // {}) }' "$input" 2>/dev/null
  else
    \printf '%s\036' "$@" | \jq -c -R -s '
      split("\u001e")[:-1]
      | reduce .[] as $arg ({ flag: "", fields: [] };
          if .flag != "" then .fields += [{ flag: .flag, text: $arg }] | .flag = ""
          elif $arg == "-f" or $arg == "--raw-field" then .flag = "f"
          elif $arg == "-F" or $arg == "--field" then .flag = "F"
          elif $arg | startswith("--raw-field=") then .fields += [{ flag: "f", text: $arg[12:] }]
          elif $arg | startswith("--field=") then .fields += [{ flag: "F", text: $arg[8:] }]
          elif $arg | test("^-[fF].") then .fields += [{ flag: $arg[1:2], text: $arg[2:] }]
          else . end)
      | reduce (.fields[] | select(.text | contains("="))) as $field ({ query: null, variables: {} };
          ($field.text | index("=")) as $index | $field.text[:$index] as $key | $field.text[$index + 1:] as $text
          | (if $field.flag == "F" and ($text | startswith("@")) then {} elif $field.flag == "F" and $text == "null" then null else $text end) as $value
          | if $key == "query" then .query = $value
            elif $key | test("^\\w+$") then .variables[$key] = $value
            elif $key | test("^\\w+\\[\\w+\\]$") then ($key | rtrimstr("]") | split("[")) as $path | .variables |= setpath($path; $value)
            else . end)' 2>/dev/null
  fi
}

# one line per mutation that can only be done via GraphQL, with the action and the id of the pull request, which is not its number
_otel_gh_graphql_events() {
  \jq -r '
    . as $request | select(.query | type == "string") | .query
    | match("\\b(enablePullRequestAutoMerge|markPullRequestReadyForReview)\\s*\\(\\s*input\\s*:\\s*(?:\\$(\\w+)|\\{([^{}]*)\\})"; "g")
    | .captures as [$field, $variable, $object]
    | (if ($variable.string // "") != "" then $request.variables[$variable.string].pullRequestId
       else ($object.string // "" | capture("\\bpullRequestId\\s*:\\s*(?:\\$(?<variable>\\w+)|\"(?<id>[^\"]+)\")")) as $id
         | if ($id.id // "") != "" then $id.id else $request.variables[$id.variable] end end) as $id
    | select($id | type == "string" and test("^[A-Za-z0-9_=-]+$"))
    | (if $field.string == "enablePullRequestAutoMerge" then "auto_merge_enabled" else "ready_for_review" end) + " " + $id' 2>/dev/null
}

# the path and the new value of what has to change in the request, so that the body of an approval ends with the context, or nothing if that is not possible
_otel_gh_graphql_approval() {
  \jq -c --arg context "$1" '
    def with_context: if . == null or . == "" then $context else . + "\n\n" + $context end; # SKIP_DEPENDENCY_CHECK
    . as $request | select(.query | type == "string")
    | first(.query | match("\\b(addPullRequestReview|submitPullRequestReview)\\s*\\(\\s*input\\s*:\\s*(?:\\$(\\w+)|\\{([^{}]*)\\})"; "g")) | .captures as [$field, $variable, $object]
    | if ($variable.string // "") != "" then
        $request.variables[$variable.string] | select(type == "object" and .event == "APPROVE" and (.body | type | IN("null", "string")))
        | { path: ["variables", $variable.string, "body"], value: (.body | with_context) }
      else
        $object.string as $text
        | select(($text | test("\\bevent\\s*:\\s*APPROVE\\b")) or any($text | match("\\bevent\\s*:\\s*\\$(\\w+)").captures[0].string; $request.variables[.] == "APPROVE"))
        | (first($text | match("\\bbody\\s*:\\s*\\$(\\w+)").captures[0].string) // null) as $body
        | if $body != null then
            $request.variables[$body] | select(type == "string" or (. == null and ($request.query | test("\\$" + $body + "\\s*:\\s*String\\s*=") | not)))
            | { path: ["variables", $body], value: with_context }
          else
            ($context | tojson[1:-1]) as $escaped
            | (if $text | test("\\bbody\\b") then
                 first($text | match("\\bbody\\s*:\\s*\"(?:[^\"\\\\]|\\\\.)*(?=\"(?!\"))")) | $text[:.offset + .length] + "\\n\\n" + $escaped + $text[.offset + .length:]
               else " body: \"" + $escaped + "\"," + $text end)
            | { path: ["query"], value: ($request.query[:$object.offset] + . + $request.query[$object.offset + $object.length:]) }
          end # SKIP_DEPENDENCY_CHECK
      end' 2>/dev/null # SKIP_DEPENDENCY_CHECK
}

_otel_gh_event_register() {
  \type _otel_github_context_registrable 1>/dev/null 2>/dev/null && _otel_github_context_registrable || return 0
  local things=""
  local close_action=""
  local is_pr_command=0
  local is_merge_command=0
  case "${2:-} ${3:-}" in
    'issue edit') local things=issue ;;
    'issue close') local things=issue close_action=closed ;;
    'issue reopen') local things=issue close_action=reopened ;;
    'pr edit') local things=pr is_pr_command=1 ;;
    'pr close') local things=pr close_action=closed ;;
    'pr reopen') local things=pr close_action=reopened ;;
    'pr merge') local things=pr close_action=closed is_merge_command=1 ;;
    'pr ready') local things=pr close_action=ready_for_review ;;
    'api '*) local things=api ;;
    *) return 0 ;;
  esac
  local repository="${GH_REPO:-}"
  local arg
  local previous=""
  local number=""
  local method=""
  local state=""
  local undo=0
  local api_path=""
  local has_input=0
  local field=""
  local reference=""
  local add_assignees=""
  local remove_assignees=""
  local add_labels=""
  local remove_labels=""
  local add_reviewers=""
  local remove_reviewers=""
  if \[ "$things" = api ] && _otel_gh_is_graphql "$@"; then
    _otel_gh_graphql_request "$@" | _otel_gh_graphql_events | while IFS=' ' \read -r graphql_action graphql_id; do _otel_gh_event_save pr "$graphql_action" "$graphql_id"; done
    return 0
  fi
  if \[ "$things" = api ]; then shift 2; else shift 3; fi 2>/dev/null || return 0
  for arg in "$@"; do
    case "$previous" in
      --add-assignee) local add_assignees="$add_assignees,$arg" previous="" && continue ;;
      --remove-assignee) local remove_assignees="$remove_assignees,$arg" previous="" && continue ;;
      --add-label) local add_labels="$add_labels,$arg" previous="" && continue ;;
      --remove-label) local remove_labels="$remove_labels,$arg" previous="" && continue ;;
      --add-reviewer) local add_reviewers="$add_reviewers,$arg" previous="" && continue ;;
      --remove-reviewer) local remove_reviewers="$remove_reviewers,$arg" previous="" && continue ;;
      -R | --repo) local repository="$arg" previous="" && continue ;;
      -X | --method) local method="$arg" previous="" && continue ;;
      -f | -F | --field | --raw-field) local field="$arg" previous="" ;;
      -t | --title | -b | --body | -B | --base | -m | --milestone | -c | --comment | -r | --reason | --body-file | -H | --header | --input | --jq | -q | -p | --project | --add-project | --remove-project | -s | --subject | -d | --delete-branch | -A | --author-email | --match-head-commit)
        if \[ "$previous" = --input ]; then local has_input=1; fi
        local previous=""
        continue
        ;;
    esac
    if \[ -z "$field" ]; then
      case "$arg" in
        -m | -r | -s) if \[ "$is_merge_command" = 0 ]; then local previous="$arg"; fi ;;
        --add-assignee | --remove-assignee | --add-label | --remove-label | --add-reviewer | --remove-reviewer | -R | --repo | -X | --method | -f | -F | --field | --raw-field | -t | --title | -b | --body | -B | --base | --milestone | -c | --comment | --reason | --body-file | -H | --header | --input | --jq | -q | -p | --project | --add-project | --remove-project | --subject | -A | --author-email | --match-head-commit) local previous="$arg" ;;
        --add-assignee=*) local add_assignees="$add_assignees,${arg#*=}" ;;
        --remove-assignee=*) local remove_assignees="$remove_assignees,${arg#*=}" ;;
        --add-label=*) local add_labels="$add_labels,${arg#*=}" ;;
        --remove-label=*) local remove_labels="$remove_labels,${arg#*=}" ;;
        --add-reviewer=*) local add_reviewers="$add_reviewers,${arg#*=}" ;;
        --remove-reviewer=*) local remove_reviewers="$remove_reviewers,${arg#*=}" ;;
        --repo=*) local repository="${arg#*=}" ;;
        -R?*) local repository="${arg#-R}" ;;
        --method=*) local method="${arg#*=}" ;;
        -X?*) local method="${arg#-X}" ;;
        -f?* | -F?*) local field="${arg#-?}" ;;
        --field=* | --raw-field=*) local field="${arg#*=}" ;;
        --input=*) local has_input=1 ;;
        --undo) local undo=1 ;;
        -*) ;;
        *)
          if \[ "$things" = api ]; then
            if \[ -z "$api_path" ]; then local api_path="${arg#/}"; fi
          elif \[ -z "$number" ]; then
            local number="$(_otel_gh_event_number "$arg")" reference="$arg"
            if \[ -z "$number" ]; then local number=-; fi
          fi
          ;;
      esac
    fi
    case "$field" in
      labels=* | 'labels[]='*) local add_labels="$add_labels,${field#*=}" ;;
      assignees=* | 'assignees[]='*) local add_assignees="$add_assignees,${field#*=}" ;;
      reviewers=* | 'reviewers[]='*) local add_reviewers="$add_reviewers,${field#*=}" ;;
      state=*) local state="${field#*=}" ;;
    esac
    local field=""
  done
  case "$(\printf '%s' "$repository" | \tr '[:upper:]' '[:lower:]')" in
    '' | "$(\printf '%s' "${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}" | \tr '[:upper:]' '[:lower:]')") ;;
    *) return 0 ;;
  esac
  if \[ "$things" = api ]; then
    case "$api_path" in
      repos/*/*/issues/* | repos/*/*/pulls/*) ;;
      *) return 0 ;;
    esac
    local api_repository="$(\printf '%s' "$api_path" | \cut -d / -f 2-3)"
    case "$api_repository" in
      *\{* | *\}*) ;;
      *) if \[ "$(\printf '%s' "$api_repository" | \tr '[:upper:]' '[:lower:]')" != "$(\printf '%s' "${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}" | \tr '[:upper:]' '[:lower:]')" ]; then return 0; fi ;;
    esac
    local number="$(_otel_gh_event_number "$(\printf '%s' "$api_path" | \cut -d / -f 5)")"
    \[ -n "$number" ] || return 0
    local things=issue\ pr
    if \[ "$(\printf '%s' "$api_path" | \cut -d / -f 4)" = pulls ]; then local things=pr; fi
    if \[ -z "$method" ]; then
      if \[ -n "$add_labels$add_assignees$add_reviewers$state" ] || \[ "$has_input" = 1 ]; then local method=POST; else local method=GET; fi
    fi
    local method="$(\printf '%s' "$method" | \tr '[:lower:]' '[:upper:]')"
    local subject="$(\printf '%s' "$api_path" | \cut -d / -f 6)"
    local name="$(\printf '%s' "$api_path" | \cut -d / -f 7-)"
    case "$method $subject" in
      'PUT merge')
        _otel_gh_event_save pr closed "$number"
        merge_number="$number"
        ;;
      'POST labels') _otel_gh_event_save_list "$things" labeled "$number" "$add_labels" ;;
      'POST assignees') _otel_gh_event_save_list "$things" assigned "$number" "$add_assignees" ;;
      'DELETE assignees') _otel_gh_event_save_list "$things" unassigned "$number" "$add_assignees" ;;
      'POST requested_reviewers') _otel_gh_event_save_list pr review_requested "$number" "$add_reviewers" ;;
      'DELETE requested_reviewers') _otel_gh_event_save_list pr review_request_removed "$number" "$add_reviewers" ;;
      'DELETE labels') if \[ -n "$name" ]; then _otel_gh_event_save "$things" unlabeled "$number" "$(_otel_gh_percent_decode "$name")"; fi ;;
      'PATCH '*)
        if \[ -z "$subject" ]; then
          case "$state" in
            closed) _otel_gh_event_save "$things" closed "$number" ;;
            open) _otel_gh_event_save "$things" reopened "$number" ;;
          esac
          _otel_gh_event_save_list "$things" assigned "$number" "$add_assignees"
          _otel_gh_event_save_list "$things" labeled "$number" "$add_labels"
        fi
        ;;
    esac
    return 0
  fi
  if \[ "$things" = pr ] && \[ -n "$close_action" ] && { \[ -z "$number" ] || \[ "$number" = - ]; } && ! _otel_string_contains "$reference" ://; then
    # without a number, it is the pull request of the given or the current branch
    if \[ -n "$reference" ]; then
      local number="$(\gh pr view "$reference" --repo "${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}" --json number --jq .number 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
    else
      local number="$(\gh pr view --json number --jq .number 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
    fi
  fi
  case "$number" in
    '' | *[!0-9]*) return 0 ;;
  esac
  if \[ -n "$close_action" ]; then
    if \[ "$close_action" = ready_for_review ] && \[ "$undo" = 1 ]; then local close_action=converted_to_draft; fi
    _otel_gh_event_save "$things" "$close_action" "$number"
    # a merge is also a push to the base branch, so the caller needs the number to look up the pushed commit afterwards
    if \[ "$is_merge_command" = 1 ]; then merge_number="$number"; fi
    return 0
  fi
  _otel_gh_event_save_list "$things" assigned "$number" "$add_assignees"
  _otel_gh_event_save_list "$things" unassigned "$number" "$remove_assignees"
  _otel_gh_event_save_list "$things" labeled "$number" "$add_labels"
  _otel_gh_event_save_list "$things" unlabeled "$number" "$remove_labels"
  if \[ "$is_pr_command" = 1 ]; then
    _otel_gh_event_save_list "$things" review_requested "$number" "$add_reviewers"
    _otel_gh_event_save_list "$things" review_request_removed "$number" "$remove_reviewers"
  fi
}

_otel_gh_is_job_repository() {
  case "$(\printf '%s' "$1" | \tr '[:upper:]' '[:lower:]')" in
    '' | *\{* | "$(\printf '%s' "${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}" | \tr '[:upper:]' '[:lower:]')") return 0 ;;
    *) return 1 ;;
  esac
}

# the commit of a merge is created by GitHub, so other than for a git push, its context can only be registered afterwards, but still long before a triggered job looks it up.
# it is the context of the request that did the merge, which is given explicitly, because its span is not active anymore.
_otel_gh_merge_register() {
  local merge_number="$1"
  local merge_file="$2"
  local TRACEPARENT="$3"
  local TRACESTATE="$4"
  local B3="$5"
  local merge=""
  local attempt
  if \[ -n "$merge_file" ]; then
    local merge="$(\cat "$merge_file")"
  elif \[ -n "$merge_number" ]; then
    for attempt in 1 2 3; do
      if \[ "$attempt" != 1 ]; then \sleep 1; fi
      local merge="$(\gh api "repos/${GITHUB_REPOSITORY:-${OTEL_GITHUB_REPOSITORY:-}}/pulls/$merge_number" --jq 'select(.merged) | .base.ref + " " + .merge_commit_sha' 2>/dev/null)" # SKIP_DEPENDENCY_CHECK
      if \[ -n "$merge" ]; then break; fi
    done
  fi
  case "${merge##* }" in
    '' | *[!0-9a-f]*) return 0 ;;
  esac
  _otel_github_context_save content push "refs/heads/${merge% *}" "${merge##* }"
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
  local link_field=""
  local link_path=""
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
  local has_comment=0
  local merge_path=""
  local merge_file=""
  local merge_number=""
  local arg
  for arg in "$@"; do
    case "$arg" in
      --comment | --comment=* | -c*) local has_comment=1 ;;
      repos/*/actions/workflows/*/dispatches | /repos/*/actions/workflows/*/dispatches)
        local workflow_path="${arg#/}"
        local request_url_pattern="*/repos/*/actions/workflows/*/dispatches"
        ;;
      repos/*/dispatches | /repos/*/dispatches)
        local is_dispatch=1
        local request_url_pattern="*/repos/*/dispatches"
        ;;
      repos/*/merges | /repos/*/merges)
        local merge_path="${arg#/}"
        local request_url_pattern="*/repos/*/merges"
        ;;
      repos/*/issues | repos/*/issues/* | repos/*/pulls | repos/*/pulls/* | repos/*/releases | repos/*/releases/* | repos/*/commits/*/comments | repos/*/comments/* | /repos/*/issues | /repos/*/issues/* | /repos/*/pulls | /repos/*/pulls/* | /repos/*/releases | /repos/*/releases/* | /repos/*/commits/*/comments | /repos/*/comments/*)
        local is_body_api=1
        local request_url_pattern="*/repos/*" # gh api sends a single request, the one that writes the body
        local request_methods="POST PATCH PUT"
        ;;
      repos/*/*/statuses/* | /repos/*/*/statuses/*) local link_field=target_url link_path="${arg#/}" ;;
      repos/*/*/check-runs | /repos/*/*/check-runs) local link_field=details_url link_path="${arg#/}" ;;
      graphql | /graphql) if \[ "${2:-}" = api ]; then local request_url_pattern="*/graphql"; fi ;; # SKIP_DEPENDENCY_CHECK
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
  # The same goes for the context comment in a body that is written via the REST API (gh api, gh release), and for contexts that are registered for events.
  # The issue and pull request commands use GraphQL, where all requests have the same URL, so the span is claimed by the first request with a mutation of one of the given fields.
  # Closing and reopening with a comment are two mutations that trigger workflows on their own, so the comment gets its own span.
  # Editing sends any number of mutations concurrently, it injects the context of the gh command instead.
  local request_fields=""
  case "${2:-} ${3:-}" in
    'workflow run') local request_url_pattern="*/repos/*/actions/workflows/*/dispatches" ;;
    'release create') local request_url_pattern="*/repos/*/releases" ;; # not .../releases/generate-notes, which gh may call first
    'release edit')
      local request_url_pattern="*/repos/*/releases/*" # after a GET of the release by its tag
      local request_methods=PATCH
      ;;
    'api '* | 'workflow '*) ;;
    'issue create') local request_fields=createIssue ;;
    'issue close') local request_fields="closeIssue closePullRequest" ;; # gh issue also takes pull requests
    'issue reopen') local request_fields="reopenIssue reopenPullRequest" ;;
    'issue comment' | 'pr comment') local request_fields="addComment updateIssueComment" ;;
    'pr create') local request_fields=createPullRequest ;;
    'pr close') local request_fields=closePullRequest ;;
    'pr reopen') local request_fields=reopenPullRequest ;;
    'pr review') local request_fields=addPullRequestReview ;;
    'pr merge') local request_fields="mergePullRequest enablePullRequestAutoMerge" ;;
    'pr ready') local request_fields="markPullRequestReadyForReview convertPullRequestToDraft" ;;
    *) local request_url_pattern="" ;;
  esac
  if \[ -n "$request_fields" ]; then local request_url_pattern="*/graphql"; fi
  local request_span_handle=""
  if \[ -n "$request_url_pattern" ] && \[ -n "${TRACEPARENT:-}${B3:-}" ]; then
    local request_span_handle="$(otel_span_start CLIENT POST)"
    if \[ -z "$request_span_handle" ]; then local request_url_pattern=""; fi
  fi
  local comment_span_handle=""
  case "${2:-} ${3:-}" in
    'issue close' | 'issue reopen' | 'pr close' | 'pr reopen') if \[ -n "$request_span_handle" ] && \[ "$has_comment" = 1 ]; then local comment_span_handle="$(otel_span_start CLIENT POST)"; fi ;;
  esac
  if \[ "${2:-}" = api ] && \[ -n "$merge_path" ] && _otel_gh_is_job_repository "$(\printf '%s' "$merge_path" | \cut -d / -f 2-3)" && \type _otel_github_context_registrable 1>/dev/null 2>/dev/null && _otel_github_context_registrable; then local merge_file="$(\mktemp)"; fi
  local stderr_pipe="$(\mktemp -u)_opentelemetry_shell_$$.stderr.gh.pipe"
  \mkfifo "$stderr_pipe"
  _otel_pipe_gh_stderr "$request_span_handle" "$request_url_pattern" "$request_methods" "$request_fields" "$comment_span_handle" "$merge_file" <"$stderr_pipe" >&2 &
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
  if \[ -n "$comment_span_handle" ]; then otel_span_activate "$comment_span_handle"; fi
  if \[ -n "$text_flag" ]; then local context_comment="$(_otel_gh_context_comment)"; fi
  if \[ -n "$comment_span_handle" ]; then otel_span_deactivate; fi
  if \[ -n "$context_comment" ]; then
    local body_mode=""
    local body_value=""
    local allow_no_body=0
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
        -a | --approve | --approve=true) if \[ "$2 $3" = 'pr review' ]; then local allow_no_body=1; fi ;;
        --generate-notes | --generate-notes=true | --notes-from-tag | --notes-from-tag=true) if \[ "$3" = create ]; then local allow_no_body=1; fi ;;
      esac
      local previous="$arg"
    done
    # gh and the API put given notes in front of generated ones, so the context comment ends up first rather than last in that case
    # the same goes for approvals, which usually have no body, but may be what triggers an auto-merge
    if \[ -z "$body_mode" ] && \[ "$allow_no_body" = 1 ]; then local body_mode=text; fi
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
      local allow_no_body=0
      while \[ "$count" -gt 0 ]; do
        local arg="$1"
        shift
        local count="$((count - 1))"
        case "$previous" in
          -f | -F | --field | --raw-field)
            case "$arg" in
              body=*) \set -- "$@" --raw-field "body=$(_otel_gh_field_with_context "${arg#body=}" "$previous" "$context_comment")" && local has_body=1 ;;
              generate_release_notes=true | event=APPROVE) \set -- "$@" "$previous" "$arg" && local allow_no_body=1 ;;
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
          -fgenerate_release_notes=true | -Fgenerate_release_notes=true | --field=generate_release_notes=true | --raw-field=generate_release_notes=true | -fevent=APPROVE | -Fevent=APPROVE | --field=event=APPROVE | --raw-field=event=APPROVE) \set -- "$@" "$arg" && local allow_no_body=1 ;;
          --input=*) local input="${arg#--input=}" && \set -- "$@" "$arg" ;;
          *) \set -- "$@" "$arg" ;;
        esac
        local previous="$arg"
      done
      if \[ -n "$previous" ] && { \[ "$previous" = -f ] || \[ "$previous" = -F ] || \[ "$previous" = --field ] || \[ "$previous" = --raw-field ]; }; then \set -- "$@" "$previous"; fi
      if \[ "$allow_no_body" = 1 ] && \[ "$has_body" = 0 ] && \[ -z "$input" ]; then \set -- "$@" --raw-field "body=$context_comment"; fi
      if \[ -n "$input" ]; then
        local body_file="$(\mktemp)"
        if \[ "$input" = - ]; then \cat; else \cat "$input"; fi | \jq --arg context "$context_comment" 'if (type == "object") and ((.body | type) == "string") then .body |= (if . == "" then $context else . + "\n\n" + $context end) elif (type == "object") and (.generate_release_notes == true or .event == "APPROVE") and .body == null then .body = $context else . end' >"$body_file" && \set -- "$@" --input "$body_file"
      fi
    fi
  fi
  if \[ "${2:-}" = api ] && \[ -n "$link_field" ]; then
    local link_url=""
    case "$(\printf '%s' "$link_path" | \cut -d / -f 4)" in
      statuses | check-runs) local link_url="$(_otel_gh_context_comment 1>/dev/null && _otel_gh_run_url "$(\printf '%s' "$link_path" | \cut -d / -f 2-3)")" ;; # SKIP_DEPENDENCY_CHECK
    esac
    local method=""
    local previous=""
    for arg in "$@"; do
      case "$arg" in
        --method=*) local method="${arg#*=}" ;;
        -X?*) local method="${arg#-X}" ;;
        "$link_field"=* | -[fF]"$link_field"=* | --field="$link_field"=* | --raw-field="$link_field"=*) local link_url="" ;;
        -f | -F | --field | --raw-field | -f?* | -F?* | --field=* | --raw-field=* | --input | --input=*) if \[ -z "$method" ]; then local method=POST; fi ;;
      esac
      case "$previous" in
        -X | --method) local method="$arg" ;;
      esac
      local previous="$arg"
    done
    if \[ -n "$link_url" ] && { \[ "$method" = POST ] || \[ "$method" = post ]; }; then
      if \[ -n "$input" ]; then
        local body_file="$(\mktemp)"
        if \[ "$input" = - ]; then \cat; else \cat "$input"; fi >"$body_file"
        \jq --arg field "$link_field" --arg url "$link_url" 'if type == "object" and (.[$field] // "") == "" then .[$field] = $url else . end' "$body_file" >"$body_file".tmp 2>/dev/null && \cat "$body_file".tmp >"$body_file"
        \rm -f "$body_file".tmp
        \set -- "$@" --input "$body_file"
      else
        \set -- "$@" --raw-field "$link_field=$link_url"
      fi
    fi
  fi
  if \[ "${2:-}" = api ] && _otel_gh_is_graphql "$@" && context_comment="$(_otel_gh_context_comment)"; then
    if \[ -n "$input" ]; then
      local body_file="$(\mktemp)"
      if \[ "$input" = - ]; then \cat; else \cat "$input"; fi >"$body_file"
      \set -- "$@" --input "$body_file"
    fi
    local approval="$(_otel_gh_graphql_request "$@" | _otel_gh_graphql_approval "$context_comment")"
    if \[ -n "$approval" ] && \[ -n "$input" ]; then
      \jq --argjson approval "$approval" 'setpath($approval.path; $approval.value)' "$body_file" >"$body_file".tmp 2>/dev/null && \cat "$body_file".tmp >"$body_file"
      \rm -f "$body_file".tmp
    elif \[ -n "$approval" ]; then
      # gh refuses fields that are given twice, so an existing one is replaced
      local field="$(\printf '%s' "$approval" | \jq -r '.path | if length == 3 then "\(.[1])[\(.[2])]" else last end')"
      local value="$(\printf '%s' "$approval" | \jq -r .value)"
      local count="$#"
      local previous=""
      while \[ "$count" -gt 0 ]; do
        local arg="$1"
        shift
        local count="$((count - 1))"
        local text=""
        case "$previous" in
          -f | -F | --field | --raw-field) local text="$arg" ;;
          *)
            case "$arg" in
              -f | -F | --field | --raw-field) ;;
              --field=* | --raw-field=*) local text="${arg#*=}" ;;
              -f?* | -F?*) local text="${arg#-?}" ;;
            esac
            ;;
        esac
        case "$previous" in
          -f | -F | --field | --raw-field) local is_field_value=1 ;;
          *) local is_field_value=0 ;;
        esac
        if \[ -n "$text" ] && \[ "${text%%=*}" = "$field" ]; then
          if \[ "$is_field_value" = 1 ]; then \set -- "$@" "$field=$value"; else \set -- "$@" --raw-field="$field=$value"; fi
          local field=""
        else
          \set -- "$@" "$arg"
        fi
        if \[ "$is_field_value" = 1 ]; then local previous=""; else local previous="$arg"; fi
      done
      if \[ -n "$field" ]; then \set -- "$@" --raw-field "$field=$value"; fi
    fi
  fi
  _otel_gh_event_register "$@" || \true
  local request_traceparent="${TRACEPARENT:-}"
  local request_tracestate="${TRACESTATE:-}"
  local request_b3="${B3:-}"
  if \[ -n "$request_span_handle" ]; then otel_span_deactivate; fi
  local exit_code=0
  if \[ -n "$stdin_file" ]; then
    GH_DEBUG=api _otel_call "$@" 2>"$stderr_pipe" <"$stdin_file" || exit_code="$?"
  else
    GH_DEBUG=api _otel_call "$@" 2>"$stderr_pipe" || exit_code="$?"
  fi
  \wait "$stderr_pid"
  \rm "$stderr_pipe"
  if \[ "$exit_code" = 0 ] && \[ -n "$merge_number$merge_file" ]; then _otel_gh_merge_register "$merge_number" "$merge_file" "$request_traceparent" "$request_tracestate" "$request_b3" || \true; fi
  if \[ -n "$merge_file" ]; then \rm -f "$merge_file"; fi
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

_otel_gh_request_attributes() {
  local span_handle="$1"
  local protocol="$2"
  local version="$3"
  local ip="$4"
  local host="$5"
  local port="$6"
  local method="$7"
  local path_and_query="$8"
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
}

_otel_gh_request_header() {
  local span_handle="$1"
  local line="$2"
  local name="$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr '[:upper:]' '[:lower:]')"
  local value="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
  otel_span_attribute_typed "$span_handle" +string[1] http.request.header."${name%:}"="$value"
  case "$name" in
    user-agent:) otel_span_attribute_typed "$span_handle" string user_agent.original="$value" ;;
    content-length:) otel_span_attribute_typed "$span_handle" int http.request.body.size="$value" ;;
  esac
}

_otel_gh_is_mutation() {
  local query="$1"
  local field
  if ! _otel_string_starts_with "$query" mutation; then return 1; fi
  for field in $2; do
    if _otel_string_contains "$query" "$field("; then return 0; fi
  done
  return 1
}

_otel_pipe_gh_stderr() {
  local request_span_handle="${1:-}"
  local request_url_pattern="${2:-}"
  local request_methods="${3:-POST}"
  local request_fields="${4:-}"
  local comment_span_handle="${5:-}"
  local merge_file="${6:-}"
  local merge_base=""
  local request_headers=""
  local query=""
  local is_query=0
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
      if \[ -n "$request_span_handle" ] && \[ -z "$request_fields" ] && _otel_string_contains " $request_methods " " $method " && _otel_gh_url_matches "${path_and_query%%\?*}" "$request_url_pattern"; then
        local span_handle="$request_span_handle"
        local request_span_handle=""
        otel_span_restart "$span_handle"
        otel_span_name "$span_handle" "$method"
      else
        local span_handle="$(otel_span_start CLIENT "$method")"
      fi
      local time_start="$(\date +%s.%N)"
      _otel_gh_request_attributes "$span_handle" "$protocol" "$version" "$ip" "$host" "$port" "$method" "$path_and_query"
      local request_headers=""
      local query=""
      local is_query=0
    fi
    # which GraphQL request it is, is only known once its query was logged, after the headers, so the span moves over to the one created up front only then
    if \[ -n "$request_fields" ] && \[ -n "$span_handle" ] && \[ "$is_receiving" = 0 ]; then
      if \[ "$line" = "GraphQL query:" ]; then
        local is_query=1
      elif \[ "$is_query" = 1 ]; then
        case "$line" in
          "GraphQL variables:"* | "< "* | "* "*)
            local is_query=0
            local claimed_span_handle=""
            if \[ -n "$comment_span_handle" ] && _otel_gh_is_mutation "$query" addComment; then
              local claimed_span_handle="$comment_span_handle"
              local comment_span_handle=""
            elif \[ -n "$request_span_handle" ] && _otel_gh_is_mutation "$query" "$request_fields"; then
              local claimed_span_handle="$request_span_handle"
              local request_span_handle=""
            fi
            if \[ -n "$claimed_span_handle" ]; then
              otel_span_cancel "$span_handle"
              local span_handle="$claimed_span_handle"
              otel_span_restart "$span_handle" @"$time_start"
              otel_span_name "$span_handle" "$method"
              _otel_gh_request_attributes "$span_handle" "$protocol" "$version" "$ip" "$host" "$port" "$method" "$path_and_query"
              while \read -r header; do
                if \[ -n "$header" ]; then _otel_gh_request_header "$span_handle" "$header"; fi
              done <<_otel_gh_end_of_input
$request_headers
_otel_gh_end_of_input
            fi
            ;;
          *) local query="$query$line" ;;
        esac
      fi
    fi
    if \[ -n "$span_handle" ]; then
      if _otel_string_starts_with "$line" "< HTTP/"; then
        local response_code="$(\printf '%s' "$line" | \cut -d ' ' -f 3)"
        otel_span_attribute_typed "$span_handle" int http.response.status_code="$response_code"
        if \[ "$response_code" -ge 400 ]; then otel_span_error "$span_handle"; fi
      elif _otel_string_starts_with "$(\printf '%s' "$line" | \tr '[:upper:]' '[:lower:]')" "> content-length: "; then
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
        _otel_gh_request_header "$span_handle" "$line"
        if \[ -n "$request_fields" ]; then
          local request_headers="$request_headers$line
"
        fi
      elif _otel_string_starts_with "$line" "< " && _otel_string_contains "$line" ": "; then
        otel_span_attribute_typed "$span_handle" +string[1] http.response.header."$(\printf '%s' "$line" | \cut -d ' ' -f 2 | \tr -d ':' | \tr '[:upper:]' '[:lower:]')"="$(\printf '%s' "$line" | \cut -d ' ' -f 3-)"
      fi
    fi
    # the bodies are logged with one field per line, the request has the base branch, and the response starts with the commit
    if \[ -n "$merge_file" ]; then
      case "$is_receiving $response_code $line" in
        '0  "base": "'*)
          local merge_base="${line#*: \"}"
          local merge_base="${merge_base%\"*}"
          ;;
        '1 201 "sha": "'*)
          local merge_sha="${line#*: \"}"
          if \[ -n "$merge_base" ]; then \printf '%s %s\n' "${merge_base#refs/heads/}" "${merge_sha%\"*}" >"$merge_file"; fi
          local merge_file=""
          ;;
      esac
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
  if \[ -n "$comment_span_handle" ]; then otel_span_cancel "$comment_span_handle"; fi
}

_otel_alias_prepend gh _otel_propagate_gh
