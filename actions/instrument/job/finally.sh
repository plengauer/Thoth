#!/bin/bash

# Runs the workflow-level instrumentation as part of the very last job of a workflow run.
# This saves an extra workflow, but the run is still in progress at this point,
# so its conclusion is derived from all other jobs. A failure here never affects the job itself.

run() {
  eval "${INTERNAL_OTEL_FINALLY_JOB_ENVIRONMENT-}"
  cd ../workflow || return 1
  . ../shared/github.sh
  export INPUT_REPOSITORY="$GITHUB_REPOSITORY" INPUT_WORKFLOW_RUN_ID="$GITHUB_RUN_ID" INPUT_WORKFLOW_RUN_ATTEMPT="$GITHUB_RUN_ATTEMPT" INPUT___FINALLY_JOB_STATUS="$(cat /tmp/opentelemetry_shell.github.finally_job.status)" OTEL_SHELL_SDK_OUTPUT_REDIRECT=/dev/null
  export GITHUB_EVENT_PATH="$(mktemp)"
  # the run is still in progress (this job is part of it), so derive its conclusion from this job and all other jobs, which are all completed already
  conclusion="$({ gh_jobs "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" || true; } | jq -s -r --arg own "$INPUT___FINALLY_JOB_STATUS" '[.[].jobs[]?.conclusion] + [$own] | if any(.[]; . == "failure" or . == "timed_out" or . == "startup_failure") then "failure" elif any(.[]; . == "cancelled") then "cancelled" else "success" end')"
  gh_workflow_run "$INPUT_WORKFLOW_RUN_ID" "$INPUT_WORKFLOW_RUN_ATTEMPT" | jq --arg conclusion "${conclusion:-$INPUT___FINALLY_JOB_STATUS}" '{ workflow_run: (.status = "completed" | .conclusion = (.conclusion // $conclusion)) }' >"$GITHUB_EVENT_PATH"
  bash -e ./main.sh
}

cd "$(dirname "$0")" || exit 1
# the context of the job must not become the context of the workflow
unset OTEL_RESOURCE_ATTRIBUTES TRACEPARENT TRACESTATE B3 BAGGAGE
export -f run
# its own session, because the workflow-level instrumentation waits for all SDK processes of its session
if ! setsid --wait timeout "${OTEL_GITHUB_JOB_SHUTDOWN_TIMEOUT:-600}" bash -c run; then
  echo "::warning::Workflow-level instrumentation failed as part of this job. Telemetry for this workflow run is incomplete or missing. The job itself is unaffected. Please report this at https://github.com/plengauer/Thoth/issues."
fi
