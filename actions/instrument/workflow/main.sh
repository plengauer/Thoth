#!/bin/bash

# The workflow-level instrumentation, exports a completed workflow run from the outside.
# It reads the run with its jobs, steps, logs, and artifacts from the GitHub API, and rebuilds it as trace, logs,
# and metrics. Jobs with job-level instrumentation report on their own and are not duplicated. They share their context
# as artifacts, so that everything ends up in one trace. Telemetry they could not export themselves is forwarded.

set -e

. ../shared/github.sh
. ../shared/id_printer.sh

echo "::group::Validate Configuration"
. ../shared/config_validation.sh
echo "::endgroup::"

echo "::group::Ensuring rate limit"
gh_ensure_min_rate_limit_remaining 0.2
echo "::endgroup::"

echo "::group::Install Dependencies"
if type dpkg; then
  bash -e -o pipefail ../shared/install.sh curl wget jq sed unzip parallel
else
  echo 'No debian, assuming dependencies are preinstalled.'
fi
echo "::endgroup::"

# selfmonitoring
if false && { [ "$INPUT_SELF_MONITORING" = true ] || { [ "$INPUT_SELF_MONITORING" = auto ] && [ "$GITHUB_API_URL" = 'https://api.github.com' ]; }; }; then
  (
    unset OTEL_EXPORTER_OTLP_METRICS_ENDPOINT OTEL_EXPORTER_OTLP_LOGS_ENDPOINT OTEL_EXPORTER_OTLP_TRACES_ENDPOINT
    export OTEL_SHELL_SDK_OUTPUT_REDIRECT=/dev/null
    # shellcheck disable=SC2030 # the subshell is intentionally isolated so its environment does not leak into the main script
    export OTEL_SERVICE_NAME="OpenTelemetry GitHub Selfmonitoring"
    export OTEL_TRACES_EXPORTER=none
    export OTEL_LOGS_EXPORTER=none
    if [ "${OTEL_SHELL_CONFIG_GITHUB_IS_TEST:-FALSE}" = FALSE ]; then export OTEL_METRICS_EXPORTER=otlp; else export OTEL_METRICS_EXPORTER=none; fi
    export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
    # shellcheck disable=SC2030 # the subshell is intentionally isolated so its environment does not leak into the main script
    export OTEL_EXPORTER_OTLP_ENDPOINT=http://3.73.14.87:4318
    export OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE=delta
    . otelapi.sh
    # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
    _otel_resource_attributes_process() {
      :
    }
    # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
    _otel_resource_attributes_custom() {
      _otel_resource_attribute string telemetry.sdk.language=github
    }
    if [ "$INPUT_SELF_MONITORING_ANONYMIZE" = true ] || { [ "$INPUT_SELF_MONITORING_ANONYMIZE" = auto ] && { [ "$GITHUB_API_URL" != 'https://api.github.com' ] || [ "$(gh_curl | jq -r .visibility)" != public ]; }; }; then
      unset GITHUB_REPOSITORY_ID GITHUB_REPOSITORY GITHUB_REPOSITORY_OWNER_ID GITHUB_REPOSITORY_OWNER
    fi
    unset GITHUB_WORKFLOW_REF GITHUB_WORKFLOW_SHA GITHUB_WORKFLOW
    otel_init
    counter_handle="$(otel_counter_create counter selfmonitoring.opentelemetry.github.workflow.invocations 1 'Invocations of workflow-level instrumentation')"
    observation_handle="$(otel_observation_create 1)"
    otel_counter_observe "$counter_handle" "$observation_handle"
    otel_shutdown
  ) &
fi

# shellcheck disable=SC2031 # the subshell is intentionally isolated so its environment does not leak into the main script
export OTEL_SERVICE_NAME="${OTEL_SERVICE_NAME:-"$(echo "$GITHUB_REPOSITORY" | cut -d / -f 2-) CI"}"

echo "::group::Resolving Workflow Run Attempt"
workflow_json="$(mktemp)"
jq <"$GITHUB_EVENT_PATH" >"$workflow_json" .workflow_run
if [ "$INPUT_WORKFLOW_RUN_ID" != "$(jq <"$workflow_json" .id)" ] || [ "$INPUT_WORKFLOW_RUN_ATTEMPT" != "$(jq <"$workflow_json" .run_attempt)" ]; then gh_workflow_run "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" >"$workflow_json"; fi
if [ "$(jq <"$workflow_json" -r .status)" != completed ]; then echo "::error ::Workflow not completed yet." && exit 1; fi
echo "::endgroup::"

echo "::group::Resolving Workflow Ref"
workflow_head_ref="$(gh_head_ref "$(jq <"$workflow_json" -r .head_branch)" "$(jq <"$workflow_json" -r .head_sha)" "$(jq <"$workflow_json" -r .event)")"
echo "::endgroup::"

echo "::group::Resolving Workflow Name"
workflow_name="$(gh_curl /actions/workflows/"$(jq <"$workflow_json" -r .workflow_id)" | jq -r .name)"
echo "::endgroup::"

echo "::group::Resolving Jobs, Steps, Logs, and Artifacts"
jobs_json="$(mktemp)"
logs_zip="$(mktemp)"
artifacts_json="$(mktemp)"
gh_jobs "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" | jq .jobs[] >"$jobs_json" && echo "Jobs and Steps ... done" >&2 &
gh_artifacts "$INPUT_WORKFLOW_RUN_ID" | jq -r .artifacts[] >"$artifacts_json" && echo "Artifacts ... done" >&2 &
count=1
if [ -n "${INPUT___FINALLY_JOB_STATUS:-}" ]; then # logs are only available once the workflow run completed, all jobs are observed by job-level instrumentation anyway
  count=60
