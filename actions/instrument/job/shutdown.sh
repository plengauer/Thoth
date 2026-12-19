#!/bin/sh
set -e

run_workflow_instrumentation_if_finally_job() {
  if [ -z "${STATE_finally_job_pid:-}" ]; then # not the finally job, the workflow-level instrumentation runs in a separate workflow
    return 0
  fi
  finally_job_pid="$STATE_finally_job_pid"
  rm -f /tmp/opentelemetry_shell.github.finally_job.log /tmp/opentelemetry_shell.github.finally_job.exit_code
  echo "${INPUT___JOB_STATUS:-success}" >/tmp/opentelemetry_shell.github.finally_job.status
  if [ "$(awk '/^State:/ { print $2; exit }' /proc/"$finally_job_pid"/status 2>/dev/null || true)" = Z ] || ! kill -USR1 "$finally_job_pid" 2>/dev/null; then # zombies swallow signals, see below
    echo "::warning::Workflow-level instrumentation could not run as part of this job because its process $finally_job_pid no longer exists. Telemetry for this workflow run is incomplete or missing."
    return 0
  fi
  # shellcheck disable=SC2016 # the expressions are expanded by the inner shell
  timeout "${OTEL_GITHUB_JOB_SHUTDOWN_TIMEOUT:-600}" sh -c 'while kill -0 "$1" 2>/dev/null && [ "$(awk "/^State:/ { print \$2; exit }" /proc/"$1"/status 2>/dev/null || true)" != Z ]; do sleep 1; done' sh "$finally_job_pid" || true
  # shellcheck disable=SC2016 # the expressions are expanded by the inner shell
  if ! timeout 5s sh -c 'while pgrep -s "$1" | grep -vqx "$1"; do sleep 1; done' sh "$finally_job_pid"; then # leftovers of its session (most likely the SDK still exporting) get a short grace period only
    pkill -s "$finally_job_pid" 2>/dev/null || true
  fi
  cat /tmp/opentelemetry_shell.github.finally_job.log 2>/dev/null || true
  if [ "$(cat /tmp/opentelemetry_shell.github.finally_job.exit_code 2>/dev/null || true)" != 0 ]; then # failed or timed out
    echo "::warning::Workflow-level instrumentation failed as part of this job. Telemetry for this workflow run is incomplete or missing. The job itself is unaffected. Please report this at https://github.com/plengauer/Thoth/issues."
  fi
}

if [ -n "${STATE_disabled:-}" ] || [ -z "${STATE_pid:-}" ]; then
  run_workflow_instrumentation_if_finally_job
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
run_workflow_instrumentation_if_finally_job
