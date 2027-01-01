#!/bin/bash

# Sets up the job-level instrumentation before the first step of a job.
# It installs the package, starts a local collector that redacts secrets, finds the trace to join, and starts the span
# of the job in the background. It then replaces the executables GitHub uses to run steps (shells, node, docker)
# with small forwarders, so that every following step is decorated and instrumented.

set -e
sudo_e() { sudo --preserve-env="$(compgen -e | paste -sd, -)" "$@"; }
export -f sudo_e
if [ -n "$INPUT_DEBUG" ]; then set -mx; fi
FAST_DEB_INSTALL="${FAST_DEB_INSTALL:-TRUE}"
ASYNC_INIT="${ASYNC_INIT:-TRUE}"
[ -z "$INPUT_DEBUG" ] || ASYNC_INIT=FALSE

if [ "${INPUT_IS_FINALLY_JOB:-${INPUT_ONLY_JOB:-false}}" = true ]; then # the workflow-level instrumentation runs at the end of this job (see finally.sh) and must not see what is changed below
  export INTERNAL_OTEL_FINALLY_JOB_ENVIRONMENT="$(for name in OTEL_RESOURCE_ATTRIBUTES TRACEPARENT TRACESTATE B3 BAGGAGE; do [ -z "${!name+set}" ] || printf 'export %s=%q\n' "$name" "${!name}"; done)"
fi

if [ "${ASYNC_INIT:-FALSE}" = TRUE ]; then
  run() {
    "$@" 2>&1 | { if type perl &>/dev/null; then perl -0777 -pe ''; else cat >/dev/null; fi; } &
  }
else
  run() { "$@"; }
fi

if [ "${OTEL_GITHUB_JOB_SKIP_CONTAINERS:-FALSE}" = TRUE ]; then
  container_marker_file="${OTEL_GITHUB_JOB_CONTAINER_MARKER_FILE:-/.dockerenv}"
  cgroup_file="${OTEL_GITHUB_JOB_CGROUP_FILE:-/proc/1/cgroup}"
  if [ -f "$container_marker_file" ] || { [ -r "$cgroup_file" ] && head -n 10 "$cgroup_file" | grep -qE '(docker|containerd|kubepods|podman|containers)'; }; then
    [ -n "${GITHUB_STATE:-}" ] && echo "disabled=true" >>"$GITHUB_STATE"
    echo "::notice::Skipping job-level instrumentation because this runner appears to be a GitHub ubuntu-slim image with network-constrained startup that can take anywhere between 2 seconds to 15+ minutes and trigger timeouts."
    exit 0
  fi
fi

. ../shared/github.sh

echo "::group::Resolve Job ID, Job name, and Job environment"
OTEL_SHELL_GITHUB_JOB="$GITHUB_JOB"
job_arguments="$(printf '%s' "$INPUT___JOB_MATRIX" | jq -r '. | [.. | scalars] | @tsv' | sed 's/\t/, /g')"
if [ -n "$job_arguments" ]; then OTEL_SHELL_GITHUB_JOB="$OTEL_SHELL_GITHUB_JOB ($job_arguments)"; fi
export OTEL_SHELL_GITHUB_JOB
if [ -n "$INPUT___JOB_ID" ]; then
  export GITHUB_JOB_ID="$INPUT___JOB_ID"
  echo "Resolved GitHub job id to $GITHUB_JOB_ID"
else
  GITHUB_JOB_ID="$(gh_jobs "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" | jq --unbuffered -r '. | .jobs[] | [.id, .name] | @tsv' | sed 's/\t/ /g' | grep " $OTEL_SHELL_GITHUB_JOB"'$' | cut -d ' ' -f 1)"
  if [ "$(printf '%s' "$GITHUB_JOB_ID" | wc -l)" -eq 0 ]; then
    echo "Guessing GitHub job id to be $GITHUB_JOB_ID" >&2
    export GITHUB_JOB_ID
  else
    GITHUB_JOB_ID=""
    echo ::warning ::Could not guess GitHub job id.
  fi
fi
if [ -n "${GITHUB_JOB_ID:-}" ]; then
  environment="$(gh_deployment_environment "$GITHUB_SHA" "$GITHUB_JOB_ID" 2>/dev/null || true)"
  [ -z "$environment" ] || GITHUB_JOB_ENVIRONMENT="$environment"
fi
export GITHUB_JOB_ENVIRONMENT="${GITHUB_JOB_ENVIRONMENT:-}"
echo "::endgroup::"

echo "::group::Validate Configuration"
export OTEL_SERVICE_NAME="${OTEL_SERVICE_NAME:-"$(echo "$GITHUB_REPOSITORY" | cut -d / -f 2-) CI"}"
export OTEL_SEMCONV_STABILITY_OPT_IN="${OTEL_SEMCONV_STABILITY_OPT_IN:-http,database,messaging}"
case "${INPUT_TRACE_DETAIL_LEVEL:-medium}" in
  low) # only job spans + step spans
    export OTEL_GITHUB_INJECT_STEP="${OTEL_GITHUB_INJECT_STEP:-FALSE}"
    export OTEL_SHELL_CONFIG_MUTE_INTERNALS="${OTEL_SHELL_CONFIG_MUTE_INTERNALS:-TRUE}"
    export OTEL_SHELL_CONFIG_MUTE_BUILTINS="${OTEL_SHELL_CONFIG_MUTE_BUILTINS:-TRUE}"
    export OTEL_SHELL_CONFIG_INJECT_DEEP="${OTEL_SHELL_CONFIG_INJECT_DEEP:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_STDERR="${OTEL_SHELL_CONFIG_OBSERVE_STDERR:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_PIPES="${OTEL_SHELL_CONFIG_OBSERVE_PIPES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES="${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SIGNALS="${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-FALSE}"
    export COPILOT_OTEL_ENABLED="${COPILOT_OTEL_ENABLED:-false}"
    export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-no_content}"
    ;;
  medium) # only job spans + step spans + outgoing client/consumer spans
    export OTEL_GITHUB_INJECT_STEP="${OTEL_GITHUB_INJECT_STEP:-TRUE}"
    export OTEL_SHELL_CONFIG_MUTE_INTERNALS="${OTEL_SHELL_CONFIG_MUTE_INTERNALS:-TRUE}"
    export OTEL_SHELL_CONFIG_MUTE_BUILTINS="${OTEL_SHELL_CONFIG_MUTE_BUILTINS:-TRUE}"
    export OTEL_SHELL_CONFIG_INJECT_DEEP="${OTEL_SHELL_CONFIG_INJECT_DEEP:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_STDERR="${OTEL_SHELL_CONFIG_OBSERVE_STDERR:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_PIPES="${OTEL_SHELL_CONFIG_OBSERVE_PIPES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES="${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SIGNALS="${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-FALSE}"
    export COPILOT_OTEL_ENABLED="${COPILOT_OTEL_ENABLED:-true}"
    export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-span_only}"
    ;;
  high) # full process tree as spans + their stderr as logs
    export OTEL_GITHUB_INJECT_STEP="${OTEL_GITHUB_INJECT_STEP:-TRUE}"
    export OTEL_SHELL_CONFIG_MUTE_INTERNALS="${OTEL_SHELL_CONFIG_MUTE_INTERNALS:-FALSE}"
    export OTEL_SHELL_CONFIG_MUTE_BUILTINS="${OTEL_SHELL_CONFIG_MUTE_BUILTINS:-TRUE}"
    export OTEL_SHELL_CONFIG_INJECT_DEEP="${OTEL_SHELL_CONFIG_INJECT_DEEP:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_STDERR="${OTEL_SHELL_CONFIG_OBSERVE_STDERR:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_PIPES="${OTEL_SHELL_CONFIG_OBSERVE_PIPES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES="${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-FALSE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SIGNALS="${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-FALSE}"
    export COPILOT_OTEL_ENABLED="${COPILOT_OTEL_ENABLED:-true}"
    export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-span_and_event}"
    ;;
  max) # yolo
    export OTEL_GITHUB_INJECT_STEP="${OTEL_GITHUB_INJECT_STEP:-TRUE}"
    export OTEL_SHELL_CONFIG_MUTE_INTERNALS="${OTEL_SHELL_CONFIG_MUTE_INTERNALS:-FALSE}"
    export OTEL_SHELL_CONFIG_MUTE_BUILTINS="${OTEL_SHELL_CONFIG_MUTE_BUILTINS:-TRUE}"
    export OTEL_SHELL_CONFIG_INJECT_DEEP="${OTEL_SHELL_CONFIG_INJECT_DEEP:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_STDERR="${OTEL_SHELL_CONFIG_OBSERVE_STDERR:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_PIPES="${OTEL_SHELL_CONFIG_OBSERVE_PIPES:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES="${OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES:-TRUE}"
    export OTEL_SHELL_CONFIG_OBSERVE_SIGNALS="${OTEL_SHELL_CONFIG_OBSERVE_SIGNALS:-TRUE}"
    export COPILOT_OTEL_ENABLED="${COPILOT_OTEL_ENABLED:-true}"
    export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="${OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT:-span_and_event}"
    ;;
  *) echo "::error::Unsupported trace detail level: $INPUT_TRACE_DETAIL_LEVEL" && exit 1 ;;
esac
. ../shared/config_validation.sh
[ -n "${INPUT_SECRETS_TO_REDACT//[[:space:]]/}" ] || export INPUT_SECRETS_TO_REDACT='[]'
if ! jq . <<<"$INPUT_SECRETS_TO_REDACT" 1>/dev/null 2>/dev/null; then
  export INPUT_SECRETS_TO_REDACT="$(printf '%s' "$INPUT_SECRETS_TO_REDACT" | (grep -v '^$' || true) | jq -R | jq -s)"