fi
while [ "$count" -lt 60 ] && ! (gh_workflow_run_logs "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" "$logs_zip" && { unzip -t "$logs_zip" 1>/dev/null 2>/dev/null || [ "$(wc -c <"$logs_zip")" -eq 22 ]; }); do # sometimes downloads fail; runs without executed jobs yield an empty 22-byte zip that unzip -t rejects
  sleep "$count"
  count=$((count * 2))
done
echo "Logs ... done" >&2
wait
if [ -n "${INPUT___FINALLY_JOB_STATUS:-}" ]; then # the finally job is still running (this is part of it), so lets complete it the same way as the workflow run
  jq --arg conclusion "$INPUT___FINALLY_JOB_STATUS" --arg completed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" 'if .status != "completed" then .status = "completed" | .conclusion = (.conclusion // $conclusion) | .completed_at = (.completed_at // $completed_at) else . end' <"$jobs_json" >"$jobs_json".tmp && mv "$jobs_json".tmp "$jobs_json"
fi
if jq -s -e 'any(.[]; .conclusion != "skipped" and (.started_at == null or .started_at == "" or .completed_at == null or .completed_at == ""))' <"$jobs_json" >/dev/null; then
  echo "::notice::Workflow telemetry not exported because a non-skipped job has missing timestamps."
  echo "::endgroup::"
  exit 0
fi
if [ -r "$logs_zip" ] && unzip -t "$logs_zip" 1>/dev/null 2>/dev/null; then
  read_log_file() {
    unzip -Z1 "$logs_zip" | grep '.txt$' | grep -E "^$(printf '%s' "$1" | sed 's/[.[\()*^$+?{|]/\\&/g')" | sed 's/[][*?\\]/\\&/g' | xargs -d '\n' -r unzip -p "$logs_zip" | sed "s/^$(printf '\xef\xbb\xbf')//"
  }
else
  read_log_file() { true; }
  if [ "$(wc -c <"$logs_zip")" -ne 22 ] && [ -z "${INPUT___FINALLY_JOB_STATUS:-}" ]; then echo '::warning::Downloading logs failed, zip file was corrupt!'; fi
  rm -rf "$logs_zip"
fi
script_names="$(read_log_file '' | sed -n 's/^[^ ]* \x1b\[36;1m\(.*\)\x1b\[0m$/\1/p' | sort -u)"
echo "::endgroup::"

echo "::group::Determine Trace ID"
workflow_run_dir="$(mktemp -d)"
gh_artifact_download "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" opentelemetry_workflow_run_"$INPUT_WORKFLOW_RUN_ATTEMPT" "$workflow_run_dir" || true
if [ -r "$workflow_run_dir"/workflow.context/traceparent ]; then
  export OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT="$(cat "$workflow_run_dir"/workflow.context/traceparent)"
elif [ -r "$workflow_run_dir"/workflow.context/b3 ]; then
  # b3 is {trace id}-{span id}[-{sampled}[-{parent span id}]], where a 64-bit trace id is left-padded to 128 bits
  b3="$(cat "$workflow_run_dir"/workflow.context/b3)"
  export OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT="00-$(printf '%032s' "$(echo "$b3" | cut -d - -f 1)" | tr ' ' 0)-$(echo "$b3" | cut -d - -f 2)-01"
# released job-level actions upload otel_propagation (v5.68) or a plain traceparent (up to v5.67), and may still be used with this workflow-level action
elif [ -r "$workflow_run_dir"/otel_propagation ]; then
  export OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT="$(sed -n -e 's/^TRACEPARENT=//p' -e 's/^B3=\([^-]*-[^-]*\).*/00-\1-01/p' "$workflow_run_dir"/otel_propagation | head -n 1)"
elif [ -r "$workflow_run_dir"/traceparent ]; then
  export OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT="$(cat "$workflow_run_dir"/traceparent)"
fi
echo "::endgroup::"

