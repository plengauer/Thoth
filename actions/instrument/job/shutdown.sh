#!/bin/sh
set -e

# The workflow-level instrumentation normally runs in a separate workflow that is triggered once this workflow run completes.
# If this job is the one and only job of the workflow run (final_job), we run the workflow-level instrumentation right here instead,
# avoiding the scheduling of an extra job. At this point, everything else of this job is done already,
# so the result of this job is the result of the workflow run.
run_workflow_instrumentation_if_final_job() {
  [ "${INPUT_FINAL_JOB:-false}" = true ] || return 0
  # shellcheck disable=SC2154 # the variable is provided by the environment
  environment_file="${STATE_final_job_environment_file:-}"
  if [ -z "$environment_file" ] || ! [ -r "$environment_file" ]; then
    echo "::warning::Workflow-level instrumentation could not run as part of this final job because the original configuration was not preserved. Telemetry for this workflow run is incomplete or missing."
    return 0
  fi
  workflow_instrumentation_timeout="${OTEL_GITHUB_JOB_SHUTDOWN_TIMEOUT:-600}"
  workflow_instrumentation_is_test="${OTEL_SHELL_CONFIG_GITHUB_IS_TEST:-FALSE}"
  workflow_instrumentation_dir="$(cd "$(dirname "$0")"/../workflow && pwd)"
  echo "Running workflow-level instrumentation as part of this final job ..."
  # run with the original configuration of the user (the current one points to the job-local collector that has been shut down already)
  # and without the trace context of this job (the workflow span is the parent of the job span, not its child)
  for name in $(env | sed -n 's/^\(OTEL_[A-Za-z0-9_]*\)=.*$/\1/p'); do unset "$name"; done
  unset TRACEPARENT TRACESTATE B3 BAGGAGE COPILOT_OTEL_ENABLED
  # simulate the inputs of the workflow-level instrumentation, inputs with the same name (github_token, debug, self_monitoring, ...) are passed as they are
  INPUT_REPOSITORY="$GITHUB_REPOSITORY" \
    INPUT_WORKFLOW_RUN_ID="$GITHUB_RUN_ID" \
    INPUT_WORKFLOW_RUN_ATTEMPT="$GITHUB_RUN_ATTEMPT" \
    INPUT___FINAL_JOB_STATUS="${INPUT___JOB_STATUS:-success}" \
    timeout "$workflow_instrumentation_timeout" bash -c 'cd "$1" && . "$2" && exec bash -e ./main.sh' bash "$workflow_instrumentation_dir" "$environment_file" \
    || {
      echo "::warning::Workflow-level instrumentation failed as part of this final job. Telemetry for this workflow run is incomplete or missing. The job itself is unaffected. Please report this at https://github.com/plengauer/Thoth/issues."
      rm -f "$environment_file"
      [ "$workflow_instrumentation_is_test" = FALSE ] || return 1
    }
  rm -f "$environment_file"
}

if [ -n "${STATE_disabled:-}" ] || [ -z "${STATE_pid:-}" ]; then
  run_workflow_instrumentation_if_final_job
  exit 0
fi
if [ "$INPUT___JOB_STATUS" = failure ]; then
  touch /tmp/opentelemetry_shell.github.error
fi
root_pid="$STATE_pid"
debug_log_file=/tmp/opentelemetry_shell.github.debug.log
shutdown_timeout="${OTEL_GITHUB_JOB_SHUTDOWN_TIMEOUT:-600}"

root_process_state() {
  awk '/^State:/ { print $2; exit }' /proc/"$root_pid"/status 2>/dev/null || true
}

# Reading the debug log below is a rendezvous on a fifo: it blocks in open()
# until root4job_end, the SIGUSR1 handler, opens the same fifo for writing.
# A successful kill does not promise that handler will ever run. Signaling a
# zombie returns 0 and discards the signal, and a root process re-parented away
# from the already exited pre-step stays a zombie whenever the runner image has
# no reaping init, which is why container images such as ubuntu-slim hit this.
# A recycled pid behaves the same way. Without the guards below the read then
# blocks until the runner tears the whole job down, which showed up as post
# steps hanging 15+ minutes while emitting nothing at all (see issue #4256).
# So reject a zombie explicitly, and bound every blocking read regardless, so
# that a lost flush costs telemetry rather than the job.
if ! kill -0 "$root_pid" 2>/dev/null; then
  shutdown_warning="its root process $root_pid no longer exists"
elif [ "$(root_process_state)" = Z ]; then
  shutdown_warning="its root process $root_pid is a zombie and cannot handle signals"
elif ! kill -USR1 "$root_pid" 2>/dev/null; then
  shutdown_warning="its root process $root_pid could not be signaled"
elif ! timeout "$shutdown_timeout" cat "$debug_log_file"; then
  root_state="$(root_process_state)"
  shutdown_warning="its root process $root_pid did not finish shutting down within ${shutdown_timeout}s and is now in state ${root_state:-gone}"
fi
if [ -n "${shutdown_warning:-}" ]; then
  echo "::warning::Job-level instrumentation could not be shut down cleanly because ${shutdown_warning}. Telemetry for this job is incomplete or missing. The job itself is unaffected. Please report this at https://github.com/plengauer/Thoth/issues."
fi
# shellcheck disable=SC2154 # the variable is assigned by the sourced instrumentation library or provided by the environment
timeout "$shutdown_timeout" cat <"$STATE_log_file" >"$STATE_otel_shell_sdk_output_redirect" || true
run_workflow_instrumentation_if_final_job
