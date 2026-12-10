#!/bin/bash
if [ -z "$GITHUB_RUN_ID" ] || [ "$(cat /proc/$PPID/cmdline | tr '\000-\037' ' ' | cut -d ' ' -f 1 | rev | cut -d / -f 1 | rev)" != "Runner.Worker" ]; then
  unset OTEL_SHELL_COMMAND_OVERRIDE
  exec "$@"
fi

variable_name_2_attribute_key() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}
variable_name_2_attribute_value() {
  case "$1" in
    *-*) node -e "console.log(require('process').env['$1']);" ;;
    *) printf '%s' "${!1}" ;;
  esac
}
github_properties_to_kvps() {
  current_delimiter_file="$(mktemp -u)"
  first="$(mktemp -u)"
  while read -r line; do
    if [ -r "$current_delimiter_file" ]; then
      if [ "$line" = "$(cat "$current_delimiter_file")" ]; then
        printf '\n'
        rm "$current_delimiter_file" "$first" 2>/dev/null
      else
        if [ -f "$first" ]; then printf ' '; else touch "$first"; fi
        printf '%s' "$line"
      fi
    else
      case "$line" in
        *=*) printf '%s\n' "$line" ;;
        *'<<'*)
          printf '%s' "${line##*<<}" >"$current_delimiter_file"
          printf '%s' "${line%<<*}="
          ;;
        *) printf '%s\n' "$line" ;;
      esac
    fi
  done
}
resolve_github_action_subpath() {
  # javascript actions do not get GITHUB_ACTION_PATH, so find the action directory by looking for the manifest that declares the executed script
  [ "${_OTEL_GITHUB_STEP_ACTION_TYPE##*/}" = javascript ] || return 0
  [ -n "${GITHUB_ACTION_REPOSITORY:-}" ] && [ -n "${GITHUB_ACTION_REF:-}" ] || return 0
  action_marker="/_actions/$GITHUB_ACTION_REPOSITORY/$GITHUB_ACTION_REF/"
  for action_arg in "$@"; do
    case "$action_arg" in
      /*"$action_marker"*)
        action_root="${action_arg%%"$action_marker"*}${action_marker%/}"
        action_script="$(realpath -m "$action_arg")"
        find "$action_root" -maxdepth 4 \( -name node_modules -o -name .git \) -prune -o -type f \( -name action.yml -o -name action.yaml \) -print 2>/dev/null | while IFS= read -r action_manifest; do
          action_manifest_dir="${action_manifest%/*}"
          sed -n 's/^[[:space:]]*\(main\|pre\|post\):[[:space:]]*//p' "$action_manifest" | sed "s/[[:space:]]*#.*//; s/^['\"]//; s/['\"][[:space:]]*\$//" | while IFS= read -r action_entry; do
            if [ "$(realpath -m "$action_manifest_dir/$action_entry")" = "$action_script" ]; then
              action_subpath="${action_manifest_dir#"$action_root"}"
              printf '%s\n' "${action_subpath#/}"
            fi
          done
        done | head -n 1
        return 0
        ;;
    esac
  done
}
resolve_github_composite_name() {
  # steps inside composite actions have the composite's directory as GITHUB_ACTION_PATH
  [ -n "${GITHUB_ACTION_PATH:-}" ] && [ -d "$GITHUB_ACTION_PATH" ] || return 0
  composite_dir="${GITHUB_ACTION_PATH%/}"
  case "$composite_dir" in
    "${GITHUB_WORKSPACE:-/nonexistent}") printf './' ;;
    "${GITHUB_WORKSPACE:-/nonexistent}"/*) printf './%s' "${composite_dir#"$GITHUB_WORKSPACE"/}" ;;
    */_actions/*/*/*)
      composite_path="${composite_dir#*/_actions/}"
      composite_name="${composite_path%%/*}"
      composite_path="${composite_path#*/}"
      composite_name="$composite_name/${composite_path%%/*}"
      composite_path="${composite_path#*/}"
      case "$composite_path" in */*) composite_name="$composite_name/${composite_path#*/}" ;; *) ;; esac
      printf '%s' "$composite_name"
      ;;
    *) ;;
  esac
}
resolve_github_action_name() {
  action_name="$GITHUB_ACTION_REPOSITORY"
  if [ -n "${GITHUB_ACTION_PATH:-}" ] && [ -n "${GITHUB_ACTION_REPOSITORY:-}" ] && [ -n "${GITHUB_ACTION_REF:-}" ]; then
    action_path_prefix="/_actions/$GITHUB_ACTION_REPOSITORY/$GITHUB_ACTION_REF/"
    case "$GITHUB_ACTION_PATH" in
      *"$action_path_prefix"*)
        action_path="${GITHUB_ACTION_PATH#*"$action_path_prefix"}"
        [ -z "$action_path" ] || action_name="$action_name/$action_path"
        ;;
    esac
  fi
  action_subpath="$(resolve_github_action_subpath "$@")"
  [ -z "$action_subpath" ] || action_name="$GITHUB_ACTION_REPOSITORY/$action_subpath"
  printf '%s' "$action_name"
}
record_github_logs() {
  commands_mute_token_file="$(mktemp -u)"
  while IFS=$'\n' read -r line; do
    printf '%s\n' "$line"
    if [ -r "$commands_mute_token_file" ]; then
      if [ "$line" = ::"$(cat "$commands_mute_token_file")":: ]; then
        rm "$commands_mute_token_file"
      fi
      continue
    fi
    case "$line" in
      ::stop-commands::*)
        echo "${line#::stop-commands::}" >"$commands_mute_token_file"
        continue
        ;;
      ::endgroup::) continue ;;
      ::group*) continue ;;
      ::save-state' 'name=*::*)
        line="${line#::save-state name=}"
        otel_span_attribute_typed "$span_handle" string github.actions.step.state.after."$(variable_name_2_attribute_key "${line%%::*}")"="${line#*::}"
        continue
        ;;
      ::set-output' 'name=*::*)
        line="${line#::set-output name=}"
        otel_span_attribute_typed "$span_handle" string github.actions.step.output."$(variable_name_2_attribute_key "${line%%::*}")"="${line#*::}"
        continue
        ;;
      ::add-mask::)
        # in theory we should adjust the collector config and restart
        # in reality, the first commands using the unsmasked value (including the echo writing it) are already out ...
        continue
        ;;
      ::*::*)
        line="${line#::}"
        severity="${line%%::*}"
        severity="${severity%% *}"
        line="${line#*::}"
        ;;
      \[command]*)
        severity=trace
        line="${line#[command]}"
        ;;
      *) continue ;;
    esac
    case "$severity" in
      trace) severity=1 ;;
      debug) severity=5 ;;
      notice) severity=9 ;;
      warning) severity=13 ;;
      error) severity=17 ;;
      *) continue ;;
    esac
    _otel_log_record "${TRACEPARENT:-}" "${B3:-}" auto "$severity" "$line"
  done
}