best_effort_context_key() {
  local key="opentelemetry context $1 $2" id
  shift 2
  for id in "$@"; do key="$key $(printf '%s' "$id" | tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' _ | sed -e 's/^@//' -e 's/\[bot\]$//' -e 's/^copilot-swe-agent$/copilot/')"; done
  printf '%s' "$key"
}
best_effort_context_restore() {
  local dir=/tmp/opentelemetry_shell.github.context/"$(printf '%s' "$1" | sha256sum | cut -d ' ' -f 1)" name
  sudo rm -rf "$dir" 2>/dev/null || true
  if cache_restore "$1" </dev/null >/dev/null 2>&1; then
    for name in traceparent tracestate b3; do printf '%s\n' "$(sudo cat "$dir/$name" 2>/dev/null | head -n 1 | tr -d '\r' || true)"; done
  fi
  sudo rm -rf "$dir" 2>/dev/null || true
  sudo rmdir /tmp/opentelemetry_shell.github.context 2>/dev/null || true
}
best_effort_context_save() {
  local traceparent="$1" tracestate="$2" b3="$3"
  [[ "$traceparent" =~ ^[0-9a-f]{2}-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$ ]] || traceparent='' tracestate=''
  [[ "$tracestate" =~ ^[\ -~]{1,512}$ ]] || tracestate=''
  [[ "$b3" =~ ^([0-9a-f]{16}|[0-9a-f]{32})-[0-9a-f]{16}(-[01d](-[0-9a-f]{16})?)?$ ]] || b3=''
  [ -n "$traceparent$b3" ] || return 1
  mkdir -p "$workflow_run_dir"/caller.context
  [ -z "$traceparent" ] || echo "$traceparent" >"$workflow_run_dir"/caller.context/traceparent
  [ -z "$tracestate" ] || echo "$tracestate" >"$workflow_run_dir"/caller.context/tracestate
  [ -z "$b3" ] || echo "$b3" >"$workflow_run_dir"/caller.context/b3
}
best_effort_context_from_body() {
  local body
  body="$(gh_curl /issues/"$1" 2>/dev/null | jq -r '.body // empty' 2>/dev/null | grep -oE '<!-- (traceparent|tracestate|b3|baggage)=[^>]* -->' | tail -n 1 | tr ' ' '\n' || true)"
  best_effort_context_save "$(sed -n 's/^traceparent=//p' <<<"$body" | head -n 1)" "$(sed -n 's/^tracestate=//p' <<<"$body" | head -n 1)" "$(sed -n 's/^b3=//p' <<<"$body" | head -n 1)"
}
best_effort_caller_context() {
  local event head_sha head_branch created_at pull_requests things keys context key
  event="$(jq <"$workflow_json" -r '.event // empty')"
  head_sha="$(jq <"$workflow_json" -r '.head_sha // empty')"
  head_branch="$(jq <"$workflow_json" -r '.head_branch // empty')"
  created_at="$(jq <"$workflow_json" -r '.created_at // .run_started_at // empty')"
  pull_requests="$(jq <"$workflow_json" -r '[.pull_requests[]?.number | tostring] | join(" ")')"
  case "$event" in
    schedule | workflow_dispatch | repository_dispatch | workflow_run | workflow_call | merge_group) return 0 ;;
    issues) things="issue" ;;
    pull_request | pull_request_target) things="pr" ;;
    *) things='issue pr' ;;
  esac
  keys="$(mktemp)"
  local number
  if [ "$event" != push ] && [ -n "$created_at" ]; then
    for number in $(gh_curl '/issues?state=all&sort=created&direction=desc&per_page=20' 2>/dev/null | jq -r --arg created_at "$created_at" --arg things "$things" --arg numbers "$pull_requests" '($created_at | fromdateiso8601) as $created | ($things | split(" ")) as $things | ($numbers | split(" ") | map(tonumber)) as $numbers | .[]? | (if .pull_request then "pr" else "issue" end) as $thing | select($things | index($thing)) | .number as $number | select(($numbers | length) == 0 or ($numbers | index($number))) | select(($created - (.created_at | fromdateiso8601)) as $delta | $delta >= -10 and $delta <= 120) | .number' 2>/dev/null || true); do
      if best_effort_context_from_body "$number"; then
        echo "Caller context found in the body of #$number"
        rm -f "$keys"
        return 0
      fi
    done
  fi
  if [ "$event" = push ]; then
    :
  elif [ -n "$created_at" ]; then
    gh_curl '/issues/events?per_page=100' 2>/dev/null | jq -r --arg created_at "$created_at" --arg things "$things" --arg numbers "$pull_requests" '
      ($created_at | fromdateiso8601) as $created
      | ($things | split(" ")) as $things
      | ($numbers | split(" ") | map(tonumber)) as $numbers
      | [ .[]?
          | select(.issue != null and .created_at != null)
          | (.event | if . == "convert_to_draft" then "converted_to_draft" else . end) as $action
          | select([ "assigned", "unassigned", "labeled", "unlabeled", "review_requested", "review_request_removed", "closed", "reopened", "ready_for_review", "converted_to_draft" ] | index($action))
          | (if .issue.pull_request then "pr" else "issue" end) as $thing
          | select($things | index($thing))
          | .issue.number as $number
          | select(($numbers | length) == 0 or ($numbers | index($number)))
          | (($created - (.created_at | fromdateiso8601))) as $delta
          | select($delta >= -10 and $delta <= 120)
          | { delta: (if $delta < 0 then -$delta else $delta end), thing: $thing, action: $action, number: .issue.number, id: (.assignee.login // .label.name // .requested_reviewer.login // "") }
          | select(($action | IN("assigned", "unassigned", "labeled", "unlabeled", "review_requested", "review_request_removed") | not) or .id != "")
        ]
      | sort_by(.delta)[]
      | [ .thing, .action, (.number | tostring), .id ] | @tsv' 2>/dev/null | while IFS=$'\t' read -r thing action number id; do
      if [ -n "$id" ]; then best_effort_context_key "$thing" "$action" "$number" "$id"; else best_effort_context_key "$thing" "$action" "$number"; fi
      echo
    done >>"$keys" || true
  fi
  case "$event" in
    push | pull_request | pull_request_target | dynamic)
      if [ -n "$head_sha" ] && [ -n "$head_branch" ]; then
        printf '%s\n' "$(best_effort_context_key content push "refs/heads/$head_branch" "$head_sha")" >>"$keys"
        # the name of a pushed tag is reported as the branch of the run
        [ "$event" != push ] || printf '%s\n' "$(best_effort_context_key content push "refs/tags/$head_branch" "$head_sha")" >>"$keys"
      fi
      ;;
  esac
  local candidates
  candidates="$(cat "$keys")"
  rm -f "$keys"
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    context="$(best_effort_context_restore "$key" || true)"
    if best_effort_context_save "$(sed -n 1p <<<"$context")" "$(sed -n 2p <<<"$context")" "$(sed -n 3p <<<"$context")"; then
      echo "Caller context found for: $key"
      return 0
    fi
  done <<<"$candidates"
  if [ "$event" = push ] && [ -n "$head_sha" ] && [ -n "$head_branch" ]; then
    local auto_merge_dir
    auto_merge_dir="$(mktemp -d)"
    if gh_auto_merge_context "$head_sha" "$head_branch" "$auto_merge_dir" && best_effort_context_save "$(cat "$auto_merge_dir"/traceparent 2>/dev/null || true)" "$(cat "$auto_merge_dir"/tracestate 2>/dev/null || true)" "$(cat "$auto_merge_dir"/b3 2>/dev/null || true)"; then
      rm -rf "$auto_merge_dir"
      echo "Caller context found for the auto-merge of $head_sha"
      return 0
    fi
    rm -rf "$auto_merge_dir"
  fi
  for number in $pull_requests; do
    if best_effort_context_from_body "$number"; then
      echo "Caller context found in the body of #$number"
      return 0
    fi
  done
  echo "No caller context found."
}