fi
# the credentials for the actions results service are exported to all following steps (see shared/github.sh), they must never show up anywhere
if [ -n "${OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN:-}" ]; then
  # masked directly, the masks below are escaped for patterns (tokens contain dots), which the runner would not recognize in logs
  (set +x && echo "::add-mask::$OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN")
  export INPUT_SECRETS_TO_REDACT="$(printf '%s' "$INPUT_SECRETS_TO_REDACT" | jq --arg token "$OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN" 'if type == "array" then . + [$token] else . + { actions_results_token: $token } end')"
fi
echo "::endgroup::"

echo "::group::Ensuring rate limit"
gh_ensure_min_rate_limit_remaining 0.05
echo "::endgroup::"

if [ "${OTEL_LOGS_EXPORTER:-otlp}" = deferred ]; then
  export OTEL_LOGS_EXPORTER=otlp
  export OTEL_EXPORTER_OTLP_LOGS_ENDPOINT=http://localhost:4320/v1/logs
  deferred=true
fi
if [ "${OTEL_METRICS_EXPORTER:-otlp}" = deferred ]; then
  export OTEL_METRICS_EXPORTER=otlp
  export OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://localhost:4320/v1/metrics
  deferred=true
fi
if [ "${OTEL_TRACES_EXPORTER:-otlp}" = deferred ]; then
  export OTEL_TRACES_EXPORTER=otlp
  export OTEL_EXPORTER_OTLP_TRACES_ENDPOINT=http://localhost:4320/v1/traces
  deferred=true
fi
if [ "$deferred" = true ]; then
  echo "::group::Setup Deferred Export"
  export INTERNAL_OTEL_DEFERRED_EXPORT_DIR="$(TMPDIR="$(pwd)" mktemp -d)"
  (nohup node -e "
    let counter = 0;
    require('http').createServer(function (req, res) {
      let filename = '$INTERNAL_OTEL_DEFERRED_EXPORT_DIR' + '/' + counter++ + '.' + req.url.split('/').pop();
      require('fs').appendFileSync(filename, req.headers['content-type'] + '\n' + (req.headers['content-encoding'] || '') + '\n');
      req.on('data', (chunk) => { require('fs').appendFileSync(filename, chunk); });
      req.on('end', () => { res.writeHead(200); res.end(); });
    }).listen(4320);
  " 1>/dev/null 2>/dev/null &)
  echo "::endgroup::"
fi

echo "::group::Setup SDK Output Redirect"
tmp_dir="$(mktemp -d)"
chmod 777 "$tmp_dir"
echo otel_shell_sdk_output_redirect="${OTEL_SHELL_SDK_OUTPUT_REDIRECT:-/dev/null}" >>"$GITHUB_STATE"
export OTEL_SHELL_SDK_OUTPUT_REDIRECT="$(mktemp -u -p "$tmp_dir")"
mkfifo "$OTEL_SHELL_SDK_OUTPUT_REDIRECT"
chmod 777 "$OTEL_SHELL_SDK_OUTPUT_REDIRECT"
log_file="$(mktemp -u -p "$tmp_dir")"
echo "log_file=$log_file" >>"$GITHUB_STATE"
(while true; do cat "$OTEL_SHELL_SDK_OUTPUT_REDIRECT"; done >>"$log_file" 2>/dev/null &)
echo "::endgroup::"

echo "::group::Install Dependencies"
. ../shared/github.sh
. ../shared/id_printer.sh
export GITHUB_ACTION_REPOSITORY="${GITHUB_ACTION_REPOSITORY:-"$GITHUB_REPOSITORY"}"
action_tag_name="$(echo "$GITHUB_ACTION_REF" | cut -sd @ -f 2-)"
if [ -z "$action_tag_name" ]; then action_tag_name="v$(cat ../../../VERSION)"; fi
if [ "$INPUT_CACHE" = "true" ]; then
  echo "::debug::Resolving cache ..."
  export INSTRUMENTATION_CACHE_KEY="${GITHUB_ACTION_REPOSITORY} ${action_tag_name} instrumentation $GITHUB_WORKFLOW $GITHUB_JOB"
  cache_restore "$INSTRUMENTATION_CACHE_KEY" || true
  cache_key="${GITHUB_ACTION_REPOSITORY} ${action_tag_name} dependencies $({
    cat /etc/os-release
    arch
    python3 --version || true
    printenv | grep -E '^OTEL_SHELL_CONFIG_INSTALL_' || true
  } | md5sum | cut -d ' ' -f 1)"
  if [ "$GITHUB_ACTION_REPOSITORY" = "$GITHUB_REPOSITORY" ] && [ -f "$GITHUB_WORKSPACE"/package.deb ]; then cache_key="$cache_key local"; fi
  if cache_restore "$cache_key"; then
    echo "cache_restored=true" >>"$GITHUB_OUTPUT"
    echo "cache_restored=true" >>"$GITHUB_STATE" # outputs of the pre step are not readable by later steps, nop.js emits the state again from the main step
  else
    echo "cache_restored=false" >>"$GITHUB_OUTPUT"
    echo "cache_restored=false" >>"$GITHUB_STATE"
  fi
  [ "$(sudo find /var/cache/opentelemetry_shell/packages/ -name '*.deb' 2>/dev/null | wc -l)" -gt 0 ] || write_back_cache=TRUE
  # hand the restored wheelhouse to the debian postinst so its pip installs can resolve fully offline (it falls back to the network on its own if the wheelhouse is incomplete)
  if [ -n "$(sudo find /var/cache/opentelemetry_shell/wheels -maxdepth 1 -name '*.whl' 2>/dev/null | head -n 1)" ]; then export OTEL_SHELL_CONFIG_INSTALL_PIP_FIND_LINKS=/var/cache/opentelemetry_shell/wheels; fi
  [ ! -f /etc/apt/apt.conf.d/docker-clean ] || sudo mv /etc/apt/apt.conf.d/docker-clean /etc/apt/apt.conf.d/docker-clean.disabled
fi
install_deb() { sudo_e -H apt-get -o Dpkg::Options::=--force-unsafe-io "$@" || { sudo apt-get update && sudo_e -H apt-get -o Dpkg::Options::=--force-unsafe-io "$@"; }; } # runners are ephemeral, dpkg does not need to fsync every unpacked file
deb_file="$(sudo find /var/cache/opentelemetry_shell/packages/ -maxdepth 1 -name 'opentelemetry-shell_*.deb' 2>/dev/null | sort -V | tail -n 1)"
if [ "$INPUT_CACHE" = "true" ] && [ -z "$deb_file" ]; then write_back_cache=TRUE; fi
if ! type otel.sh && [ -n "$deb_file" ] && [ -r "$deb_file" ]; then
  echo "::debug::Cached debian file found ..."
  if [ "${FAST_DEB_INSTALL:-FALSE}" = TRUE ]; then # lets assume exactly one postinst script, no triggers
    echo "::debug::Attempting fast install ..."
    control_dir="$(mktemp -d)"
    dpkg-deb --control "$deb_file" "$control_dir"
    if cat "$control_dir"/control | grep -E '^Pre-Depends:|^Depends:' | cut -d ':' -f 2- | tr ',' '\n' | grep -v '|' | tr -d ' ' | cut -d '(' -f 1 | xargs -I '{}' bash -c 'type {} 1> /dev/null 2> /dev/null || dpkg -l {} 2> /dev/null | grep -q "^ii"'; then
      if [ "${FAST_DEB_INSTALL_PRESERVE_ACL:-TRUE}" = TRUE ]; then
        echo "::debug::Fast install tediously to preserve ACL ..."
        extract_dir="$(mktemp -d)"
        sudo dpkg-deb --extract "$deb_file" "$extract_dir"
        tar -C "$extract_dir" -cf - . | sudo tar -C / -xf - --no-overwrite-dir
        sudo rm -rf "$extract_dir"
        run eval sudo_e -H "$control_dir"/postinst configure '&&' rm -rf "$control_dir"
      else
        echo "::debug::Fast install ..."
        sudo dpkg-deb --extract "$deb_file" / && run eval sudo_e -H "$control_dir"/postinst configure '&&' rm -rf "$control_dir"
      fi
      export OTEL_SHELL_PACKAGE_VERSION_CACHE_opentelemetry_shell="$(cat ../../../VERSION)"
    else
      echo "::debug::Slow install ..."
      rm -rf "$control_dir"
      install_deb install -y "$deb_file"
    fi
  else
    echo "::debug::Slow install ..."
    install_deb install -y "$deb_file"
  fi
fi
bash -e -o pipefail ../shared/install.sh perl curl wget jq sed unzip parallel 'node;nodejs' npm 'gcc;build-essential'
if ! type otelcol-contrib; then
  if ! [ -r /var/cache/opentelemetry_shell/packages/otelcol-contrib.deb ]; then
    sudo mkdir -p /var/cache/opentelemetry_shell/packages
    GITHUB_REPOSITORY=open-telemetry/opentelemetry-collector-releases gh_release v"$(cat Dockerfile | grep '^FROM ' | cut -d ' ' -f 2- | cut -d : -f 2)" | jq '.assets[] | select(.name | endswith(".deb")) | [ .name, .url ] | @tsv' -r | grep contrib | grep linux | grep "$(arch | sed 's/x86_64/amd64/g' | sed 's/aarch64/arm64/g' | sed 's/le$/el/g')" | head -n 1 | cut -d $'\t' -f 2 |
      xargs -I '{}' wget -q --header "Authorization: Bearer $INPUT_GITHUB_TOKEN" --header "Accept: application/octet-stream" '{}' -O - | sudo tee /var/cache/opentelemetry_shell/packages/otelcol-contrib.deb >/dev/null
  fi
  if [ "${FAST_DEB_INSTALL:-FALSE}" = TRUE ]; then # lets assume no install scripts or dependencies or triggers
    extract_dir="$(mktemp -d)"
    run eval dpkg-deb --extract /var/cache/opentelemetry_shell/packages/otelcol-contrib.deb "$extract_dir" '&&' sudo mv "$extract_dir"/usr/bin/otelcol-contrib /usr/bin '&&' rm -rf "$extract_dir"
  else
    run eval install_deb install -y /var/cache/opentelemetry_shell/packages/otelcol-contrib.deb '&&' '(' sudo systemctl stop otelcol-contrib.service '&&' sudo systemctl disable otelcol-contrib.service '||' true ')'
  fi