. otelapi.sh
# shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
_otel_resource_attributes_process() {
  :
}
# shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
_otel_resource_attributes_custom() {
  _otel_resource_attribute string telemetry.sdk.language=github
}
eval "$(cat "$_OTEL_GITHUB_STEP_AGENT_INSTRUMENTATION_FILE" | grep -v '_otel_alias_prepend ')"

log_0_pipe="$(mktemp -u)"
log_1_pipe="$(mktemp -u)"
mkfifo "$log_0_pipe" "$log_1_pipe"

otel_init
time_start="$(date +%s.%N)"
span_handle="$(otel_span_start INTERNAL "${GITHUB_STEP:-$GITHUB_ACTION}")"
otel_span_attribute_typed "$span_handle" string cicd.pipeline.task.name="${GITHUB_STEP:-$GITHUB_ACTION}"
otel_span_attribute_typed "$span_handle" string github.actions.type=step
otel_span_attribute_typed "$span_handle" string github.actions.step.name="${GITHUB_STEP:-$GITHUB_ACTION}"
printenv -0 | tr '\n' ' ' | tr '\0' '\n' | cut -d '=' -f 1 | grep '^INPUT_' | while read -r key; do otel_span_attribute_typed "$span_handle" string github.actions.step.input."$(variable_name_2_attribute_key "${key#INPUT_}")"="$(variable_name_2_attribute_value "$key")"; done
printenv -0 | tr '\n' ' ' | tr '\0' '\n' | cut -d '=' -f 1 | grep '^STATE_' | while read -r key; do otel_span_attribute_typed "$span_handle" string github.actions.step.state.before."$(variable_name_2_attribute_key "${key#STATE_}")"="$(variable_name_2_attribute_value "$key")"; done
printenv -0 | tr '\n' ' ' | tr '\0' '\n' | cut -d '=' -f 1 | grep '^STATE_' | while read -r key; do otel_span_attribute_typed "$span_handle" string github.actions.step.state.after."$(variable_name_2_attribute_key "${key#STATE_}")"="$(variable_name_2_attribute_value "$key")"; done
[ -z "${GITHUB_ACTION_PATH:-}" ] || ! [ -d "$GITHUB_ACTION_PATH" ] || _OTEL_GITHUB_STEP_ACTION_TYPE=composite/"$_OTEL_GITHUB_STEP_ACTION_TYPE"
github_action_name="$(resolve_github_action_name "$@")"
github_composite_name="$(resolve_github_composite_name)"
otel_span_attribute_typed "$span_handle" string github.actions.action.type="$_OTEL_GITHUB_STEP_ACTION_TYPE"
otel_span_attribute_typed "$span_handle" string github.actions.action.name="$github_action_name"
otel_span_attribute_typed "$span_handle" string github.actions.action.ref="$GITHUB_ACTION_REF"
[ -z "$github_composite_name" ] || otel_span_attribute_typed "$span_handle" string github.actions.action.parent.name="$github_composite_name"
[ -z "${_OTEL_GITHUB_STEP_ACTION_PHASE:-}" ] || otel_span_attribute_typed "$span_handle" string github.actions.action.phase="$_OTEL_GITHUB_STEP_ACTION_PHASE"
case "${_OTEL_GITHUB_STEP_ACTION_TYPE##*/}" in
  javascript | docker)
    if [ -n "$github_action_name" ]; then otel_span_name "$span_handle" "$github_action_name"
    else case "${GITHUB_STEP:-$GITHUB_ACTION}" in __self | __self_[0-9]*) otel_span_name "$span_handle" self ;; *) ;; esac
    fi
    ;;
  shell) otel_span_name "$span_handle" run;;
  *) ;;