if [ -z "${OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT:-}" ] && ! [ -d "$workflow_run_dir"/caller.context ]; then
  echo "::group::Determine Caller Context (best effort)"
  best_effort_caller_context || true
  echo "::endgroup::"
fi

echo "::group::Export"
times_dir="$(mktemp -d)"

# the SDK reads this only when it starts, so all supported formats are accepted there to continue from a caller context in any of them
export OTEL_PROPAGATORS=tracecontext,b3
. otelapi.sh
export OTEL_DISABLE_RESOURCE_DETECTION=TRUE
repo_properties="$(gh_repo_properties 2>/dev/null || echo '[]')"
_otel_resource_attributes_process() {
  _otel_resource_attribute string github.repository.id="$(jq <"$workflow_json" -r .repository.id)"
  _otel_resource_attribute string github.repository.name="$(jq <"$workflow_json" -r .repository.name)"
  _otel_resource_attribute string github.repository.owner.id="$(jq <"$workflow_json" -r .repository.owner.id)"
  _otel_resource_attribute string github.repository.owner.name="$(jq <"$workflow_json" -r .repository.owner.login)"
  _otel_resource_attribute string github.actions.workflow.id="$(jq <"$workflow_json" -r .workflow_id)"
  _otel_resource_attribute string github.actions.workflow.name="$workflow_name"
  _otel_resource_attribute string github.actions.workflow.ref="$(jq <"$workflow_json" -r .repository.owner.login)"/"$(jq <"$workflow_json" -r .repository.name)"/"$(jq <"$workflow_json" -r .path)"@"$workflow_head_ref"
  _otel_resource_attribute string github.actions.workflow.sha="$(jq <"$workflow_json" -r .head_sha)"
  printf '%s' "$repo_properties" | jq -r '.[] | select(.value != null and .value != "") | [.property_name, .value] | @tsv' | while IFS=$'\t' read -r key value; do
    _otel_resource_attribute string "github.repository.property.$key=$value"
  done
}
_otel_resource_attributes_custom() {
  _otel_resource_attribute string telemetry.sdk.language=github
}

otel_init
# internally, only traceparent is used, so activating a span must not export a b3 that would win over the traceparent of a job or step span when starting its children
export OTEL_PROPAGATORS=tracecontext
if [ -d "$workflow_run_dir"/caller.context ]; then
  unset TRACEPARENT TRACESTATE B3
  if [ -r "$workflow_run_dir"/caller.context/traceparent ]; then export TRACEPARENT="$(cat "$workflow_run_dir"/caller.context/traceparent)"; fi
  if [ -r "$workflow_run_dir"/caller.context/tracestate ]; then export TRACESTATE="$(cat "$workflow_run_dir"/caller.context/tracestate)"; fi
  if [ -r "$workflow_run_dir"/caller.context/b3 ]; then export B3="$(cat "$workflow_run_dir"/caller.context/b3)"; fi
fi
cicd_pipeline_run_duration_handle="$(otel_counter_create counter cicd.pipeline.run.duration s 'Duration of a pipeline run grouped by pipeline, state and result')"
cicd_pipeline_run_errors_handle="$(otel_counter_create counter cicd.pipeline.run.errors '{error}' 'The number of errors encountered in pipeline runs')"
workflow_run_counter_handle="$(otel_counter_create counter github.actions.workflows 1 'Number of workflow runs')"
job_run_counter_handle="$(otel_counter_create counter github.actions.jobs 1 'Number of job runs')"
step_run_counter_handle="$(otel_counter_create counter github.actions.steps 1 'Number of step runs')"
action_run_counter_handle="$(otel_counter_create counter github.actions.actions 1 'Number of action runs')"
workflow_duration_counter_handle="$(otel_counter_create counter github.actions.workflows.duration s 'Duration of workflow runs')"
job_duration_counter_handle="$(otel_counter_create counter github.actions.jobs.duration s 'Duration of job runs')"
step_duration_counter_handle="$(otel_counter_create counter github.actions.steps.duration s 'Duration of step runs')"
action_duration_counter_handle="$(otel_counter_create counter github.actions.actions.duration s 'Duration of action runs')"

