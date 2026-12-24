#!/bin/sh

# Runs any command as if it was called from an instrumented script (available as otel4sh).
# It loads the agent into a fresh shell and executes the command given as arguments in it.
# This is useful to instrument a single command, or to hand to tools that insist on starting an executable themselves.

# OTEL4SH_PREFIX_COMMAND (optional) is prepended to the command, for callers that only accept an executable rather than a command string (e.g., scp -S, sftp -S)
if [ -n "${OTEL4SH_PREFIX_COMMAND:-}" ]; then set -- "$OTEL4SH_PREFIX_COMMAND" "$@"; fi
unset OTEL4SH_PREFIX_COMMAND
export OTEL_SHELL_AUTO_INJECTED=TRUE
. otel.sh
unset OTEL_SHELL_AUTO_INJECTED
\unalias env
_otel_inject_env env "$@"