esac
otel_span_activate "$span_handle"

record_github_logs <"$log_1_pipe" &
record_github_logs_pid="$!"
cat <"$log_0_pipe" >"$log_1_pipe" &
redirect_github_logs_pid="$!"
exit_code=0
if [ "${OTEL_GITHUB_INJECT_STEP:-TRUE}" = TRUE ]; then
  otel_observe "$_OTEL_GITHUB_STEP_AGENT_INJECTION_FUNCTION" "$@" 1>>"$log_0_pipe" 2>>"$log_0_pipe" || exit_code="$?"
else
  "$@" 1>>"$log_0_pipe" 2>>"$log_0_pipe" || exit_code="$?"
fi

otel_span_deactivate "$span_handle"
! [ -r "$GITHUB_STATE" ] || cat "$GITHUB_STATE" | github_properties_to_kvps | while read -r kvp; do otel_span_attribute_typed "$span_handle" string github.actions.step.state.after."$(variable_name_2_attribute_key "${kvp%%=*}")"="${kvp#*=}"; done
! [ -r "$GITHUB_OUTPUT" ] || cat "$GITHUB_OUTPUT" | github_properties_to_kvps | while read -r kvp; do otel_span_attribute_typed "$span_handle" string github.actions.step.output."$(variable_name_2_attribute_key "${kvp%%=*}")"="${kvp#*=}"; done
if [ "$exit_code" != 0 ]; then
  _otel_log_record "${TRACEPARENT:-}" "${B3:-}" auto 17 "Process completed with exit code $exit_code."
  conclusion=failure