fi
if [ "${write_back_cache:-FALSE}" = TRUE ] && [ -n "${cache_key:-}" ]; then
  run cache_save_privileged "$cache_key" '/var/cache/apt/archives/*.deb' '/var/cache/opentelemetry_shell/packages/*.deb' /root/.cache/pip /root/.cache/uv '/var/cache/opentelemetry_shell/wheels/*.whl' || echo "::debug::Dependency cache save was unavailable."
fi
echo "::endgroup::"

echo "::group::Build Collector Configuration and Reconfigure"
backup_otel_exporter_otlp_traces_endpoint="${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT:-${OTEL_EXPORTER_OTLP_ENDPOINT:-}}"
export INTERNAL_OTEL_TRACE_LINK_ENDPOINT="$backup_otel_exporter_otlp_traces_endpoint" # everything below points at the local collector
case "${OTEL_LOGS_EXPORTER:-otlp}" in
  otlp) if [ "${OTEL_EXPORTER_OTLP_LOGS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/protobuf ] || [ "${OTEL_EXPORTER_OTLP_LOGS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ]; then collector_logs_exporter=otlp_http/logs; else collector_logs_exporter=otlp/logs; fi ;;
  console) collector_logs_exporter=debug ;;
  none) collector_logs_exporter=nop ;;
  *) echo ::error::Unsupported logs exporter: "${OTEL_LOGS_EXPORTER:-otlp}" && exit 1 ;;
esac
case "${OTEL_METRICS_EXPORTER:-otlp}" in
  otlp) if [ "${OTEL_EXPORTER_OTLP_METRICS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/protobuf ] || [ "${OTEL_EXPORTER_OTLP_METRICS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ]; then collector_metrics_exporter=otlp_http/metrics; else collector_metrics_exporter=otlp/metrics; fi ;;
  console) collector_metrics_exporter=debug ;;
  none) collector_metrics_exporter=nop ;;
  *) echo ::error::Unsupported metrics exporter: "${OTEL_METRICS_EXPORTER:-otlp}" && exit 1 ;;
esac
case "${OTEL_TRACES_EXPORTER:-otlp}" in
  otlp) if [ "${OTEL_EXPORTER_OTLP_TRACES_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/protobuf ] || [ "${OTEL_EXPORTER_OTLP_TRACES_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ]; then collector_traces_exporter=otlp_http/traces; else collector_traces_exporter=otlp/traces; fi ;;
  console) collector_traces_exporter=debug ;;
  none) collector_traces_exporter=nop ;;
  *) echo ::error::Unsupported traces exporter: "${OTEL_TRACES_EXPORTER:-otlp}" && exit 1 ;;
esac
(set +x && printf '%s' "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_LOGS_HEADERS","$OTEL_EXPORTER_OTLP_METRICS_HEADERS","$OTEL_EXPORTER_OTLP_TRACES_HEADERS" | tr ',' '\n' | (grep -v '^$' || true) | cut -d = -f 2- | xargs -d '\n' -I '{}' echo '::add-mask::{}' >&2)
(set +x && printf '%s' "$INPUT_SECRETS_TO_REDACT" | jq -r '. | to_entries[].value' | sed 's/[.[\(*^$+?{|]/\\\\&/g' | (grep -v '^$' || true) | xargs -d '\n' -I '{}' echo '::add-mask::{}' >&2)
mask_patterns="$(printf '%s' "$INPUT_SECRETS_TO_REDACT" | jq -r '. | to_entries[].value' | sed 's/[.[\(*^$+?{|]/\\\\&/g' | (grep -v '^$' || true) | sed 's/"/\\"/g')"
# the queue is sized in items because requests waiting for their batch count against it, many small ones would exhaust a queue sized in requests
collector_sending_queue="{ sizer: items, queue_size: 1000000, batch: { min_size: 8192, flush_timeout: $([ "${deferred:-false}" = true ] && echo $((60 * 60 * 1)) || echo 10)s } }"
cat >collector.yml <<EOF
receivers:
  otlp:
    protocols:
      http:
        endpoint: localhost:4318