link="${GITHUB_SERVER_URL:-https://github.com}"/"$(jq <"$workflow_json" -r .repository.owner.login)"/"$(jq <"$workflow_json" -r .repository.name)"/actions/runs/"$(jq <"$workflow_json" -r .id)"
workflow_started_at="$(jq <"$workflow_json" -r .run_started_at)"
workflow_ended_at="$(jq <"$jobs_json" -r '.completed_at | select(. != null and . != "")' | sort -r | head -n 1)"
workflow_ended_at="${workflow_ended_at:-$(jq <"$workflow_json" -r '.updated_at // .run_started_at')}"
last_log_timestamp="$(read_log_file '' | cut -d ' ' -f 1 | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+Z$' | sort | tail -n 1 || true)"
if [ "$last_log_timestamp" '>' "$workflow_ended_at" ]; then workflow_ended_at="$last_log_timestamp"; fi

observation_handle="$(otel_observation_create 1)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.id="$(jq <"$workflow_json" -r .workflow_id)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow_run.conclusion="$(jq <"$workflow_json" -r .conclusion)"
otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
otel_counter_observe "$workflow_run_counter_handle" "$observation_handle"

observation_handle="$(otel_observation_create "$(python3 -c "print(str(max(0, $(date -d "$workflow_ended_at" '+%s.%N') - $(date -d "$workflow_started_at" '+%s.%N'))))")")"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.id="$(jq <"$workflow_json" -r .workflow_id)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow_run.conclusion="$(jq <"$workflow_json" -r .conclusion)"
otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
otel_counter_observe "$workflow_duration_counter_handle" "$observation_handle"

workflow_span_handle="$(otel_span_start @"$workflow_started_at" CONSUMER "$(jq <"$workflow_json" -r .name)")"
unset B3
otel_span_attribute_typed "$workflow_span_handle" string github.actions.type=workflow
otel_span_attribute_typed "$workflow_span_handle" string github.actions.url.full="$link"/attempts/"$(jq <"$workflow_json" -r .run_attempt)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.workflow.id="$(jq <"$workflow_json" -r .workflow_id)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.workflow.name="$workflow_name"
otel_span_attribute_typed "$workflow_span_handle" int github.actions.workflow_run.id="$(jq <"$workflow_json" .id)"
otel_span_attribute_typed "$workflow_span_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
otel_span_attribute_typed "$workflow_span_handle" int github.actions.workflow_run.number="$(jq <"$workflow_json" .run_number)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.conclusion="$(jq <"$workflow_json" -r .conclusion)"
otel_span_attribute_typed "$workflow_span_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.event.ref="$workflow_head_ref"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.event.ref.sha="$(jq <"$workflow_json" -r .head_sha)"
otel_span_attribute_typed "$workflow_span_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
workflow_triggering_actor="$(jq <"$workflow_json" -r '.triggering_actor.login // empty')"
[ -z "$workflow_triggering_actor" ] || [ "$workflow_triggering_actor" = "$(jq <"$workflow_json" -r .actor.login)" ] || otel_span_attribute_typed "$workflow_span_handle" string github.actions.triggering_actor.name="$workflow_triggering_actor"
jq <"$workflow_json" -r '.pull_requests[]?.number | tostring' 2>/dev/null | while read -r pr_number; do otel_span_attribute_typed "$workflow_span_handle" +string[1] github.actions.pull_request.numbers="$pr_number"; done
if [ "$INPUT_WORKFLOW_RUN_ATTEMPT" -gt 1 ] && gh_artifact_download "$INPUT_WORKFLOW_RUN_ID" "$((INPUT_WORKFLOW_RUN_ATTEMPT - 1))" opentelemetry_workflow_run_"$((INPUT_WORKFLOW_RUN_ATTEMPT - 1))" opentelemetry_workflow_run_prev; then
  previous_traceparent="$(cat opentelemetry_workflow_run_prev/workflow.context/traceparent 2>/dev/null || true)"
  previous_b3="$(cat opentelemetry_workflow_run_prev/workflow.context/b3 2>/dev/null || true)"
  if [ -n "$previous_traceparent$previous_b3" ]; then otel_link_add "$(otel_link_create "$previous_traceparent" "" "$previous_b3")" "$workflow_span_handle"; fi
fi
otel_span_activate "$workflow_span_handle"
[ -z "${INPUT_DEBUG}" ] || echo "span workflow $TRACEPARENT $(jq <"$workflow_json" -r .name)" >&2
if [ "$(jq <"$workflow_json" .conclusion -r)" = failure ]; then otel_span_error "$workflow_span_handle"; fi
echo ::notice title=Observability Information::"Trace ID: $(echo "$TRACEPARENT" | cut -d - -f 2), Span ID: $(echo "$TRACEPARENT" | cut -d - -f 3), Trace Deep Link: $(OTEL_EXPORTER_OTLP_TRACES_ENDPOINT="${INTERNAL_OTEL_TRACE_LINK_ENDPOINT:-${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT:-}}" print_trace_link "$workflow_started_at" || echo unavailable) , GitHub Workflow Run: $link/attempts/$(jq <"$workflow_json" -r .run_attempt)"
otel_span_end "$workflow_span_handle" @"$workflow_ended_at"

