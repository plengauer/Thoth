#!/bin/false
# shellcheck shell=bash

# Instruments python applications, no matter if started as script, module, command, or via stdin.
# It puts additional code in front of the application that continues the trace and instruments subprocesses.
# If deep injection is enabled, it also starts the application with the auto-instrumentation of OpenTelemetry.

_otel_python_call_resources() {
  if \[ "${OTEL_DISABLE_RESOURCE_DETECTION:-FALSE}" = TRUE ]; then
    OTEL_EXPERIMENTAL_RESOURCE_DETECTORS="${OTEL_EXPERIMENTAL_RESOURCE_DETECTORS:-otel,process,host,os,aws_ec2,aws_ecs,aws_eks,aws_elastic_beanstalk,aws_lambda,azure_aks,azure_app_service,azure_functions,azure_vm,gcp}" _otel_call "$@" # docker and kubernetes cant be loaded like that
  else
    _otel_call "$@"
  fi
}

# The Python SDK maps the otlp exporter only to grpc and http/protobuf and rejects http/json, so the json exporter has to be selected explicitly.
_otel_python_exporters() {
  if \[ "$2" = http/json ]; then
    \printf '%s' "$1" | \tr ',' '\n' | \sed 's/^[[:space:]]*otlp[[:space:]]*$/otlp_json_http/' | \tr '\n' ',' | \sed 's/,$//'
  else
    \printf '%s' "$1"
  fi
}

_otel_python_call() {
  local traces_protocol="${OTEL_EXPORTER_OTLP_TRACES_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-}}"
  local metrics_protocol="${OTEL_EXPORTER_OTLP_METRICS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-}}"
  local logs_protocol="${OTEL_EXPORTER_OTLP_LOGS_PROTOCOL:-${OTEL_EXPORTER_OTLP_PROTOCOL:-}}"
  if \[ "${OTEL_SHELL_CONFIG_INJECT_DEEP:-FALSE}" = TRUE ] && { \[ "$traces_protocol" = http/json ] || \[ "$metrics_protocol" = http/json ] || \[ "$logs_protocol" = http/json ]; }; then
    OTEL_TRACES_EXPORTER="$(_otel_python_exporters "${OTEL_TRACES_EXPORTER-otlp}" "$traces_protocol")" OTEL_METRICS_EXPORTER="$(_otel_python_exporters "${OTEL_METRICS_EXPORTER-otlp}" "$metrics_protocol")" OTEL_LOGS_EXPORTER="$(_otel_python_exporters "${OTEL_LOGS_EXPORTER-otlp}" "$logs_protocol")" _otel_python_call_resources "$@"
  else
    _otel_python_call_resources "$@"
  fi
}