else
  conclusion=success
fi
otel_span_attribute_typed "$span_handle" string cicd.pipeline.task.run.result="$conclusion"
otel_span_attribute_typed "$span_handle" string github.actions.conclusion="$conclusion"
if [ "$conclusion" = failure ]; then
  otel_span_error "$span_handle"
  touch /tmp/opentelemetry_shell.github.error
fi
otel_span_end "$span_handle"
time_end="$(date +%s.%N)"

counter_handle="$(otel_counter_create counter github.actions.steps 1 'Number of step runs')"
observation_handle="$(otel_observation_create 1)"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="/refs/heads/$GITHUB_REF_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$GITHUB_REF_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="${GITHUB_STEP:-$GITHUB_ACTION}"
otel_observation_attribute_typed "$observation_handle" string github.actions.step.conclusion="$conclusion"
otel_counter_observe "$counter_handle" "$observation_handle"

counter_handle="$(otel_counter_create counter github.actions.steps.duration s 'Duration of step runs')"
observation_handle="$(otel_observation_create "$(python3 -c "print(str($time_end - $time_start))")")"
otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="/refs/heads/$GITHUB_REF_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$GITHUB_REF_NAME"
otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="${GITHUB_STEP:-$GITHUB_ACTION}"
otel_observation_attribute_typed "$observation_handle" string github.actions.step.conclusion="$conclusion"
otel_counter_observe "$counter_handle" "$observation_handle"

if [ -n "${GITHUB_ACTION_REPOSITORY:-}" ]; then
  counter_handle="$(otel_counter_create counter github.actions.actions 1 'Number of action runs')"
  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="/refs/heads/$GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="${GITHUB_STEP:-$GITHUB_ACTION}"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.name="$github_action_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.ref="$GITHUB_ACTION_REF"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.conclusion="$conclusion"
  otel_counter_observe "$counter_handle" "$observation_handle"

  counter_handle="$(otel_counter_create counter github.actions.actions.duration s 'Duration of action runs')"
  observation_handle="$(otel_observation_create "$(python3 -c "print(str($time_end - $time_start))")")"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="/refs/heads/$GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
  otel_observation_attribute_typed "$observation_handle" string github.actions.step.name="${GITHUB_STEP:-$GITHUB_ACTION}"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.name="$github_action_name"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.ref="$GITHUB_ACTION_REF"
  otel_observation_attribute_typed "$observation_handle" string github.actions.action.conclusion="$conclusion"
  otel_counter_observe "$counter_handle" "$observation_handle"
fi

if _otel_is_stream_open "$redirect_github_logs_pid" 0; then
  sleep 3
  kill -9 "$redirect_github_logs_pid" &>/dev/null || true
fi
wait "$record_github_logs_pid"
rm "$log_0_pipe" "$log_1_pipe"

otel_shutdown
echo "$_OTEL_GITHUB_STEP_ACTION_TYPE" "$github_action_name" >>/tmp/opentelemetry_shell.github.step.log

if [ "$exit_code" = 0 ] && { [ "${GITHUB_ACTION_REPOSITORY:-}" = github/gh-aw ] || [ "${GITHUB_ACTION_REPOSITORY:-}" = github/gh-aw-actions ]; } && [ "${GITHUB_STEP:-$GITHUB_ACTION}" = setup ] && [ -d "${INPUT_DESTINATION:-}" ]; then
  find "${INPUT_DESTINATION}" -name "*.sh" 2>/dev/null | while IFS= read -r script_file; do
    sed -i 's~#!/bin/sh~#!/bin/sh\n. otel.sh~g' "$script_file" 2>/dev/null || true
    sed -i 's~#!/bin/bash~#!/bin/bash\n. otel.sh~g' "$script_file" 2>/dev/null || true
  done || true
  [ -n "${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-}" ] || echo OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT=span_and_event >>"$GITHUB_ENV"
  echo "::debug::Instrumented agentic workflows"
fi

exit "$exit_code"
