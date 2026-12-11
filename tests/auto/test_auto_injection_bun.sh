# shellcheck shell=bash
if ! type bun; then exit 0; fi
if ! [ -d /usr/share/opentelemetry_shell/agent.instrumentation.node/"$(bun -p process.versions.node | cut -d . -f 1)"/node_modules ]; then exit 0; fi
. ./assert.sh

. otel.sh

bun -e "const child_process = require('child_process'); child_process.exec('echo hello world 0', {}, (error, stdout, stderr) => { console.log(stdout); console.error(stderr); });"
assert_equals 0 $?
span="$(resolve_span '.name == "echo hello world 0"')"
assert_equals "SpanKind.INTERNAL" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals null "$(\echo "$span" | jq -r '.parent_id')"

bun -e "const child_process = require('child_process'); child_process.spawn('echo', [ 'hello', 'world', '1' ], { stdio: 'inherit' });"
assert_equals 0 $?
span="$(resolve_span '.name == "echo hello world 1"')"
assert_equals "SpanKind.INTERNAL" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals null "$(\echo "$span" | jq -r '.parent_id')"

# the injection must also work for the run subcommand, with options in front of it, and for scripts without the subcommand
directory="$(mktemp -d)"
echo "import { spawn } from 'child_process'; spawn('echo', [ 'hello', 'world', '2' ], { stdio: 'inherit' });" >"$directory"/index.ts
bun --no-env-file run "$directory"/index.ts
assert_equals 0 $?
span="$(resolve_span '.name == "echo hello world 2"')"
assert_equals "SpanKind.INTERNAL" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals null "$(\echo "$span" | jq -r '.parent_id')"

bun "$directory"/index.ts
assert_equals 0 $?

# arguments after the script must reach the script untouched
args_file="$(mktemp)"
echo "require('fs').writeFileSync(process.env.ARGS_FILE, process.argv.slice(2).join(','))" >"$directory"/args.js
ARGS_FILE="$args_file" bun run "$directory"/args.js a b
assert_equals 'a,b' "$(cat "$args_file")"
ARGS_FILE="$args_file" bun "$directory"/args.js c d
assert_equals 'c,d' "$(cat "$args_file")"

# programs that are spawned by an absolute path (and not by name through a shell) have to be instrumented as well, e.g., claude spawned by an agent sdk
mkdir "$directory"/bin
# shellcheck disable=SC2016 # single quotes are intentional, the text is meant to be expanded later by the fake claude
printf '#!/bin/sh\necho "$CLAUDE_CODE_ENABLE_TELEMETRY" > "$ARGS_FILE"\n' >"$directory"/bin/claude
chmod +x "$directory"/bin/claude
echo "require('child_process').spawn('$directory/bin/claude', [], { stdio: 'inherit' });" >"$directory"/claude.js
rm -f "$args_file"
ARGS_FILE="$args_file" bun run "$directory"/claude.js
assert_equals 0 $?
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -s "$args_file" ] && break
  sleep 1
done
assert_equals 1 "$(cat "$args_file")"

# the same has to work with the deep instrumentation, which loads the full SDK of the node instrumentation into bun
export OTEL_SHELL_CONFIG_INJECT_DEEP=TRUE
rm -f "$args_file"
ARGS_FILE="$args_file" bun run "$directory"/claude.js
assert_equals 0 $?
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -s "$args_file" ] && break
  sleep 1
done
assert_equals 1 "$(cat "$args_file")"
ARGS_FILE="$args_file" bun run "$directory"/args.js e f
assert_equals 'e,f' "$(cat "$args_file")"
bun -e "const child_process = require('child_process'); child_process.spawn('echo', [ 'hello', 'world', '3' ], { stdio: 'inherit' });"
assert_equals 0 $?
span="$(resolve_span '.name == "echo hello world 3"')"
assert_equals "SpanKind.INTERNAL" "$(\echo "$span" | jq -r '.kind')"
assert_not_equals null "$(\echo "$span" | jq -r '.parent_id')"

rm -rf "$directory" "$args_file"