processors:
  transform:
    error_mode: ignore
    log_statements:
      - replace_all_patterns(log.attributes, "value", "(?i)bearer [A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(log.attributes, "value", "jwt=[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(log.attributes, "value", "github_pat_[a-zA-Z0-9]{22}_[a-zA-Z0-9]{59}", "***")
      - replace_all_patterns(log.attributes, "value", "ghp_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(log.attributes, "value", "ghs_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(log.attributes, "value", "ghs_[0-9]+_[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+", "***")
      - replace_all_patterns(log.attributes, "value", "gho_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(log.attributes, "value", "ghu_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(log.attributes, "value", "ghr_[a-zA-Z0-9]{36}", "***")
$(printf '%s' "$mask_patterns" | xargs -d '\n' -I '{}' printf '%s\n' '      - replace_all_patterns(log.attributes, "value", "{}", "***")')
      - replace_pattern(log.body, "(?i)bearer [A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_pattern(log.body, "jwt=[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_pattern(log.body, "github_pat_[a-zA-Z0-9]{22}_[a-zA-Z0-9]{59}", "***")
      - replace_pattern(log.body, "ghp_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(log.body, "ghs_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(log.body, "ghs_[0-9]+_[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+", "***")
      - replace_pattern(log.body, "gho_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(log.body, "ghu_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(log.body, "ghr_[a-zA-Z0-9]{36}", "***")
$(printf '%s' "$mask_patterns" | xargs -d '\n' -I '{}' printf '%s\n' '      - replace_pattern(log.body, "{}", "***")')
    metric_statements:
      - replace_all_patterns(datapoint.attributes, "value", "(?i)bearer [A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "jwt=[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "github_pat_[a-zA-Z0-9]{22}_[a-zA-Z0-9]{59}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "ghp_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "ghs_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "ghs_[0-9]+_[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+", "***")
      - replace_all_patterns(datapoint.attributes, "value", "gho_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "ghu_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(datapoint.attributes, "value", "ghr_[a-zA-Z0-9]{36}", "***")
$(printf '%s' "$mask_patterns" | xargs -d '\n' -I '{}' printf '%s\n' '      - replace_all_patterns(datapoint.attributes, "value", "{}", "***")')
    trace_statements:
      - replace_all_patterns(span.attributes, "value", "(?i)bearer [A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(span.attributes, "value", "jwt=[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_all_patterns(span.attributes, "value", "github_pat_[a-zA-Z0-9]{22}_[a-zA-Z0-9]{59}", "***")
      - replace_all_patterns(span.attributes, "value", "ghp_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(span.attributes, "value", "ghs_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(span.attributes, "value", "ghs_[0-9]+_[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+", "***")
      - replace_all_patterns(span.attributes, "value", "gho_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(span.attributes, "value", "ghu_[a-zA-Z0-9]{36}", "***")
      - replace_all_patterns(span.attributes, "value", "ghr_[a-zA-Z0-9]{36}", "***")
$(printf '%s' "$mask_patterns" | xargs -d '\n' -I '{}' printf '%s\n' '      - replace_all_patterns(span.attributes, "value", "{}", "***")')
      - replace_pattern(span.name, "(?i)bearer [A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_pattern(span.name, "jwt=[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}\\\\.[A-Za-z0-9_-]{2,}", "***")
      - replace_pattern(span.name, "github_pat_[a-zA-Z0-9]{22}_[a-zA-Z0-9]{59}", "***")
      - replace_pattern(span.name, "ghp_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(span.name, "ghs_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(span.name, "ghs_[0-9]+_[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+\\\\.[A-Za-z0-9_-]+", "***")
      - replace_pattern(span.name, "gho_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(span.name, "ghu_[a-zA-Z0-9]{36}", "***")
      - replace_pattern(span.name, "ghr_[a-zA-Z0-9]{36}", "***")
$(printf '%s' "$mask_patterns" | xargs -d '\n' -I '{}' printf '%s\n' '      - replace_pattern(span.name, "{}", "***")')
exporters:
  nop:
  debug:
  otlp/logs:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_LOGS_ENDPOINT%/v1/logs}}
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_LOGS_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
  otlp/metrics:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_METRICS_ENDPOINT%/v1/metrics}}
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_METRICS_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
  otlp/traces:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT%/v1/traces}}
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_TRACES_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
  otlp_http/logs:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_LOGS_ENDPOINT%/v1/logs}}
    $([ -z "${OTEL_EXPORTER_OTLP_LOGS_ENDPOINT:-}" ] || echo "logs_endpoint: $OTEL_EXPORTER_OTLP_LOGS_ENDPOINT")
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_LOGS_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
    encoding: $([ "${OTEL_EXPORTER_OTLP_LOGS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ] && echo json || echo proto)
  otlp_http/metrics:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_METRICS_ENDPOINT%/v1/metrics}}
    $([ -z "${OTEL_EXPORTER_OTLP_METRICS_ENDPOINT:-}" ] || echo "metrics_endpoint: $OTEL_EXPORTER_OTLP_METRICS_ENDPOINT")
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_METRICS_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
    encoding: $([ "${OTEL_EXPORTER_OTLP_METRICS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ] && echo json || echo proto)
  otlp_http/traces:
    sending_queue: ${collector_sending_queue}
    endpoint: ${OTEL_EXPORTER_OTLP_ENDPOINT:-${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT%/v1/traces}}
    $([ -z "${OTEL_EXPORTER_OTLP_TRACES_ENDPOINT:-}" ] || echo "traces_endpoint: $OTEL_EXPORTER_OTLP_TRACES_ENDPOINT")
    headers:
$(echo "$OTEL_EXPORTER_OTLP_HEADERS","$OTEL_EXPORTER_OTLP_TRACES_HEADERS" | tr ',' '\n' | grep -v '^$' | sed 's/=/: /' | sed 's/^/      /g')
    encoding: $([ "${OTEL_EXPORTER_OTLP_TRACES_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}}" = http/json ] && echo json || echo proto)
service:
  pipelines:
      logs:
        receivers: [otlp]
        exporters: [${collector_logs_exporter}]
        processors: [transform]
      metrics:
        receivers: [otlp]
        exporters: [${collector_metrics_exporter}]
        processors: [transform]
      traces:
        receivers: [otlp]
        exporters: [${collector_traces_exporter}]
        processors: [transform]
EOF
if type yq; then
  for exporter in $(cat collector.yml | yq '.exporters | keys[]' -r); do
    if [ "$exporter" != "$collector_logs_exporter" ] && [ "$exporter" != "$collector_metrics_exporter" ] && [ "$exporter" != "$collector_traces_exporter" ]; then
      yq -i "del(.exporters.$exporter)" collector.yml
    fi
  done
fi
if [ -n "$INPUT_DEBUG" ]; then cat collector.yml; fi
export OTEL_LOGS_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_LOGS_ENDPOINT=http://localhost:4318/v1/logs
export OTEL_EXPORTER_OTLP_LOGS_PROTOCOL=http/protobuf
export OTEL_METRICS_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://localhost:4318/v1/metrics
export OTEL_EXPORTER_OTLP_METRICS_PROTOCOL=http/protobuf
export OTEL_TRACES_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_TRACES_ENDPOINT=http://localhost:4318/v1/traces
export OTEL_EXPORTER_OTLP_TRACES_PROTOCOL=http/protobuf
export OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318
unset OTEL_EXPORTER_OTLP_HEADERS OTEL_EXPORTER_OTLP_LOGS_HEADERS OTEL_EXPORTER_OTLP_METRICS_HEADERS OTEL_EXPORTER_OTLP_TRACES_HEADERS
echo "::endgroup::"

echo "::group::Instrument shell/javascript/docker actions"
echo "$GITHUB_ACTION" >/tmp/opentelemetry_shell_action_name # to avoid recursions
export GITHUB_ACTION_PATH="$(pwd)"
new_binary_dir="$GITHUB_ACTION_PATH/bin"
relocated_binary_dir="$GITHUB_ACTION_PATH/relocated_bin"
mkdir -p "$new_binary_dir" "$relocated_binary_dir"
echo "$new_binary_dir" >>"$GITHUB_PATH"
if type sh; then run gcc -o "$new_binary_dir"/sh forward.c -DEXECUTABLE="$(which sh)" -DARG1="$GITHUB_ACTION_PATH"/decorate_action_run.sh -DARG2="$(which sh)"; fi
if type ash; then run gcc -o "$new_binary_dir"/ash forward.c -DEXECUTABLE="$(which ash)" -DARG1="$GITHUB_ACTION_PATH"/decorate_action_run.sh -DARG2="$(which ash)"; fi
if type dash; then run gcc -o "$new_binary_dir"/dash forward.c -DEXECUTABLE="$(which dash)" -DARG1="$GITHUB_ACTION_PATH"/decorate_action_run.sh -DARG2="$(which dash)"; fi
if type bash; then run gcc -o "$new_binary_dir"/bash forward.c -DEXECUTABLE="$(which bash)" -DARG1="$GITHUB_ACTION_PATH"/decorate_action_run.sh -DARG2="$(which bash)"; fi
for node_path in $(find -L "$(readlink -f /proc/*/exe | grep '/Runner.Worker$' | rev | cut -d / -f 4- | rev)" -maxdepth 5 -path '*/externals/node*/bin/node' -type f -print0 2>/dev/null | xargs -0 -r readlink -f | sort -u); do
  [ -e "$node_path" ] || continue
  dir_path_new="$relocated_binary_dir"/"$(echo "$node_path" | rev | cut -d / -f 3 | rev)"-"$(echo "$node_path" | md5sum | cut -d ' ' -f 1)"
  mkdir "$dir_path_new"
  node_path_new="$dir_path_new"/node
  mv "$node_path" "$node_path_new"
  run gcc -o "$node_path" forward.c -DEXECUTABLE=/bin/bash -DARG1="$GITHUB_ACTION_PATH"/decorate_action_node.sh -DARG2="$node_path_new" # path is hardcoded in the runners
done
if type docker; then
  docker_path="$(which docker)"
  sudo mv "$docker_path" "$relocated_binary_dir"
  run sudo gcc -o "$docker_path" forward.c -DEXECUTABLE=/bin/bash -DARG1="$GITHUB_ACTION_PATH"/decorate_action_docker.sh -DARG2="$relocated_binary_dir"/docker
fi
echo "::endgroup::"

echo "::group::Calculate Resource Attributes"
pull_request_head_ref="$(jq -r '.pull_request.head.ref // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
pull_request_head_sha="$(jq -r '.pull_request.head.sha // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
if [ -n "$pull_request_head_ref" ]; then
  export OTEL_GITHUB_REF=refs/heads/"$pull_request_head_ref" OTEL_GITHUB_REF_NAME="$pull_request_head_ref"
else
  export OTEL_GITHUB_REF="${GITHUB_REF:-}" OTEL_GITHUB_REF_NAME="${GITHUB_REF_NAME:-}"
fi
job_workflow_ref="${INPUT___JOB_WORKFLOW_REF:-$GITHUB_WORKFLOW_REF}"
job_workflow_sha="${INPUT___JOB_WORKFLOW_SHA:-$GITHUB_WORKFLOW_SHA}"
caller_workflow_ref="$GITHUB_WORKFLOW_REF"
caller_workflow_sha="$GITHUB_WORKFLOW_SHA"
case "$job_workflow_ref" in *@"$GITHUB_REF") job_workflow_ref="${job_workflow_ref%@"$GITHUB_REF"}@$OTEL_GITHUB_REF" ;; esac
case "$caller_workflow_ref" in *@"$GITHUB_REF") caller_workflow_ref="${caller_workflow_ref%@"$GITHUB_REF"}@$OTEL_GITHUB_REF" ;; esac
if [ -n "$pull_request_head_sha" ]; then
  [ "$job_workflow_sha" != "$GITHUB_SHA" ] || job_workflow_sha="$pull_request_head_sha"
  [ "$caller_workflow_sha" != "$GITHUB_SHA" ] || caller_workflow_sha="$pull_request_head_sha"
fi
export OTEL_RESOURCE_ATTRIBUTES=github.repository.id="$GITHUB_REPOSITORY_ID",github.repository.name="${GITHUB_REPOSITORY#*/}",github.repository.owner.id="$GITHUB_REPOSITORY_OWNER_ID",github.repository.owner.name="$GITHUB_REPOSITORY_OWNER",github.actions.workflow.ref="$job_workflow_ref",github.actions.workflow.sha="$job_workflow_sha",github.actions.workflow.name="$GITHUB_WORKFLOW",github.actions.workflow.caller.ref="$caller_workflow_ref",github.actions.workflow.caller.sha="$caller_workflow_sha",github.actions.workflow.caller.name="$GITHUB_WORKFLOW"${OTEL_RESOURCE_ATTRIBUTES:+,$OTEL_RESOURCE_ATTRIBUTES}
[ -z "${INPUT___JOB_WORKFLOW_REPOSITORY:-}" ] || OTEL_RESOURCE_ATTRIBUTES="$OTEL_RESOURCE_ATTRIBUTES,github.actions.workflow.repository=$INPUT___JOB_WORKFLOW_REPOSITORY"
[ -z "${INPUT___JOB_WORKFLOW_FILE_PATH:-}" ] || OTEL_RESOURCE_ATTRIBUTES="$OTEL_RESOURCE_ATTRIBUTES,github.actions.workflow.file_path=$INPUT___JOB_WORKFLOW_FILE_PATH"
export OTEL_RESOURCE_ATTRIBUTES
repo_property_attributes="$(gh_repo_properties 2>/dev/null | jq -r '.[] | select(.value != null and .value != "") | "github.repository.property." + .property_name + "=\"" + .value + "\""' 2>/dev/null | tr '\n' ',' | sed 's/,$//' || true)"
if [ -n "$repo_property_attributes" ]; then
  export OTEL_RESOURCE_ATTRIBUTES="${OTEL_RESOURCE_ATTRIBUTES},${repo_property_attributes}"
fi
wait
[ ! -f /etc/apt/apt.conf.d/docker-clean.disabled ] || sudo mv /etc/apt/apt.conf.d/docker-clean.disabled /etc/apt/apt.conf.d/docker-clean
if [ "${OTEL_PRECOMPUTE_RESOURCE_ATTRIBUTES:-TRUE}" = TRUE ]; then
  resource_attributes_file="$(mktemp)"
  printf 'INIT\nDUMP_RESOURCE_ATTRIBUTES %s\n' "$resource_attributes_file" | /opt/opentelemetry_shell/venv/bin/python /usr/share/opentelemetry_shell/sdk.py shell "$(cat ../../../VERSION)"
  detected_resource_attributes="$(cat "$resource_attributes_file")"
  rm "$resource_attributes_file"
  [ -z "$detected_resource_attributes" ] || export OTEL_RESOURCE_ATTRIBUTES="${detected_resource_attributes}${OTEL_RESOURCE_ATTRIBUTES:+,$OTEL_RESOURCE_ATTRIBUTES}"
  export OTEL_DISABLE_RESOURCE_DETECTION=TRUE
fi
echo "::endgroup::"

echo "::group::Resolve Trace Context"
export OTEL_SHELL_GITHUB_FUNCTIONS="$(readlink -f ../shared/github.sh)"
opentelemetry_root_dir="$(mktemp -d)"
context_cache_key() {
  local key="opentelemetry context $1 $2" id
  shift 2
  for id in "$@"; do key="$key $(printf '%s' "$id" | tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' _ | sed -e 's/^@//' -e 's/\[bot\]$//' -e 's/^copilot-swe-agent$/copilot/')"; done
  printf '%s\n' "$key"
}
resolve_caller_context() {
  unset caller_traceparent caller_tracestate caller_b3 caller_baggage
  local body_path='' actions='' context_comment='' triggering_run_dir='' auto_merge_dir='' cache_keys='' cache_key='' cache_dir='' event_action='' event_number='' event_thing='' event_id=''
  case "$GITHUB_EVENT_NAME" in
    workflow_run)
      # the context in the artifact of the triggering run is the one of its workflow span (see the workflow-level instrumentation), which becomes the parent
      triggering_run_dir="$(mktemp -d)"
      if gh_artifact_download "$(jq -r '.workflow_run.id // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" "" opentelemetry_workflow_run_"$(jq -r '.workflow_run.run_attempt // 1' "$GITHUB_EVENT_PATH" 2>/dev/null || echo 1)" "$triggering_run_dir" 2>/dev/null; then
        caller_traceparent="$(cat "$triggering_run_dir"/workflow.context/traceparent 2>/dev/null || true)"
        caller_tracestate="$(cat "$triggering_run_dir"/workflow.context/tracestate 2>/dev/null || true)"
        caller_b3="$(cat "$triggering_run_dir"/workflow.context/b3 2>/dev/null || true)"
        caller_baggage="$(cat "$triggering_run_dir"/workflow.context/baggage 2>/dev/null || true)"
      fi
      rm -rf "$triggering_run_dir"
      ;;
    push)
      # an instrumented git push in github actions saves its context under the pushed ref and commit, see the git instrumentation
      if [ "$(jq -r '.deleted // false' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" != true ]; then cache_keys="$(context_cache_key content push "$GITHUB_REF" "$GITHUB_SHA")"; fi
      ;;
    check_suite)
      # actions only runs workflows when a check suite of another app completes, which ran for a pushed commit
      cache_keys="$(context_cache_key content push "refs/heads/$(jq -r '.check_suite.head_branch // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" "$(jq -r '.check_suite.head_sha // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)")"
      ;;
    repository_dispatch | workflow_dispatch)
      caller_traceparent="$(jq -r '(.client_payload // .inputs).traceparent // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      caller_tracestate="$(jq -r '(.client_payload // .inputs).tracestate // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      caller_b3="$(jq -r '(.client_payload // .inputs).b3 // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      caller_baggage="$(jq -r '(.client_payload // .inputs).baggage // empty' "$GITHUB_EVENT_PATH" 2>/dev/null | tr -d '\r\n' || true)"
      ;;
    issues)
      body_path=.issue.body actions='opened edited' event_thing=issue
      event_number="$(jq -r '.issue.number // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      ;;
    issue_comment | pull_request_review_comment | commit_comment | discussion_comment) body_path=.comment.body actions='created edited' ;;
    pull_request | pull_request_target)
      body_path=.pull_request.body actions='opened edited' event_thing=pr
      event_number="$(jq -r '.pull_request.number // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      # a synchronize is caused by a push to the head branch, so its context is the one of the pushed head commit (GITHUB_SHA is the merge commit)
      if [ "$(jq -r '.action // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" = synchronize ]; then cache_keys="$(context_cache_key content push "refs/heads/$(jq -r '.pull_request.head.ref // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" "$(jq -r '.pull_request.head.sha // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)")"; fi
      ;;
    pull_request_review) body_path=.review.body actions='submitted edited' ;;
    release)
      body_path=.release.body actions='published created released prereleased edited'
      # whoever publishes a draft does not write its body, so it registers its context for the release, see the gh and node.js instrumentations
      if [[ ' published created released prereleased ' == *" $(jq -r '.action // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true) "* ]]; then
        cache_keys="$(context_cache_key release published "$(jq -r '.release.id // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)")"$'\n'"$(context_cache_key release published "$(jq -r '.release.tag_name // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)")"
      fi
      ;;
    discussion) body_path=.discussion.body actions='created edited' ;;
  esac
  if [ -n "$event_thing" ] && [[ "$event_number" =~ ^[0-9]+$ ]]; then
    event_action="$(jq -r '.action // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
    case "$event_action" in
      assigned | unassigned) event_id="$(jq -r '.assignee.login // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" ;;
      labeled | unlabeled) event_id="$(jq -r '.label.name // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" ;;
      review_requested | review_request_removed) event_id="$(jq -r '.requested_reviewer.login // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)" ;;
      closed | reopened | ready_for_review | converted_to_draft) event_id=- ;;
    esac
    if [ -n "$event_id" ] && [ "$event_id" = - ]; then
      cache_keys="${cache_keys:+$cache_keys$'\n'}$(context_cache_key "$event_thing" "$event_action" "$event_number")"
    elif [ -n "$event_id" ]; then
      cache_keys="${cache_keys:+$cache_keys$'\n'}$(context_cache_key "$event_thing" "$event_action" "$event_number" "$event_id")"
    fi
  fi
  while IFS= read -r cache_key; do
    [[ "$cache_key" == 'opentelemetry context '*[^\ ] ]] || continue
    cache_dir=/tmp/opentelemetry_shell.github.context/"$(printf '%s' "$cache_key" | sha256sum | cut -d ' ' -f 1)"
    sudo rm -rf "$cache_dir" 2>/dev/null || true
    if cache_restore "$cache_key" </dev/null 2>/dev/null; then
      caller_traceparent="$(sudo cat "$cache_dir"/traceparent 2>/dev/null || true)"
      caller_tracestate="$(sudo cat "$cache_dir"/tracestate 2>/dev/null || true)"
      caller_b3="$(sudo cat "$cache_dir"/b3 2>/dev/null || true)"
      caller_baggage="$(sudo cat "$cache_dir"/baggage 2>/dev/null || true)"
    fi
    sudo rm -rf "$cache_dir" 2>/dev/null || true
    sudo rmdir /tmp/opentelemetry_shell.github.context 2>/dev/null || true
    [ -z "${caller_traceparent:-}${caller_b3:-}" ] || break
  done <<<"$cache_keys"
  if [ "$GITHUB_EVENT_NAME" = push ] && [ -n "$cache_keys" ] && [ -z "${caller_traceparent:-}${caller_b3:-}" ] && [[ "$GITHUB_REF" == refs/heads/* ]]; then
    # nobody pushed the commit of an auto-merge, so the context is the one of whatever made the pull request mergeable
    auto_merge_dir="$(mktemp -d)"
    if gh_auto_merge_context "$GITHUB_SHA" "${GITHUB_REF#refs/heads/}" "$auto_merge_dir"; then
      caller_traceparent="$(cat "$auto_merge_dir"/traceparent 2>/dev/null || true)"
      caller_tracestate="$(cat "$auto_merge_dir"/tracestate 2>/dev/null || true)"
      caller_b3="$(cat "$auto_merge_dir"/b3 2>/dev/null || true)"
      caller_baggage="$(cat "$auto_merge_dir"/baggage 2>/dev/null || true)"
    fi
    rm -rf "$auto_merge_dir"
  fi
  if [ -z "${caller_traceparent:-}${caller_b3:-}" ] && [ -n "$body_path" ] && [[ " $actions " == *" $(jq -r '.action // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true) "* ]]; then
    # context comments are only ever appended, so the last one in the body is the most recent one, see the gh and node.js instrumentations
    # this is the last comment rather than the last line, because generated release notes are put after a given body, so there it comes first
    context_comment="$(jq -r "$body_path // empty" "$GITHUB_EVENT_PATH" 2>/dev/null | grep -oE '<!-- (traceparent|tracestate|b3|baggage)=[^>]* -->' | tail -n 1 | tr ' ' '\n' || true)"
    caller_traceparent="$(printf '%s\n' "$context_comment" | sed -n 's/^traceparent=//p' | head -n 1)"
    caller_tracestate="$(printf '%s\n' "$context_comment" | sed -n 's/^tracestate=//p' | head -n 1)"
    caller_b3="$(printf '%s\n' "$context_comment" | sed -n 's/^b3=//p' | head -n 1)"
    caller_baggage="$(printf '%s\n' "$context_comment" | sed -n 's/^baggage=//p' | head -n 1)"
  fi
  # bodies and dispatch payloads can be written by anyone who can comment or dispatch, so only well-formed single-line values are accepted (and the same goes for the cache)
  [[ "${caller_traceparent:-}" =~ ^[0-9a-f]{2}-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$ ]] || unset caller_traceparent caller_tracestate
  [[ "${caller_tracestate:-}" =~ ^[\ -~]{1,512}$ ]] || unset caller_tracestate
  [[ "${caller_b3:-}" =~ ^([0-9a-f]{16}|[0-9a-f]{32})-[0-9a-f]{16}(-[01d](-[0-9a-f]{16})?)?$ ]] || unset caller_b3
  [[ "${caller_baggage:-}" =~ ^[\ -~]{1,8192}$ ]] || unset caller_baggage
  _otel_propagator_enabled tracecontext || unset caller_traceparent caller_tracestate
  _otel_propagator_enabled b3 || unset caller_b3
  _otel_propagator_enabled baggage || unset caller_baggage
}
count=0
# any artifact ends the loop, even one of an older version of this action without a workflow.context, which only leaves the trace disconnected
download_workflow_run_context() {
  gh_artifact_download "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" opentelemetry_workflow_run_"$GITHUB_RUN_ATTEMPT" "$opentelemetry_root_dir"
}
while [ "$count" -lt 60 ] && ! (download_workflow_run_context); do
  if [ "$count" = 1 ] && gh_curl /actions/runs/"$GITHUB_RUN_ID"/artifacts'?per_page=1' --no-fail 2>/dev/null | grep -qF 'Resource not accessible by'; then
    echo "::warning ::Cannot sync trace id via artifacts, the token is missing the 'actions: read' permission. Add it to the permissions of this job."
    break
  fi
  if [ "$count" -gt 0 ]; then sleep $count; fi
  # whatever an unusable download left behind must not end up in the upload
  rm -rf "${opentelemetry_root_dir:?}"/*
  wait # only join within this loop, because we need to make sure everything is installed properly at this point, in most cases, it is unnecessary though and we can join later
  . otelapi.sh
  # the caller context does not change between iterations, so it is resolved (downloaded) at most once per job, not once per lost race
  if [ -z "${caller_context_resolved:-}" ]; then
    resolve_caller_context
    caller_context_resolved=true
  fi
  otel_init
  mkdir -p "$opentelemetry_root_dir"/workflow.context "$opentelemetry_root_dir"/caller.context
  dummy_span_handle="$(TRACEPARENT="${caller_traceparent:-${TRACEPARENT:-}}" TRACESTATE="${caller_tracestate:-${TRACESTATE:-}}" B3="${caller_b3:-${B3:-}}" otel_span_start INTERNAL dummy)"
  otel_span_activate "$dummy_span_handle"
  [ -z "${TRACEPARENT:-}" ] || echo "$TRACEPARENT" >"$opentelemetry_root_dir"/workflow.context/traceparent
  [ -z "${TRACESTATE:-}" ] || echo "$TRACESTATE" >"$opentelemetry_root_dir"/workflow.context/tracestate
  [ -z "${B3:-}" ] || echo "$B3" >"$opentelemetry_root_dir"/workflow.context/b3
  # only the job that wins the race resolves the caller context, so its baggage travels with the workflow context to reach the steps of every job
  [ -z "${caller_baggage:-}" ] || echo "$caller_baggage" >"$opentelemetry_root_dir"/workflow.context/baggage
  otel_span_deactivate "$dummy_span_handle"
  # no baggage here, the workflow-level instrumentation does not use it
  [ -z "${caller_traceparent:-}" ] || echo "$caller_traceparent" >"$opentelemetry_root_dir"/caller.context/traceparent
  [ -z "${caller_tracestate:-}" ] || echo "$caller_tracestate" >"$opentelemetry_root_dir"/caller.context/tracestate
  [ -z "${caller_b3:-}" ] || echo "$caller_b3" >"$opentelemetry_root_dir"/caller.context/b3
  # without a caller, there must be no caller.context at all, see the workflow-level instrumentation
  rmdir "$opentelemetry_root_dir"/caller.context 2>/dev/null || true
  gh_artifact_upload "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" opentelemetry_workflow_run_"$GITHUB_RUN_ATTEMPT" "$opentelemetry_root_dir"/* || true
  rm -rf "${opentelemetry_root_dir:?}"/*
  otel_shutdown
  count=$((count + 1))
done
# the loop only runs out of attempts if no download ever succeeded
if [ "$count" -ge 60 ]; then echo "::error ::Cannot sync trace id via artifacts. This is most likely a token permission issue, please consult the README."; fi
if [ -r "$opentelemetry_root_dir"/workflow.context/traceparent ]; then export TRACEPARENT="$(cat "$opentelemetry_root_dir"/workflow.context/traceparent)"; fi
if [ -r "$opentelemetry_root_dir"/workflow.context/tracestate ]; then export TRACESTATE="$(cat "$opentelemetry_root_dir"/workflow.context/tracestate)"; fi
if [ -r "$opentelemetry_root_dir"/workflow.context/b3 ]; then export B3="$(cat "$opentelemetry_root_dir"/workflow.context/b3)"; fi
# baggage set in the env of the workflow or job cannot be merged by the user, so the caller baggage is merged into it rather than replacing it.
# when parsed, the later of duplicate keys wins, so what is set explicitly goes last. a merge exceeding the size limit would be dropped as a whole when parsed, so then only what is set explicitly is kept.
caller_baggage="$(cat "$opentelemetry_root_dir"/workflow.context/baggage 2>/dev/null || true)"
if [ -n "$caller_baggage" ] && (. otelapi.sh && _otel_propagator_enabled baggage); then
  merged_baggage="$caller_baggage${BAGGAGE:+,$BAGGAGE}"
  if [ "$(printf '%s' "$merged_baggage" | wc -c)" -le 8192 ]; then export BAGGAGE="$merged_baggage"; fi
fi
rm -rf "$opentelemetry_root_dir"
echo "::endgroup::"

# observe ...

observe_rate_limit() {
  used_gauge_handle="$(otel_counter_create observable_gauge github.api.rate_limit.used 1 "The amount of rate limited requests used")"
  remaining_gauge_handle="$(otel_counter_create observable_gauge github.api.rate_limit.remaining 1 "The amount of rate limited requests remaining")"
  while [ -r /tmp/opentelemetry_shell.github.observe_rate_limits ]; do
    gh_rate_limit | jq --unbuffered -r '.resources | to_entries[] | [.key, .value.used, .value.remaining] | @tsv' | while IFS=$'\t' read -r resource used remaining; do
      observation_handle="$(otel_observation_create "$used")"
      otel_observation_attribute_typed "$observation_handle" string github.api.resource="$resource"
      otel_counter_observe "$used_gauge_handle" "$observation_handle"
      observation_handle="$(otel_observation_create "$remaining")"
      otel_observation_attribute_typed "$observation_handle" string github.api.resource="$resource"
      otel_counter_observe "$remaining_gauge_handle" "$observation_handle"
    done
    for _ in 1 2 3 4 5; do
      if ! [ -r /tmp/opentelemetry_shell.github.observe_rate_limits ]; then break; fi
      sleep 1
    done
  done
}
export -f observe_rate_limit

root4job_end() {
  exec 1>/tmp/opentelemetry_shell.github.debug.log
  exec 2>/tmp/opentelemetry_shell.github.debug.log
  rm /tmp/opentelemetry_shell.github.observe_rate_limits
  [ -z "${INSTRUMENTATION_CACHE_KEY:-}" ] || cache_save_privileged "$INSTRUMENTATION_CACHE_KEY" '/tmp/*.aliases' &>/dev/null &

  if [ -f /tmp/opentelemetry_shell.github.error ]; then local conclusion=failure; else local conclusion=success; fi
  otel_span_attribute_typed "$span_handle" string github.actions.conclusion="$conclusion"
  case "$conclusion" in
    failure)
      otel_span_attribute_typed "$span_handle" string cicd.pipeline.result=failure
      otel_span_error "$span_handle"
      ;;
    neutral) otel_span_attribute_typed "$span_handle" string cicd.pipeline.result=success ;;
    cancelled) otel_span_attribute_typed "$span_handle" string cicd.pipeline.result=cancellation ;;
    timed_out) otel_span_attribute_typed "$span_handle" string cicd.pipeline.result=timeout ;;
    skipped) otel_span_attribute_typed "$span_handle" string cicd.pipeline.result=skip ;;
    *) otel_span_attribute_typed "$span_handle" string cicd.pipeline.result="$conclusion" ;;
  esac
  otel_span_end "$span_handle"
  time_end="$(date +%s.%N)"
  local cicd_pipeline_run_duration_handle="$(otel_counter_create counter cicd.pipeline.run.duration s 'Duration of a pipeline run grouped by pipeline, state and result')"
  observation_handle="$(otel_observation_create "$(python3 -c "print(str($time_end - $time_start))")")"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=executing
  case "$conclusion" in
    neutral) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=success ;;
    skipped) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=skip ;;
    cancelled) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=cancellation ;;
    timed_out) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=timeout ;;
    *) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result="$conclusion" ;;
  esac
  otel_counter_observe "$cicd_pipeline_run_duration_handle" "$observation_handle"
  if [ -n "${job_queue_duration_s:-}" ]; then
    observation_handle="$(otel_observation_create "$job_queue_duration_s")"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=pending
    case "$conclusion" in
      neutral) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=success ;;
      skipped) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=skip ;;
      cancelled) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=cancellation ;;
      timed_out) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result=timeout ;;
      *) otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.result="$conclusion" ;;
    esac
    otel_counter_observe "$cicd_pipeline_run_duration_handle" "$observation_handle"
  fi
  if [ "$conclusion" = failure ]; then
    local cicd_pipeline_run_errors_handle="$(otel_counter_create counter cicd.pipeline.run.errors '{error}' 'The number of errors encountered in pipeline runs')"
    observation_handle="$(otel_observation_create 1)"
    otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
    otel_counter_observe "$cicd_pipeline_run_errors_handle" "$observation_handle"
  fi
  observation_handle="$(otel_observation_create -1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=executing
  otel_counter_observe "$cicd_pipeline_run_active_handle" "$observation_handle"
  local counter_handle="$(otel_counter_create counter github.actions.jobs 1 'Number of job runs')"
  local observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$OTEL_GITHUB_REF"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$OTEL_GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.environment="$GITHUB_JOB_ENVIRONMENT"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.conclusion="$conclusion"
  otel_counter_observe "$counter_handle" "$observation_handle"
  local counter_handle="$(otel_counter_create counter github.actions.jobs.duration s 'Duration of job runs')"
  local observation_handle="$(otel_observation_create "$(python3 -c "print(str($time_end - $time_start))")")"
  otel_observation_attribute_typed "$observation_handle" string github.actions.workflow.name="$GITHUB_WORKFLOW"
  otel_observation_attribute_typed "$observation_handle" int github.actions.workflow_run.attempt="$GITHUB_RUN_ATTEMPT"
  otel_observation_attribute_typed "$observation_handle" int github.actions.actor.id="$GITHUB_ACTOR_ID"
  otel_observation_attribute_typed "$observation_handle" string github.actions.actor.name="$GITHUB_ACTOR"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.name="$GITHUB_EVENT_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref="$OTEL_GITHUB_REF"
  otel_observation_attribute_typed "$observation_handle" string github.actions.event.ref.name="$OTEL_GITHUB_REF_NAME"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.name="$GITHUB_JOB"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.environment="$GITHUB_JOB_ENVIRONMENT"
  otel_observation_attribute_typed "$observation_handle" string github.actions.job.conclusion="$conclusion"
  otel_counter_observe "$counter_handle" "$observation_handle"
  observation_handle="$(otel_observation_create -1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.worker.state=busy
  otel_counter_observe "$cicd_worker_count_handle" "$observation_handle"
  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.worker.state=available
  otel_counter_observe "$cicd_worker_count_handle" "$observation_handle"
  otel_shutdown

  if false && { [ "$INPUT_SELF_MONITORING" = true ] || { [ "$INPUT_SELF_MONITORING" = auto ] && [ "$GITHUB_API_URL" = 'https://api.github.com' ]; }; }; then
    (
      unset OTEL_EXPORTER_OTLP_METRICS_ENDPOINT OTEL_EXPORTER_OTLP_LOGS_ENDPOINT OTEL_EXPORTER_OTLP_TRACES_ENDPOINT
      export OTEL_SHELL_SDK_OUTPUT_REDIRECT=/dev/null
      export OTEL_SERVICE_NAME="OpenTelemetry GitHub Selfmonitoring"
      export OTEL_TRACES_EXPORTER=none
      export OTEL_LOGS_EXPORTER=none
      if [ "${OTEL_SHELL_CONFIG_GITHUB_IS_TEST:-FALSE}" = FALSE ]; then export OTEL_METRICS_EXPORTER=otlp; else export OTEL_METRICS_EXPORTER=none; fi
      export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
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
      invocation_observation_handle="$(otel_observation_create 1)"
      otel_observation_attribute_typed "$invocation_observation_handle" string github.actions.runner.os="$RUNNER_OS"
      otel_observation_attribute_typed "$invocation_observation_handle" string github.actions.runner.arch="$RUNNER_ARCH"
      otel_observation_attribute_typed "$invocation_observation_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
      otel_counter_observe "$(otel_counter_create counter selfmonitoring.opentelemetry.github.job.invocations 1 'Invocations of job-level instrumentation')" "$invocation_observation_handle"
      self_monitoring_metrics_file="$(mktemp)"
      curl -s http://localhost:8888/metrics >"$self_monitoring_metrics_file"
      metrics_observation_handle="$(otel_observation_create "$({
        echo 0
        cat "$self_monitoring_metrics_file" | grep '^otelcol_receiver_accepted_metric_points' | rev | cut -d ' ' -f 1 | rev
      } | paste -sd+ | bc)")"
      otel_observation_attribute_typed "$metrics_observation_handle" string github.actions.runner.os="$RUNNER_OS"
      otel_observation_attribute_typed "$metrics_observation_handle" string github.actions.runner.arch="$RUNNER_ARCH"
      otel_observation_attribute_typed "$metrics_observation_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
      otel_counter_observe "$(otel_counter_create counter selfmonitoring.opentelemetry.github.job.metric_points 1 'Metric Datapoints created by job-level instrumentation')" "$metrics_observation_handle"
      logs_observation_handle="$(otel_observation_create "$({
        echo 0
        cat "$self_monitoring_metrics_file" | grep '^otelcol_receiver_accepted_log_records' | rev | cut -d ' ' -f 1 | rev
      } | paste -sd+ | bc)")"
      otel_observation_attribute_typed "$logs_observation_handle" string github.actions.runner.os="$RUNNER_OS"
      otel_observation_attribute_typed "$logs_observation_handle" string github.actions.runner.arch="$RUNNER_ARCH"
      otel_observation_attribute_typed "$logs_observation_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
      otel_counter_observe "$(otel_counter_create counter selfmonitoring.opentelemetry.github.job.logs 1 'Logs created by job-level instrumentation')" "$logs_observation_handle"
      spans_observation_handle="$(otel_observation_create "$({
        echo 0
        cat "$self_monitoring_metrics_file" | grep '^otelcol_receiver_accepted_spans' | rev | cut -d ' ' -f 1 | rev
      } | paste -sd+ | bc)")"
      otel_observation_attribute_typed "$spans_observation_handle" string github.actions.runner.os="$RUNNER_OS"
      otel_observation_attribute_typed "$spans_observation_handle" string github.actions.runner.arch="$RUNNER_ARCH"
      otel_observation_attribute_typed "$spans_observation_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
      otel_counter_observe "$(otel_counter_create counter selfmonitoring.opentelemetry.github.job.spans 1 'Spans created by job-level instrumentation')" "$spans_observation_handle"
      rm "$self_monitoring_metrics_file"
      step_counter_handle="$(otel_counter_create counter selfmonitoring.opentelemetry.github.job.steps 1 'Steps observed by job-level instrumentation')"
      (cat /tmp/opentelemetry_shell.github.step.log || true) | while read -r action_type action_name; do
        step_observation_handle="$(otel_observation_create 1)"
        otel_observation_attribute_typed "$step_observation_handle" string github.actions.runner.os="$RUNNER_OS"
        otel_observation_attribute_typed "$step_observation_handle" string github.actions.runner.arch="$RUNNER_ARCH"
        otel_observation_attribute_typed "$step_observation_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
        otel_observation_attribute_typed "$step_observation_handle" string github.actions.action.type="$action_type"
        otel_observation_attribute_typed "$step_observation_handle" string github.actions.action.name="$action_name"
        otel_counter_observe "$step_counter_handle" "$step_observation_handle"
      done
      otel_shutdown
    )
  fi

  if [ -p /tmp/otel_shell/sdk_factory."$USER".pipe ]; then
    echo "EOF" >/tmp/otel_shell/sdk_factory."$USER".pipe
    rm -rf /tmp/otel_shell
  fi
  timeout 5s sh -c 'while grep -qaE "sdk(_factory)?[.]py" /proc/[0-9]*/cmdline 2>/dev/null; do sleep 1; done; true' &>/dev/null || echo "Found leaked SDK processes (this may be due to leaked processes that are still being observed)."

  # after the SDK factory is gone and before the collector stops, the workflow-level instrumentation exports through it
  if [ "${INPUT_IS_FINALLY_JOB:-${INPUT_ONLY_JOB:-false}}" = true ]; then bash "$GITHUB_ACTION_PATH"/finally.sh; fi

  kill -SIGINT "$OTEL_COLLECTOR_PID" || INPUT_DEBUG=1
  wait "$OTEL_COLLECTOR_PID"
  local collector_pipe_warning="$(mktemp -u)"
  local collector_pipe_error="$(mktemp -u)"
  mkfifo "$collector_pipe_warning" "$collector_pipe_error"
  cat "$collector_pipe_warning" | grep '^warn ' | cut -d ' ' -f 2- | sort -u | while read -r line; do echo ::warning::"$line"; done &
  cat "$collector_pipe_error" | grep -E '^(err|error|fatal|dpanic) ' | cut -d ' ' -f 2- | sort -u | while read -r line; do echo ::error::"$line"; done &
  cat otelcol."$$".log | tr '\t' ' ' | cut -d ' ' -f 2- | tee "$collector_pipe_warning" | tee "$collector_pipe_error" | { if [ -n "$INPUT_DEBUG" ]; then cat; else cat >/dev/null; fi; }

  if [ -n "${INTERNAL_OTEL_DEFERRED_EXPORT_DIR:-}" ]; then
    export -f gh_artifact_upload
    find "$INTERNAL_OTEL_DEFERRED_EXPORT_DIR" | grep -E '.logs$|.metrics$|.traces$' | parallel -X gh_artifact_upload "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" opentelemetry_job_"$GITHUB_JOB_ID"_signals_'{#}' '{}' &
  fi

  wait
  exit 0
}
export -f root4job_end

root4job() {
  if [ -n "$INPUT_DEBUG" ]; then set -x; fi
  exec 1>/tmp/opentelemetry_shell.github.debug.log
  exec 2>/tmp/opentelemetry_shell.github.debug.log
  export OTEL_GITHUB_COLLECTOR_CONFIG="$(cat collector.yml)"
  otelcol-contrib --config=env:OTEL_GITHUB_COLLECTOR_CONFIG &>otelcol."$$".log &
  OTEL_COLLECTOR_PID="$!"
  rm -rf collector.yml 2>/dev/null
  rm /tmp/opentelemetry_shell.github.error 2>/dev/null
  context_dir="$1"
  . otelapi.sh
  # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
  _otel_resource_attributes_process() {
    :
  }
  # shellcheck disable=SC2329 # the function is invoked indirectly by the sourced instrumentation library or by the test harness
  _otel_resource_attributes_custom() {
    _otel_resource_attribute string telemetry.sdk.language=github
  }
  otel_init
  touch /tmp/opentelemetry_shell.github.observe_rate_limits
  observe_rate_limit &>/dev/null &
  cicd_worker_count_handle="$(otel_counter_create up_down_counter cicd.worker.count '{worker}' 'The number of workers of the CICD system by state')"
  observation_handle="$(otel_observation_create -1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.worker.state=available
  otel_counter_observe "$cicd_worker_count_handle" "$observation_handle"
  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.worker.state=busy
  otel_counter_observe "$cicd_worker_count_handle" "$observation_handle"
  cicd_pipeline_run_active_handle="$(otel_counter_create up_down_counter cicd.pipeline.run.active '{run}' 'The number of pipeline runs currently active in the system by state')"
  observation_handle="$(otel_observation_create 1)"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
  otel_observation_attribute_typed "$observation_handle" string cicd.pipeline.run.state=executing
  otel_counter_observe "$cicd_pipeline_run_active_handle" "$observation_handle"
  time_start="$(date +%s.%N)"
  span_handle="$(otel_span_start SERVER "${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}")"
  otel_span_attribute_typed "$span_handle" string cicd.pipeline.run.id="${GITHUB_JOB_ID:-}"
  otel_span_attribute_typed "$span_handle" string cicd.pipeline.name="${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}"
  otel_span_attribute_typed "$span_handle" string cicd.pipeline.action.name=RUN
  otel_span_attribute_typed "$span_handle" string github.actions.type=job
  if [ -n "$GITHUB_JOB_ID" ]; then
    otel_span_attribute_typed "$span_handle" string cicd.pipeline.run.url.full="${GITHUB_SERVER_URL:-https://github.com}"/"$GITHUB_REPOSITORY"/actions/runs/"$GITHUB_RUN_ID"/job/"$GITHUB_JOB_ID"
    otel_span_attribute_typed "$span_handle" string github.actions.url.full="${GITHUB_SERVER_URL:-https://github.com}"/"$GITHUB_REPOSITORY"/actions/runs/"$GITHUB_RUN_ID"/job/"$GITHUB_JOB_ID"
  fi
  otel_span_attribute_typed "$span_handle" int github.actions.job.id="${GITHUB_JOB_ID:-}"
  otel_span_attribute_typed "$span_handle" string github.actions.job.name="$GITHUB_JOB"
  otel_span_attribute_typed "$span_handle" string github.actions.job.environment="$GITHUB_JOB_ENVIRONMENT"
  printf '%s' "$INPUT___JOB_MATRIX" | jq 'to_entries | .[] | [ .key, .value ] | @tsv' -r | while IFS=$'\t' read -r key value; do otel_span_attribute_typed "$span_handle" string github.actions.job.matrix."$key"="$value"; done
  otel_span_attribute_typed "$span_handle" string github.actions.runner.name="$RUNNER_NAME"
  otel_span_attribute_typed "$span_handle" string github.actions.runner.os="$RUNNER_OS"
  otel_span_attribute_typed "$span_handle" string github.actions.runner.arch="$RUNNER_ARCH"
  otel_span_attribute_typed "$span_handle" string github.actions.runner.environment="$RUNNER_ENVIRONMENT"
  otel_span_activate "$span_handle"
  [ -z "${TRACEPARENT:-}" ] || echo "$TRACEPARENT" >"$context_dir"/traceparent
  [ -z "${TRACESTATE:-}" ] || echo "$TRACESTATE" >"$context_dir"/tracestate
  [ -z "${B3:-}" ] || echo "$B3" >"$context_dir"/b3
  [ -z "${BAGGAGE:-}" ] || echo "$BAGGAGE" >"$context_dir"/baggage
  if [ -n "${GITHUB_JOB_ID:-}" ]; then
    job_json="$(gh_job "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" "$GITHUB_JOB_ID" 2>/dev/null || true)"
    if [ -n "$job_json" ]; then
      job_runner_group_name="$(printf '%s' "$job_json" | jq -r '.runner_group_name // empty')"
      [ -z "$job_runner_group_name" ] || otel_span_attribute_typed "$span_handle" string github.actions.runner.group.name="$job_runner_group_name"
      printf '%s' "$job_json" | jq -r '.labels[]? // empty' | while read -r label; do otel_span_attribute_typed "$span_handle" +string[1] github.actions.runner.labels="$label"; done
      job_created_at="$(printf '%s' "$job_json" | jq -r '.created_at // empty')"
      job_started_at="$(printf '%s' "$job_json" | jq -r '.started_at // empty')"
      if [ -n "$job_created_at" ] && [ -n "$job_started_at" ]; then
        job_queue_duration_s="$(python3 -c "print(str(max(0, $(date -d "$job_started_at" '+%s.%N') - $(date -d "$job_created_at" '+%s.%N'))))" 2>/dev/null || true)"
        [ -z "$job_queue_duration_s" ] || otel_span_attribute_typed "$span_handle" float github.actions.job.queue.duration="$job_queue_duration_s"
      fi
    fi
    # the upload runs in the background on a copy, because the context directory is read and deleted as soon as this function closes the debug log
    opentelemetry_job_dir="$(mktemp -d)"
    cp -r "$context_dir" "$opentelemetry_job_dir"/job.context
    (
      gh_artifact_upload "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" opentelemetry_job_"$GITHUB_JOB_ID" "$opentelemetry_job_dir"/job.context
      rm -rf "$opentelemetry_job_dir"
    ) &>/dev/null &
  fi
  otel_span_deactivate "$span_handle"
  trap root4job_end SIGUSR1
  exec 2>&-
  exec 1>&-
  while true; do sleep 1; done
}
export -f root4job

echo "::group::Waiting for background init jobs"
wait
echo "::endgroup::"

echo "::group::Setting Up SDK Factory"
mv sdk_factory.py sdk_factory.py.backup
cat /usr/share/opentelemetry_shell/sdk.py | grep -E '^[[:space:]]*(import|from)[[:space:]]' | while read -r line; do echo "$line"; done | sort -u >>sdk_factory.py
cat sdk_factory.py.backup >>sdk_factory.py
rm sdk_factory.py.backup
echo "::endgroup::"

echo "::group::Start Observation"
job_context_dir="$(mktemp -d)"
mkdir -p /tmp/otel_shell
mkfifo /tmp/opentelemetry_shell.github.debug.log /tmp/otel_shell/sdk_factory."$USER".pipe # subdirectory to avoid sticky bit
sudo find /tmp | grep -qE '.aliases$' && unset INSTRUMENTATION_CACHE_KEY || true
nohup /opt/opentelemetry_shell/venv/bin/python sdk_factory.py /tmp/otel_shell/sdk_factory."$USER".pipe &>/dev/null &
nohup bash -c 'root4job "$@"' bash "$job_context_dir" &>/dev/null &
echo "pid=$!" >>"$GITHUB_STATE"
cat /tmp/opentelemetry_shell.github.debug.log
echo "::endgroup::"

echo "::group::Propagate Config and Context to Steps"
if [ -r "$job_context_dir"/traceparent ]; then export TRACEPARENT="$(cat "$job_context_dir"/traceparent)"; fi
if [ -r "$job_context_dir"/tracestate ]; then export TRACESTATE="$(cat "$job_context_dir"/tracestate)"; fi
if [ -r "$job_context_dir"/b3 ]; then export B3="$(cat "$job_context_dir"/b3)"; fi
if [ -r "$job_context_dir"/baggage ]; then export BAGGAGE="$(cat "$job_context_dir"/baggage)"; fi
rm -rf "$job_context_dir"
printenv | grep -E '^OTEL_|^TRACEPARENT=|^TRACESTATE=|^B3=|^BAGGAGE=|^COPILOT_OTEL_ENABLED=' >>"$GITHUB_ENV"
for variable in OTEL_EXPORTER_OTLP_HEADERS OTEL_EXPORTER_OTLP_LOGS_HEADERS OTEL_EXPORTER_OTLP_METRICS_HEADERS OTEL_EXPORTER_OTLP_TRACES_HEADERS; do echo "$variable=" >>"$GITHUB_ENV"; done
echo "::endgroup::"

[ -n "${TRACEPARENT:-}" ] || TRACEPARENT="00-$(echo "${B3:-}" | cut -d - -f 1,2)-01"
echo "::notice title=Observability Information for ${OTEL_SHELL_GITHUB_JOB:-$GITHUB_JOB}::Trace ID: $(echo "$TRACEPARENT" | cut -d - -f 2), Span ID: $(echo "$TRACEPARENT" | cut -d - -f 3), Trace Deep Link: $(OTEL_EXPORTER_OTLP_TRACES_ENDPOINT="$backup_otel_exporter_otlp_traces_endpoint" print_trace_link "$(date +%Y-%M-%dT%H:%M:%S.%N%:z | jq -sRr @uri)" || echo unavailable)"