_otel_inject_python() {
  local version="$(\eval "$1 -V" | \cut -d ' ' -f 2 | \cut -d . -f -2)"
  if _otel_string_starts_with "$version" 3.; then
    local cmdline="$(_otel_dollar_star "$@")"
    local cmdline="${cmdline#\\}"
    _otel_python_inject_args "$@" >/dev/null
    local my_code_source="$_otel_python_code_source"
    local python_path="${PYTHONPATH:-}"
    if _otel_can_inject_python_otel && \[ -d /usr/share/opentelemetry_shell/agent.instrumentation.python/"$version"/site-packages ] && _otel_python_site_packages_compatible /usr/share/opentelemetry_shell/agent.instrumentation.python/"$version"/site-packages; then
      unset _otel_python_code_source _otel_python_file _otel_python_module _otel_python_command
      \eval "set -- $(_otel_python_inject_args "$@")"
      local python_path=/usr/share/opentelemetry_shell/agent.instrumentation.python/"$version"/site-packages/:"$python_path"
      if \[ "${OTEL_SHELL_CONFIG_INJECT_DEEP:-FALSE}" = TRUE ]; then
        local command="$1"
        shift
        set -- "$command" -c "
import re # SKIP_DEPENDENCY_CHECK
import sys # SKIP_DEPENDENCY_CHECK
from opentelemetry.instrumentation.auto_instrumentation import run # SKIP_DEPENDENCY_CHECK
if __name__ == '__main__':
    sys.argv[0] = re.sub(r'(-script\.pyw|\.exe)?$', '', sys.argv[0])
    sys.exit(run())
" "${command#\\}" "$@"
      fi
    else
      unset _otel_python_code_source _otel_python_file _otel_python_module _otel_python_command
      \eval "set -- $(_otel_python_inject_args "$@")"
      local python_path="$(\printf '%s' "$python_path" | \tr ':' '\n' | \grep -vE '^/usr/share/opentelemetry_shell/agent.instrumentation.python/' | \tr '\n' ':')"
    fi
    if \[ "${my_code_source:-}" = stdin ]; then
      {
        \cat /usr/share/opentelemetry_shell/agent.instrumentation.python/deep.py
        \cat
      } | OTEL_SHELL_COMMANDLINE_OVERRIDE="$cmdline" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE="0" OTEL_SHELL_AUTO_INJECTED=TRUE PYTHONPATH="$python_path" OTEL_BSP_MAX_EXPORT_BATCH_SIZE=1 OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS="${OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS:-system.*}" _otel_python_call "$@" || local exit_code="$?"
    else
      OTEL_SHELL_COMMANDLINE_OVERRIDE="$cmdline" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE="0" OTEL_SHELL_AUTO_INJECTED=TRUE PYTHONPATH="$python_path" OTEL_BSP_MAX_EXPORT_BATCH_SIZE=1 OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS="${OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS:-system.*}" _otel_python_call "$@" || local exit_code="$?"
    fi
    unset _otel_python_code_source _otel_python_file _otel_python_module _otel_python_command
  else
    _otel_call "$@" || local exit_code="$?"
  fi
  return "${exit_code:-0}"
}

_otel_python_site_packages_compatible() {
  local incompatible
  incompatible="$(
    \find "$1" \( -type f -o -type l \) -name '*.so' -exec sh -c '
      for file do
        output="$(\ldd "$file" 2>&1)" || { \printf "%s\n" "$file"; continue; }
        \printf "%s\n" "$output" | \grep -qi "not found" && \printf "%s\n" "$file"
      done
      exit 0
    ' sh {} +
  )" || return 1
  \[ -z "$incompatible" ]
}

_otel_can_inject_python_otel() {
  case "$_otel_python_code_source" in
    file) ! _otel_string_ends_with "$_otel_python_file" /pip && ! _otel_string_ends_with "$_otel_python_file" /pip3 ;;
    module) \[ "$_otel_python_module" != pip ] && \[ "$_otel_python_module" != ensurepip ] ;;
    cmdline) ! \printf '%s' "$_otel_python_command" | grep -q 'runpy.run_module("pip"' ;;
    none) \false ;;
    *) \true ;;
  esac
  return "$?"
}

_otel_inject_opentelemetry_instrument() {
  if \[ "$OTEL_SHELL_CONFIG_INJECT_DEEP" = TRUE ]; then
    local cmdline="$(_otel_dollar_star "$@")"
    local cmdline="${cmdline#\\}"
    \eval "set -- $(_otel_python_inject_args "$@")"
    if \[ "${_otel_python_code_source:-}" = stdin ]; then
      unset _otel_python_code_source
      {
        \cat /usr/share/opentelemetry_shell/agent.instrumentation.python/deep.py
        \cat
      } | OTEL_SHELL_COMMANDLINE_OVERRIDE="$cmdline" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE="0" OTEL_SHELL_AUTO_INJECTED=TRUE OTEL_BSP_MAX_EXPORT_BATCH_SIZE=1 OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS="${OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS:-system.*}" _otel_python_call "$@"
    else
      OTEL_SHELL_COMMANDLINE_OVERRIDE="$cmdline" OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE="0" OTEL_SHELL_AUTO_INJECTED=TRUE OTEL_BSP_MAX_EXPORT_BATCH_SIZE=1 OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS="${OTEL_PYTHON_SYSTEM_METRICS_EXCLUDED_METRICS:-system.*}" _otel_python_call "$@"
    fi
  else
    _otel_call "$@"
  fi
}