jq <"$jobs_json" -r --unbuffered '. | ["'"$TRACEPARENT"'", .id, .conclusion, .created_at, .started_at, .completed_at, .name] | map(if . == null or . == "" then "null" else . end) | @tsv' | while IFS=$'\t' read -r TRACEPARENT job_id job_conclusion job_created_at job_started_at job_completed_at job_name; do
  if [ "$job_conclusion" = skipped ]; then continue; fi
  if jq <"$artifacts_json" -r .name | grep -qE '^opentelemetry_job_'"$job_id"'_signals_.*$'; then
    # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
    export_deferred_signal_artifacts() {
      artifact_name="$1"
      dir="$(mktemp -d)"
      gh_artifact_download "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" "$artifact_name" "$dir" || return 0
      (cd "$dir" && for file in *.logs *.metrics *.traces; do [ -e "$file" ] && echo "$file"; done | parallel -j 16 export_deferred_signal_file)
      rm -rf "$dir"
    }
    export -f export_deferred_signal_artifacts
    # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
    export_deferred_signal_file() {
      file="$1"
      case "$file" in
        *.logs)
          # shellcheck disable=SC2031 # the subshell is intentionally isolated so its environment does not leak into the main script
          OTEL_EXPORTER_OTLP_SIGNAL_ENDPOINT="${OTEL_EXPORTER_OTLP_LOGS_ENDPOINT:-${OTEL_EXPORTER_OTLP_ENDPOINT}/v1/logs}"
          OTEL_EXPORTER_OTLP_SIGNAL_HEADERS="$OTEL_EXPORTER_OTLP_LOGS_HEADERS"
          ;;
        *.metrics)
          # shellcheck disable=SC2031 # the subshell is intentionally isolated so its environment does not leak into the main script
          OTEL_EXPORTER_OTLP_SIGNAL_ENDPOINT="${OTEL_EXPORTER_OTLP_METRICS_ENDPOINT:-${OTEL_EXPORTER_OTLP_ENDPOINT}/v1/metrics}"
          OTEL_EXPORTER_OTLP_SIGNAL_HEADERS="$OTEL_EXPORTER_OTLP_METRICS_HEADERS"
          ;;
        *.traces)
          # shellcheck disable=SC2031 # the subshell is intentionally isolated so its environment does not leak into the main script
          OTEL_EXPORTER_OTLP_SIGNAL_ENDPOINT="${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT:-${OTEL_EXPORTER_OTLP_ENDPOINT}/v1/traces}"
          OTEL_EXPORTER_OTLP_SIGNAL_HEADERS="$OTEL_EXPORTER_OTLP_TRACES_HEADERS"
          ;;
        *) return 1 ;;
      esac
      headers="$(mktemp)"
      {
        read -r content_type
        read -r content_encoding
      } <"$file"
      echo "Content-Type: $content_type" >>"$headers"
      [ -n "$content_encoding" ] && echo "Content-Encoding: $content_encoding" >>"$headers"
      printf '%b' "$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_SIGNAL_HEADERS" | tr ',' '\n' | grep -v '^$' | sed -e 's/\\/\\\\/g' -e '/=.*[^ ] .*[^ ]/!s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g' -e 's/=/: /')" >>"$headers"
      tail -n +3 "$file" | curl -s --fail --retry 8 "$OTEL_EXPORTER_OTLP_SIGNAL_ENDPOINT" --header @"$headers" --data-binary @-
      rm "$headers"
    }
    export -f export_deferred_signal_file
    jq -r '.name' "$artifacts_json" | grep -E '^opentelemetry_job_'"$job_id"'_signals_.*$' | parallel -j 16 export_deferred_signal_artifacts
    continue
  fi
  if [ "$job_started_at" '<' "$workflow_started_at" ] || jq <"$artifacts_json" -r .name | grep -q '^opentelemetry_job_'"$job_id"'$'; then continue; fi
  job_log_file="$(printf '%s' "${job_name//\//_}" | tr -d ':')"
  last_log_timestamp="$(read_log_file "$job_log_file"/ | grep -aoE '^[0-9]{4}-[0-1][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]\.[0-9]{7}Z' | tail -n 1 || true)"
  if [ -n "$last_log_timestamp" ] && [ "$last_log_timestamp" '>' "$job_completed_at" ]; then job_completed_at="$last_log_timestamp"; fi

  observation_handle="$(otel_observation_create "$(python3 -c "print(str(max(0, $(date -d "$job_completed_at" '+%s.%N') - $(date -d "$job_started_at" '+%s.%N'))))")")"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="$job_name"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=executing
  case "$job_conclusion" in
    neutral) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=success ;;
    skipped) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=skip ;;
    cancelled) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=cancellation ;;
    timed_out) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=timeout ;;
    *) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result="$job_conclusion" ;;
  esac
  otel_counter_observe "$cicd_pipeline_run_duration_handle" "$observation_handle"

  if [ "$job_conclusion" = failure ]; then
    observation_handle="$(otel_observation_create 1)"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="$job_name"
    otel_counter_observe "$cicd_pipeline_run_errors_handle" "$observation_handle"
  fi

  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow_run.conclusion="$(jq <"$workflow_json" -r .conclusion)"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.conclusion="$job_conclusion"
  otel_counter_observe "$job_run_counter_handle" "$observation_handle"

  observation_handle="$(otel_observation_create "$(python3 -c "print(str(max(0, $(date -d "$job_completed_at" '+%s.%N') - $(date -d "$job_started_at" '+%s.%N'))))")")"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow_run.conclusion="$(jq <"$workflow_json" -r .conclusion)"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.conclusion="$job_conclusion"
  otel_counter_observe "$job_duration_counter_handle" "$observation_handle"

  job_span_handle="$(otel_span_start @"$job_started_at" SERVER "$job_name")"
  otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.run.id="$job_id"
  otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.name="$job_name"
  otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.action.name=RUN
  otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.run.url.full="$link"/job/"$job_id"
  otel_span_attribute_typed "$job_span_handle" string github.actions.type=job
  otel_span_attribute_typed "$job_span_handle" string github.actions.url.full="$link"/job/"$job_id"
  otel_span_attribute_typed "$job_span_handle" int github.actions.job.id="$job_id"
  otel_span_attribute_typed "$job_span_handle" string github.actions.job.name="$job_name"
  otel_span_attribute_typed "$job_span_handle" string github.actions.conclusion="$job_conclusion"
  job_runner_name="$(jq <"$jobs_json" -r '. | select(.id == '"$job_id"') | .runner_name // empty')"
  job_runner_group_name="$(jq <"$jobs_json" -r '. | select(.id == '"$job_id"') | .runner_group_name // empty')"
  [ -z "$job_runner_name" ] || otel_span_attribute_typed "$job_span_handle" string github.actions.runner.name="$job_runner_name"
  [ -z "$job_runner_group_name" ] || otel_span_attribute_typed "$job_span_handle" string github.actions.runner.group.name="$job_runner_group_name"
  jq <"$jobs_json" -r '. | select(.id == '"$job_id"') | .labels[]? // empty' | while read -r label; do otel_span_attribute_typed "$job_span_handle" +string[1] github.actions.runner.labels="$label"; done
  job_queue_duration_s="$(python3 -c "print(str(max(0, $(date -d "$job_started_at" '+%s.%N') - $(date -d "$job_created_at" '+%s.%N'))))" 2>/dev/null || true)"
  if [ -n "$job_queue_duration_s" ]; then
    otel_span_attribute_typed "$job_span_handle" float github.actions.job.queue.duration="$job_queue_duration_s"
    observation_handle="$(otel_observation_create "$job_queue_duration_s")"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="$job_name"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=pending
    case "$job_conclusion" in
      neutral) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=success ;;
      skipped) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=skip ;;
      cancelled) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=cancellation ;;
      timed_out) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=timeout ;;
      *) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result="$job_conclusion" ;;
    esac
    otel_counter_observe "$cicd_pipeline_run_duration_handle" "$observation_handle"
  fi
  otel_span_activate "$job_span_handle"
  [ -z "${INPUT_DEBUG}" ] || echo "span job $TRACEPARENT $job_name" >&2
  jq <"$jobs_json" -r --unbuffered '. | select(.id == '"$job_id"') | .steps[] | ["'"$TRACEPARENT"'", "'"$job_id"'", .number, .conclusion, .started_at, .completed_at, .name] | map(if . == null or . == "" then "null" else . end) | @tsv'
  otel_span_deactivate "$job_span_handle"
  case "$job_conclusion" in
    failure)
      otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result=failure
      otel_span_error "$job_span_handle"
      ;;
    neutral) otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result=success ;;
    cancelled) otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result=cancellation ;;
    timed_out) otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result=timeout ;;
    skipped) otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result=skip ;;
    *) otel_span_attribute_typed "$job_span_handle" string cicd.pipeline.result="$job_conclusion" ;;
  esac
  otel_span_end "$job_span_handle" @"$job_completed_at"

