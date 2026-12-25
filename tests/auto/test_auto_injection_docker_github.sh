# shellcheck shell=bash
. ./assert.sh
. /usr/bin/opentelemetry_shell.sh

# a docker that only answers the questions that are asked about an image before it is injected
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cat >"$dir"/docker <<'DOCKER'
#!/bin/sh
case "$*" in
  *"/etc/os-release"*) echo 'NAME="Ubuntu"' ;;
  *"entrypoint which"*"otel.sh") exit 1 ;;
  inspect*) echo '[{"Config":{"Entrypoint":["/entrypoint.sh"]}}]' ;;
esac
DOCKER
chmod +x "$dir"/docker
echo 'cache_save() { :; }' >"$dir"/github.sh

injected_args() { _otel_inject_docker_args "$dir"/docker run --rm image command 2>/dev/null | tr " " "\n"; }

export GITHUB_ACTIONS=true GITHUB_REPOSITORY=octocat/hello-world GITHUB_RUN_ID=42 OTEL_GITHUB_ACTIONS_RESULTS_URL=http://127.0.0.1:1/ OTEL_SHELL_GITHUB_FUNCTIONS="$dir"/github.sh
secret='secret-runtime-token-value'

# the cache functions and the credentials to save contexts are handed to the container, but never as values
OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN="$secret" injected_args >"$dir"/args
for name in OTEL_GITHUB_ACTIONS=true OTEL_GITHUB_REPOSITORY=octocat/hello-world OTEL_GITHUB_RUN_ID=42 OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN OTEL_GITHUB_ACTIONS_RESULTS_URL; do
  assert_equals 1 "$(grep -cx -- "$name" "$dir"/args)"
done
assert_equals 0 "$(grep -c -- "^GITHUB_" "$dir"/args)"
assert_equals 1 "$(grep -c -- "source=$dir/github.sh,target=$dir/github.sh,readonly" "$dir"/args)"
assert_equals 0 "$(grep -c -- "$secret" "$dir"/args)"

# without credentials there is nothing to hand over
injected_args >"$dir"/args
assert_equals 0 "$(grep -cx -- 'OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN' "$dir"/args)"
assert_equals 0 "$(grep -c -- "github.sh" "$dir"/args)"

# and outside of github actions neither
GITHUB_ACTIONS=false OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN="$secret" injected_args >"$dir"/args
assert_equals 0 "$(grep -cx -- 'OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN' "$dir"/args)"