_otel_python_inject_args() {
  unset _otel_python_code_source _otel_python_command _otel_python_module _otel_python_file
  if \[ "${1#\\}" = opentelemetry-instrument ] || _otel_string_ends_with "$1" /opentelemetry-instrument; then
    _otel_escape_arg "$1"
    shift
    \echo -n ' '
  fi
  _otel_escape_arg "$1"
  shift
  while \[ "$#" -gt 0 ]; do
    \echo -n ' '
    local arg="$1"
    shift
    if \[ -n "${_otel_python_code_source:-}" ]; then
      _otel_escape_arg "$arg"
    elif \[ "$arg" = -V ] || \[ "$arg" = --version ] || _otel_string_starts_with "$arg" --help; then
      _otel_python_code_source=none
      _otel_escape_arg "$arg"
    elif \[ "$arg" = -c ]; then
      _otel_escape_arg "$arg"
      \echo -n ' '
      local arg="$1"
      shift
      _otel_escape_arg "$(\cat /usr/share/opentelemetry_shell/agent.instrumentation.python/deep.py)
$arg"
      _otel_python_command="$arg"
      _otel_python_code_source=cmdline
    elif \[ "$arg" = -m ]; then
      _otel_escape_args -c
      \echo -n ' '
      local arg="$1"
      shift
      _otel_escape_arg "$(\cat /usr/share/opentelemetry_shell/agent.instrumentation.python/deep.py)
import runpy # SKIP_DEPENDENCY_CHECK
runpy.run_module('$arg', run_name='__main__')"
      _otel_python_module="$arg"
      _otel_python_code_source=module
    elif \[ -f "$arg" ]; then
      _otel_escape_args -c "$(\cat /usr/share/opentelemetry_shell/agent.instrumentation.python/deep.py)
import sys, os # SKIP_DEPENDENCY_CHECK
sys.path.insert(0, os.path.abspath(os.path.dirname('$arg'))) # SKIP_DEPENDENCY_CHECK
with open('$arg', 'r') as file: # SKIP_DEPENDENCY_CHECK
  content = file.read() # SKIP_DEPENDENCY_CHECK
  lines = content.split('\\n') # SKIP_DEPENDENCY_CHECK
  last_future_idx = -1 # SKIP_DEPENDENCY_CHECK
  for i, line in enumerate(lines): # SKIP_DEPENDENCY_CHECK
    stripped = line.strip() # SKIP_DEPENDENCY_CHECK
    if stripped.startswith('from __future__ import'): # SKIP_DEPENDENCY_CHECK
      last_future_idx = i # SKIP_DEPENDENCY_CHECK
  if last_future_idx >= 0: # SKIP_DEPENDENCY_CHECK
    lines.insert(last_future_idx + 1, '__file__=\"$arg\"') # SKIP_DEPENDENCY_CHECK
    exec('\\n'.join(lines)) # SKIP_DEPENDENCY_CHECK
  else: # SKIP_DEPENDENCY_CHECK
    exec('__file__=\"$arg\"\\n' + content) # SKIP_DEPENDENCY_CHECK"
      _otel_python_file="$arg"
      _otel_python_code_source="file"
    else
      _otel_escape_arg "$arg"
    fi
  done
  _otel_python_code_source="${_otel_python_code_source:-stdin}"
}

_otel_alias_prepend python _otel_inject_python
_otel_alias_prepend python3 _otel_inject_python
_otel_alias_prepend opentelemetry-instrument _otel_inject_opentelemetry_instrument
