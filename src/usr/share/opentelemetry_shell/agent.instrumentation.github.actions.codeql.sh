#!/bin/false
# shellcheck shell=bash

# Instruments the CodeQL action, which ships its own launcher scripts and java runtime.
# When it detects that it runs as part of the action, it patches the launcher to load the agent
# and to inject into the java process.

if \[ "${GITHUB_ACTIONS:-false}" = true ] && \[ "${GITHUB_ACTION_REPOSITORY:-}" = github/codeql-action ] && \[ -x "$0" ] && _otel_string_ends_with "$0" /codeql && ! \cat "$0" | \grep -q _otel_inject; then
  \sudo sed -i 's~#!/bin/sh~#!/bin/sh\n. otel.sh~g' "$0"     # SKIP_DEPENDENCY_CHECK
  \sudo sed -i 's~#!/bin/bash~#!/bin/bash\n. otel.sh~g' "$0" # SKIP_DEPENDENCY_CHECK
  # \sudo sed -i 's~"$CODEQL_DIST/codeql"~_otel_inject "$CODEQL_DIST/codeql"~g' "$0" # SKIP_DEPENDENCY_CHECK
  # \sudo sed -i 's~"${CODEQL_DIST}/codeql"~_otel_inject "${CODEQL_DIST}/codeql"~g' "$0" # SKIP_DEPENDENCY_CHECK
  \sudo sed -i 's~"$CODEQL_JAVA_HOME/bin/java"~_otel_inject "$CODEQL_JAVA_HOME/bin/java"~g' "$0"     # SKIP_DEPENDENCY_CHECK
  \sudo sed -i 's~"${CODEQL_JAVA_HOME}/bin/java"~_otel_inject "${CODEQL_JAVA_HOME}/bin/java"~g' "$0" # SKIP_DEPENDENCY_CHECK
  \sudo sed -i 's~\. "$chainfile"~\\. "$chainfile"~g' "$0"                                           # SKIP_DEPENDENCY_CHECK
  if \cat "$0" | \grep -q _otel_inject; then
    \eval '"exec"' "$(\xargs -0 sh -c '. otelapi.sh; _otel_escape_args "$@"' sh </proc/$$/cmdline)"
  fi
fi
