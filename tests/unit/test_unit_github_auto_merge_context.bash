# shellcheck shell=bash
set -e
. ./assert.sh

functions="$(pwd)/../actions/instrument/shared/github.sh"
if ! type jq 1>/dev/null 2>/dev/null || ! [ -r "$functions" ]; then exit 0; fi
export GITHUB_REPOSITORY=octocat/hello-world GITHUB_SERVER_URL=https://github.com
. "$functions"

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
export API_DIR="$dir/api"
runs=https://github.com/Octocat/hello-world/actions/runs

# only the requests are replaced, a file per path (without parameters)
gh_curl() {
  local path="${1%%\?*}"
  cat "$API_DIR/$(printf '%s' "${path#/}" | tr / _)".json 2>/dev/null || return 22
}
gh_curl_paginated() { gh_curl "$@"; }
gh_artifact_download() {
  [ "$3" = opentelemetry_workflow_run_"$2" ] || return 1
  mkdir -p "$4"/workflow.context
  echo "run-$1-$2" >"$4"/workflow.context/traceparent
}
cache_restore() {
  local key_dir
  [ "$1" = "${CACHE_KEY:-}" ] || return 1
  key_dir=/tmp/opentelemetry_shell.github.context/"$(printf '%s' "$1" | sha256sum | cut -d ' ' -f 1)"
  mkdir -p "$key_dir"
  echo "cache" >"$key_dir"/traceparent
}
sudo() { "$@"; }

respond() { cat >"$API_DIR/$1".json; }
# an auto-merged pull request at 10:00:30 that requires the status "gate", which was reported by run 1 long ago
reset() {
  rm -rf "$API_DIR"
  mkdir -p "$API_DIR"
  respond commits_merge_pulls <<<'[{"number":7,"node_id":"PR_Abc","merge_commit_sha":"merge","merged_at":"2026-01-01T10:00:30Z","auto_merge":{},"base":{"ref":"release/1"},"head":{"sha":"head"}}]'
  respond rules_branches_release%2F1 <<<'[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"gate"}]}}]'
  respond branches_release%2F1 <<<'{"protection":{"required_status_checks":{"contexts":["classic"]}}}'
  respond issues_7_timeline <<<'[]'
  respond commits_head_check-runs <<<'{"check_runs":[]}'
  statuses "gate success 09:00:00 $runs/1"
  respond actions_runs_1 <<<'{"run_attempt":1}'
  respond actions_runs_2 <<<'{"run_attempt":1}'
}
statuses() { printf '%s\n' "$@" | jq -R 'split(" ") | { context: .[0], state: .[1], created_at: "2026-01-01T\(.[2])Z", target_url: .[3] }' | jq -s . | respond commits_head_statuses; }
check_runs() { printf '%s\n' "$@" | jq -R 'split(" ") | { name: .[0], conclusion: .[1], completed_at: "2026-01-01T\(.[2])Z", details_url: .[3] }' | jq -s '{ check_runs: . }' | respond commits_head_check-runs; }
review() { jq -n --arg state "$1" --arg time "2026-01-01T$2Z" --arg association "$3" --arg body "$4" '[{ event: "reviewed", state: $state, submitted_at: $time, author_association: $association, body: $body, user: { type: "User" } }]' | respond issues_7_timeline; }
resolve() {
  rm -rf "$dir"/output
  if gh_auto_merge_context "${1:-merge}" "${2:-release/1}" "$dir"/output; then cat "$dir"/output/traceparent; else echo none; fi
}

# the last condition was satisfied too long ago, so something unknown caused the merge
reset
assert_equals none "$(resolve)"

# a required status, not the ones after the merge, and not the ones that are not required
reset
statuses "gate success 10:00:31 $runs/3" "other success 10:00:29 $runs/3" "gate success 10:00:27 $runs/2" "gate pending 09:00:00 $runs/1"
assert_equals run-2-1 "$(resolve)"
assert_equals none "$(resolve merge main)"
assert_equals none "$(resolve other)"

# repeating a success does not make anything mergeable
reset
statuses "gate success 10:00:29 $runs/2" "gate success 10:00:20 $runs/1" "gate failure 09:00:00 $runs/2"
assert_equals run-1-1 "$(resolve)"

# a status only knows the run, the attempt is the one that was running at that time
reset
statuses "gate success 10:00:27 $runs/2"
respond actions_runs_2 <<<'{"run_attempt":3}'
respond actions_runs_2_attempts_3 <<<'{"run_started_at":"2026-01-01T11:00:00Z"}'
respond actions_runs_2_attempts_2 <<<'{"run_started_at":"2026-01-01T10:00:00Z"}'
assert_equals run-2-2 "$(resolve)"

# a job is a check run, here the last of the two required ones
reset
check_runs "classic success 10:00:28 $runs/5/job/55" "unrelated success 10:00:29 $runs/6/job/66"
respond actions_jobs_55 <<<'{"run_id":5,"run_attempt":2}'
assert_equals run-5-2 "$(resolve)"

# checks of other apps and runs of other repositories have no context, and nothing earlier must be used instead
reset
statuses "gate success 10:00:20 $runs/1"
check_runs "classic success 10:00:28 https://ci.example.com/1"
assert_equals none "$(resolve)"
check_runs "classic success 10:00:28 https://github.com/someone/else/actions/runs/5/job/55"
assert_equals none "$(resolve)"

# an approval after the checks, with and without a context in its body, and by somebody whose approval does not count
reset
statuses "gate success 10:00:20 $runs/1"
review approved 10:00:28 MEMBER $'looks good\n\n<!-- traceparent=old -->\n\n<!-- traceparent=review tracestate=state -->'
assert_equals review "$(resolve)"
assert_equals state "$(cat "$dir"/output/tracestate)"
review approved 10:00:28 MEMBER 'looks good'
assert_equals none "$(resolve)"
review approved 10:00:28 NONE '<!-- traceparent=review -->'
assert_equals run-1-1 "$(resolve)"
review commented 10:00:28 MEMBER '<!-- traceparent=review -->'
assert_equals run-1-1 "$(resolve)"

# enabling the auto-merge or marking as ready, registered with the number or via GraphQL with the id
reset
for event in auto_squash_enabled:closed:auto_merge_enabled ready_for_review:ready_for_review:ready_for_review; do
  jq -n --arg event "${event%%:*}" '[{ event: $event, created_at: "2026-01-01T10:00:29Z" }]' | respond issues_7_timeline
  action="${event#*:}"
  assert_equals cache "$(CACHE_KEY="opentelemetry context pr ${action%:*} 7" resolve)"
  assert_equals cache "$(CACHE_KEY="opentelemetry context pr ${action#*:} pr_abc" resolve)"
  assert_equals none "$(resolve)"
done

# a merge by hand, and required checks that cannot be read
reset
statuses "gate success 10:00:27 $runs/2"
jq '.[0].auto_merge = null' "$API_DIR"/commits_merge_pulls.json >"$dir"/pulls && mv "$dir"/pulls "$API_DIR"/commits_merge_pulls.json
assert_equals none "$(resolve)"
reset
statuses "gate success 10:00:27 $runs/2"
rm "$API_DIR"/rules_branches_release%2F1.json
assert_equals none "$(resolve)"