done | while IFS=$'\t' read -r TRACEPARENT job_id step_number step_conclusion step_started_at step_completed_at step_name; do
  if [ "$step_conclusion" = skipped ]; then continue; fi
  if [ "$step_started_at" = null ]; then continue; fi
  if [ "$step_completed_at" = null ]; then step_completed_at="$step_started_at"; fi
  if [ -r "$times_dir"/"$TRACEPARENT" ]; then
    previous_step_completed_at="$(cat "$times_dir"/"$TRACEPARENT")"
    if [ "$previous_step_completed_at" '>' "$step_started_at" ]; then step_started_at="$previous_step_completed_at"; fi
    if [ "$step_started_at" '>' "$step_completed_at" ]; then step_completed_at="$step_started_at"; fi
  fi
  job_name="$(jq <"$jobs_json" -r '. | select(.id == '"$job_id"') | .name')"
  step_log_file="$(printf '%s' "${job_name//\//_}"/"$step_number"_ | tr -d ':')"
  last_log_timestamp="$(read_log_file "$step_log_file" | grep -aoE '^[0-9]{4}-[0-1][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]\.[0-9]{7}Z' | tail -n 1 || true)"
  if [ -n "$last_log_timestamp" ] && [ "$last_log_timestamp" '>' "$step_completed_at" ]; then step_completed_at="$last_log_timestamp"; fi

  action_name="$step_name"
  case "$action_name" in
    'Pre '*) action_phase=pre ;;
    'Build '*) action_phase=pre ;;
    'Run '*) action_phase=main ;;
    'Post '*) action_phase=post ;;
    'Set up job') action_phase=pre ;;
    'Complete job') action_phase=post ;;
    *) unset action_phase ;;
  esac
  if [ -n "${action_phase:-}" ]; then
    action_name="${action_name#* }"
    action_name="${action_name#Run }"
  fi
  if echo "$action_name" | grep -qE '^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+(/[a-zA-Z0-9_.-]+)*(@[^[:space:]]+)?$' && ! printf '%s\n' "$script_names" | grep -qxF -- "$action_name"; then
    if _otel_string_contains "$action_name" @; then
      action_tag="${action_name##*@}"
      action_name="${action_name%%@*}"
    else
      action_tag=main
    fi
  else
    unset action_name action_tag
  fi

  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="$step_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.conclusion="$step_conclusion"
  otel_counter_observe "$step_run_counter_handle" "$observation_handle"

  observation_handle="$(otel_observation_create "$(python3 -c "print(str(max(0, $(date -d "$step_completed_at" '+%s.%N') - $(date -d "$step_started_at" '+%s.%N'))))")")"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="$step_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.conclusion="$step_conclusion"
  otel_counter_observe "$step_duration_counter_handle" "$observation_handle"

  if [ -n "${action_name:-}" ]; then
    observation_handle="$(otel_observation_create 1)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
    otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
    otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="$step_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.name="$action_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.ref="$action_tag"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.conclusion="$step_conclusion"
    otel_counter_observe "$action_run_counter_handle" "$observation_handle"

    observation_handle="$(otel_observation_create "$(python3 -c "print(str(max(0, $(date -d "$step_completed_at" '+%s.%N') - $(date -d "$step_started_at" '+%s.%N'))))")")"
    otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$workflow_name"
    otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$(jq <"$workflow_json" .run_attempt)"
    otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$(jq <"$workflow_json" .actor.id)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$(jq <"$workflow_json" -r .actor.login)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$(jq <"$workflow_json" -r .event)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$workflow_head_ref"
    otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$(jq <"$workflow_json" -r .head_branch)"
    otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$job_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="$step_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.name="$action_name"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.ref="$action_tag"
    otel_observation_attribute_typed "$observation_handle" string github.actions.action.conclusion="$step_conclusion"
    otel_counter_observe "$action_duration_counter_handle" "$observation_handle"
  fi

  step_span_name="${step_name,,}"
  case "$step_name" in 'Run '*) step_span_name=run ;; *) ;; esac
  step_span_handle="$(otel_span_start @"$step_started_at" INTERNAL "${action_name:-$step_span_name}")"
  otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.id="$step_number"
  otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.name="$step_name"
  otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.url.full="$link"/job/"$job_id"'#'step:"$step_number":1
  otel_span_attribute_typed "$step_span_handle" string github.actions.type=step
  otel_span_attribute_typed "$step_span_handle" string github.actions.url.full="$link"/job/"$job_id"'#'step:"$step_number":1
  otel_span_attribute_typed "$step_span_handle" string github.actions.step.name="$step_name"
  otel_span_attribute_typed "$step_span_handle" string github.actions.action.name="${action_name:-}"
  otel_span_attribute_typed "$step_span_handle" string github.actions.action.ref="${action_tag:-}"
  otel_span_attribute_typed "$step_span_handle" string github.actions.action.phase="${action_phase:-}"
  otel_span_attribute_typed "$step_span_handle" string github.actions.conclusion="$step_conclusion"
  otel_span_activate "$step_span_handle"
  { read_log_file "$step_log_file" || [ "$step_conclusion" = skipped ] || echo "::warning ::Cannot resolve log for job $job_name step $step_number, log file is missing." >&2; } | while read -r line; do
    timestamp="${line%% *}"
    if ! [[ "$timestamp" =~ ^[0-9]{4}-[0-1][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]\.[0-9]{7}Z$ ]]; then continue; fi
    line="${line#* }"
    case "$line" in
      '[command]'*)
        severity=trace
        line="${line#[command]}"
        ;;
      '##[group]'*)
        severity=unspecified
        line="${line#*]}"
        ;;
      '##[endgroup]')
        severity=unspecified
        line=""
        ;;
      '##['*']'*)
        severity="${line#*[}"
        severity="${severity%%]*}"
        line="${line#*]}"
        ;;
      *) severity=unspecified ;;
    esac
    case "$severity" in
      trace) severity=1 ;;
      debug) severity=5 ;;
      notice) severity=9 ;;
      warning) severity=13 ;;
      error) severity=17 ;;
      *) severity=0 ;;
    esac
    [ -z "${INPUT_DEBUG}" ] || echo "log $TRACEPARENT $job_name $timestamp $severity $line" >&2
    _otel_log_record "$TRACEPARENT" "" "$timestamp" "$severity" "$line"
  done
  [ -z "${INPUT_DEBUG}" ] || echo "span step $TRACEPARENT $step_name" >&2
  otel_span_deactivate "$step_span_handle"
  case "$step_conclusion" in
    failure)
      otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result=failure
      otel_span_error "$step_span_handle"
      ;;
    neutral) otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result=success ;;
    cancelled) otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result=cancellation ;;
    timed_out) otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result=timeout ;;
    skipped) otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result=skip ;;
    *) otel_span_attribute_typed "$step_span_handle" string cicd.pipeline.task.run.result="$step_conclusion" ;;
  esac
  otel_span_end "$step_span_handle" @"$step_completed_at"
  echo "$step_completed_at" >"$times_dir"/"$TRACEPARENT"

done

echo "::endgroup::"

otel_shutdown
while pgrep ${INPUT___FINALLY_JOB_STATUS:+-s 0} -f /opt/opentelemetry_shell/; do sleep 1; done # as part of the finally job, only wait for our own processes, not for leftovers of the job
