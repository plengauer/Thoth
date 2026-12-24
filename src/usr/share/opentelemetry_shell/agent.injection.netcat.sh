#!/bin/sh -e

# Runs netcat with instrumentation (available as otel4netcat).
# It loads the API and the netcat instrumentation, and then calls netcat with the arguments as given,
# so that it can be used as a drop-in replacement for netcat without instrumenting the entire calling script.

if [ "${OTEL_SHELL_AUTO_INJECTED:-FALSE}" = TRUE ]; then
  exec "$@"
else
  . otelapi.sh
  \eval "$(\grep -vh '_otel_alias_prepend ' /usr/share/opentelemetry_shell/agent.instrumentation.netcat.sh)"
  _otel_inject_netcat "$@"
fi
