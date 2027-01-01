#!/bin/false
# shellcheck shell=bash

# Helpers to talk to GitHub, used by all GitHub instrumentations.
# They cover the REST API (runs, jobs, logs, artifacts, checks, deployments, ...) including pagination and rate limits,
# as well as the GitHub Actions cache to store and look up small entries like trace contexts.
# They also find out what caused an auto-merge, so that the resulting push can continue its trace.

# The credentials for the actions results service (cache) are only provided to node actions, not to run steps. The job instrumentation (a node action)
# takes them over under these names and exports them for all following steps, containers, and actions. Everything uses these names only.
if [ -z "${OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN:-}" ] && [ -n "${ACTIONS_RUNTIME_TOKEN:-}" ]; then export OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN="$ACTIONS_RUNTIME_TOKEN"; fi
if [ -z "${OTEL_GITHUB_ACTIONS_RESULTS_URL:-}" ] && [ -n "${ACTIONS_RESULTS_URL:-}" ]; then export OTEL_GITHUB_ACTIONS_RESULTS_URL="$ACTIONS_RESULTS_URL"; fi

gh_curl() {
  curl -L --no-progress-meter --fail --retry 16 -H "Authorization: Bearer $INPUT_GITHUB_TOKEN" "${GITHUB_API_URL:-https://api.github.com}/repos/$GITHUB_REPOSITORY$1" "${@:2}"
}
export -f gh_curl

gh_curl_paginated() {
  local headers="$(mktemp)" status=0
  gh_curl "$*"'&page=1' --dump-header "$headers" || status=$?
  {
    grep -i '^link: ' "$headers" | cut -d ' ' -f 2- | tr -d ' <>' | tr ',' '\n' |
      grep 'rel="last"' | cut -d ';' -f1 | cut -d '?' -f 2- | tr '&' '\n' |
      grep '^page=' | cut -d = -f 2 |
      xargs -r seq 2 || true
  } | while read -r page; do echo "$*"'&page='"$page"; done | xargs -r -n 1 bash -ec 'gh_curl "$@"' bash || status=$?
  rm "$headers"
  return $status
}
export -f gh_curl_paginated

gh_rate_limit() {
  curl --no-progress-meter --fail --retry 16 -H "Authorization: Bearer $INPUT_GITHUB_TOKEN" "${GITHUB_API_URL:-https://api.github.com}"/rate_limit
}
export -f gh_rate_limit

gh_ensure_min_rate_limit_remaining() {
  local threshold="$1"
  local delay=1
  while [ "$(gh_rate_limit | jq '.resources.core | .remaining / .limit * 100 | floor')" -lt "$(echo "$threshold" | jq '. * 100 | floor')" ]; do
    sleep "$delay"
    local delay=$((delay * 2))
  done
}
export -f gh_ensure_min_rate_limit_remaining

gh_releases() {
  gh_curl_paginated /releases'?per_page=100'
}
export -f gh_releases

gh_release() {
  local tag="$1"
  if [ "$tag" = main ]; then
    local path=latest
  else
    local path=tags/"$tag"
  fi
  gh_curl /releases/"$path"
}
export -f gh_release

gh_workflow_runs() {
  gh_curl_paginated /actions/runs'?per_page=100'
}
export -f gh_workflow_runs

gh_workflow_run() {
  gh_curl /actions/runs/"$1"/attempts/"$2"
}
export -f gh_workflow_run

gh_head_ref() {
  case "${3:-}" in
    release) echo refs/tags/"$1" ;;
    pull_request*) echo refs/heads/"$1" ;;
    *)
      if [ "$(gh_curl /commits/refs/tags/"$(printf '%s' "$1" | jq -Rr @uri)" -H 'Accept: application/vnd.github.sha' 2>/dev/null)" = "$2" ]; then
        echo refs/tags/"$1"
      else
        echo refs/heads/"$1"
      fi
      ;;
  esac
}
export -f gh_head_ref

gh_workflow_run_logs() {
  wget -q --header="Authorization: Bearer $INPUT_GITHUB_TOKEN" "${GITHUB_API_URL:-https://api.github.com}"/repos/"$GITHUB_REPOSITORY"/actions/runs/"$1"/attempts/"$2"/logs -O "$3"
}
export -f gh_workflow_run_logs

gh_jobs() {
  gh_curl_paginated /actions/runs/"$1"/attempts/"$2"/jobs'?per_page=50'
}
export -f gh_jobs

gh_job() {
  gh_curl /actions/jobs/"$3"
}
export -f gh_job

gh_deployment_environment() {
  local cursor=null response environment
  while [ -n "$cursor" ]; do
    response="$(jq -cn --arg owner "${GITHUB_REPOSITORY%/*}" --arg name "${GITHUB_REPOSITORY#*/}" --arg sha "$1" --argjson cursor "$cursor" '{ query: "query($owner: String!, $name: String!, $sha: GitObjectID!, $cursor: String) { repository(owner: $owner, name: $name) { object(oid: $sha) { ... on Commit { deployments(first: 100, after: $cursor, orderBy: { field: CREATED_AT, direction: DESC }) { pageInfo { hasNextPage endCursor } nodes { environment statuses(first: 100) { nodes { logUrl } } } } } } } }", variables: { owner: $owner, name: $name, sha: $sha, cursor: $cursor } }' |
      curl --no-progress-meter --fail --retry 16 -H "Authorization: Bearer $INPUT_GITHUB_TOKEN" -d @- "${GITHUB_GRAPHQL_URL:-https://api.github.com/graphql}")" || return 1
    environment="$(printf '%s' "$response" | jq -r --arg job "$2" 'first(.data.repository.object.deployments.nodes[]? | select(any(.statuses.nodes[]; (.logUrl // "") | endswith("/job/" + $job))) | .environment) // empty')"
    if [ -n "$environment" ]; then
      echo "$environment"
      return 0
    fi
    cursor="$(printf '%s' "$response" | jq -c '.data.repository.object.deployments.pageInfo | select(.hasNextPage) | .endCursor')"
  done
}
export -f gh_deployment_environment

gh_artifacts() {
  gh_curl_paginated /actions/runs/"$1"/artifacts'?per_page=100'
}
export -f gh_artifacts

gh_artifact_download() {
  local artifact_filename="$(mktemp)" status=1
  # the file must be non-empty: mktemp creates it, so a mere readability check would pass without any download
  # artifact names are NOT unique within a run (concurrent uploads of the same name all succeed), so everybody must agree on the same one: the oldest
  gh_curl /actions/runs/"$1"/artifacts'?per_page=100&'name="$3" | jq '.artifacts | sort_by(.created_at, .id) | .[0].id' | grep -v '^null$' | xargs -r -I '{}' bash -c 'gh_curl "$@"' bash /actions/artifacts/'{}'/zip --head | tr -d '\r' | grep -i '^location:' | cut -d ' ' -f 2- | xargs -r wget -q -O "$artifact_filename" && [ -s "$artifact_filename" ] && unzip -o "$artifact_filename" -d "$4" >&2 && status=0
  rm -f "$artifact_filename"
  return $status
}
export -f gh_artifact_download

# template: https://github.com/actions/toolkit/blob/main/packages/artifact/src/internal/upload/upload-artifact.ts
_gh_results_call() {
  curl -s --fail -H "Authorization: Bearer $OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN" -H 'Content-Type: application/json' -d @- "${OTEL_GITHUB_ACTIONS_RESULTS_URL%/}"/twirp/github.actions.results.api.v1."$1"
}
export -f _gh_results_call

_gh_results_backend_ids() {
  printf '%s' "$OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN" | jq -rR 'split(".")[1] | gsub("-"; "+") | gsub("_"; "/") | @base64d | fromjson | .scp | split(" ")[] | select(startswith("Actions.Results:")) | ltrimstr("Actions.Results:")' | head -n 1
}
export -f _gh_results_backend_ids

_gh_results_upload() {
  curl -s --fail --retry 16 -X PUT -H 'x-ms-blob-type: BlockBlob' "${@:3}" --upload-file "$2" "$1"
}
export -f _gh_results_upload

gh_artifact_upload() {
  local ids="$(_gh_results_backend_ids)" archive="$(mktemp -u).zip" url
  (cd "$(dirname "$4")" && printf '%s\n' "${@:4}" | xargs -d '\n' -n 1 basename | xargs -d '\n' python3 -m zipfile -c "$archive") || return 1
  url="$(jq -cn --arg ids "$ids" --arg name "$3" '($ids | split(":")) as [$run, $job] | { workflow_run_backend_id: $run, workflow_job_run_backend_id: $job, name: $name, mime_type: "application/zip", version: 7 }' | _gh_results_call ArtifactService/CreateArtifact | jq -r 'select(.ok) | .signed_upload_url // .signedUploadUrl // empty')" # the backend does not enforce unique names, so concurrent uploads of the same name all succeed, see gh_artifact_download
  local status=1
  [ -n "$url" ] && _gh_results_upload "$url" "$archive" -H 'Content-Type: application/zip' && jq -cn --arg ids "$ids" --arg name "$3" --arg size "$(stat -c %s "$archive")" --arg hash "sha256:$(sha256sum "$archive" | cut -d ' ' -f 1)" '($ids | split(":")) as [$run, $job] | { workflow_run_backend_id: $run, workflow_job_run_backend_id: $job, name: $name, size: $size, hash: $hash }' | _gh_results_call ArtifactService/FinalizeArtifact | jq -e '.ok' >/dev/null && status=0
  rm -f "$archive"
  return $status
}
export -f gh_artifact_upload

gh_repo_properties() {
  gh_curl /properties/values
}
export -f gh_repo_properties

gh_check_suite() {
  gh_curl /check-suites/"$1"
}
export -f gh_check_suite

gh_check_runs() {
  gh_curl_paginated /check-suites/"$1"/check-runs'?per_page=100'
}
export -f gh_check_runs

cache_restore() {
  local key="$1"
  [ -n "${OTEL_GITHUB_ACTIONS_RESULTS_URL:-}" ] && [ -n "${OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN:-}" ] || return 1
  local encoded_key version response ok url tmpfile
  encoded_key="$(printf '%s' "$key" | jq -Rr @uri)" || return 1
  version="$(curl -sf -H "Authorization: token $INPUT_GITHUB_TOKEN" \
    "${GITHUB_API_URL:-https://api.github.com}/repos/$GITHUB_REPOSITORY/actions/caches?key=$encoded_key" |
    jq -r --arg key "$key" 'first(.actions_caches[] | select(.key == $key) | .version) // empty' 2>/dev/null)" || return 1 # the key is matched as a prefix
  [ -n "$version" ] || return 1
  response="$(curl -sf \
    -H "Authorization: Bearer $OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN" \
    -H "Content-Type: application/json" \
    -d "$(jq -cn --arg k "$key" --arg v "$version" '{"key":$k,"restore_keys":[],"version":$v}')" \
    "${OTEL_GITHUB_ACTIONS_RESULTS_URL%/}/twirp/github.actions.results.api.v1.CacheService/GetCacheEntryDownloadURL" 2>/dev/null)" || return 1
  ok="$(printf '%s' "$response" | jq -r '.ok // false' 2>/dev/null)"
  [ "$ok" = "true" ] || return 1
  url="$(printf '%s' "$response" | jq -r '.signed_download_url // .signedDownloadUrl // empty' 2>/dev/null)"
  [ -n "$url" ] || return 1
  tmpfile="$(mktemp)" || return 1
  wget -qO "$tmpfile" "$url" || {
    rm -f "$tmpfile"
    return 1
  }
  if type zstd >/dev/null 2>&1; then
    sudo tar -C / -P --use-compress-program="zstd -d --long=30" -xf "$tmpfile" || {
      rm -f "$tmpfile"
      return 1
    }
  else
    sudo tar -C / -Pzxf "$tmpfile" || {
      rm -f "$tmpfile"
      return 1
    }
  fi
  rm -f "$tmpfile"
}
export -f cache_restore

# template: https://github.com/actions/toolkit/blob/main/packages/cache/src/cache.ts
cache_save() {
  local key="$1" version="$(printf '%s' "${*:2}" | sha256sum | cut -d ' ' -f 1)" archive="$(mktemp)" url
  # only reading the files may need root (never the upload, which needs the runtime token that sudo does not necessarily preserve)
  local privileged=
  [ "${_GH_CACHE_SAVE_PRIVILEGED:-}" != true ] || privileged=sudo
  # shellcheck disable=SC2016 # the script is meant to be expanded by the inner shell
  printf '%s\n' "${@:2}" | while read -r pattern; do $privileged bash -c 'compgen -G "$1"' _ "$pattern"; done | $privileged xargs -d '\n' -r tar -C / -P --use-compress-program='zstd -T0 --long=30' -cf "$archive"
  url="$(jq -cn --arg key "$key" --arg version "$version" '{ key: $key, version: $version }' | _gh_results_call CacheService/CreateCacheEntry | jq -r 'select(.ok) | .signed_upload_url // .signedUploadUrl // empty')"
  local status=1
  [ -s "$archive" ] && [ -n "$url" ] && _gh_results_upload "$url" "$archive" && jq -cn --arg key "$key" --arg version "$version" --arg size "$(stat -c %s "$archive")" '{ key: $key, version: $version, size_bytes: $size }' | _gh_results_call CacheService/FinalizeCacheEntryUpload | jq -e '.ok' >/dev/null && status=0
  rm -f "$archive"
  return $status
}
export -f cache_save

# like cache_save, but able to read root-owned paths (cache_save itself never uses sudo, so it works for unprivileged users and in containers without sudo)
cache_save_privileged() {
  _GH_CACHE_SAVE_PRIVILEGED=true cache_save "$@"
}
export -f cache_save_privileged

# reads the last context comment from stdin (comments are only ever appended) into one file per field, see the gh and node.js instrumentations
_gh_context_from_body() {
  local comment name value
  comment="$(grep -oE '<!-- (traceparent|tracestate|b3|baggage)=[^>]* -->' | tail -n 1 | tr ' ' '\n' || true)"
  for name in traceparent tracestate b3 baggage; do
    value="$(sed -n "s/^$name=//p" <<<"$comment" | head -n 1)"
    [ -z "$value" ] || printf '%s\n' "$value" >"$1/$name"
  done
}
export -f _gh_context_from_body

# the context of a run of this repository, the attempt is the one of the given job, or without a job, the one that was running at the given time
_gh_context_from_run_url() {
  local url="$1" time="$2" run job='' attempt='' started_at run_dir name
  [[ "${url,,}" =~ ^"${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY,,}"/actions/runs/([0-9]+)(/attempts/([0-9]+))?(/job/([0-9]+))?/?([?#].*)?$ ]] || return 1
  run="${BASH_REMATCH[1]}" attempt="${BASH_REMATCH[3]}" job="${BASH_REMATCH[5]}"
  if [ -n "$job" ]; then
    attempt="$(gh_job "$run" '' "$job" 2>/dev/null | jq -r --argjson run "$run" 'select(.run_id == $run) | .run_attempt // empty')"
  elif [ -z "$attempt" ]; then
    attempt="$(gh_curl /actions/runs/"$run" 2>/dev/null | jq -r '.run_attempt // empty')"
    while [ "${attempt:-1}" -gt 1 ]; do
      started_at="$(gh_workflow_run "$run" "$attempt" 2>/dev/null | jq -r '.run_started_at // empty')"
      [ -n "$started_at" ] || return 1
      [[ "$started_at" > "$time" ]] || break
      attempt=$((attempt - 1))
    done
  fi
  [ -n "$attempt" ] || return 1
  run_dir="$(mktemp -d)"
  if gh_artifact_download "$run" "$attempt" opentelemetry_workflow_run_"$attempt" "$run_dir" 2>/dev/null; then
    for name in traceparent tracestate b3 baggage; do
      [ ! -r "$run_dir"/workflow.context/"$name" ] || cp "$run_dir"/workflow.context/"$name" "$3/$name"
    done
  fi
  rm -rf "$run_dir"
}
export -f _gh_context_from_run_url

_gh_context_from_cache() {
  local dir=/tmp/opentelemetry_shell.github.context/"$(printf '%s' "$1" | sha256sum | cut -d ' ' -f 1)" name
  sudo rm -rf "$dir" 2>/dev/null || true
  if cache_restore "$1" </dev/null >/dev/null 2>&1; then
    for name in traceparent tracestate b3 baggage; do
      ! sudo test -r "$dir/$name" || sudo cat "$dir/$name" | cat >"$2/$name"
    done
  fi
  sudo rm -rf "$dir" 2>/dev/null || true
  sudo rmdir /tmp/opentelemetry_shell.github.context 2>/dev/null || true
}
export -f _gh_context_from_cache

# An auto-merge is caused by whatever satisfied the last condition of the pull request, so this is the context that the resulting push continues.
# Everything that can satisfy a condition is collected with the time it did so, and the last one before the merge is the cause. The merge follows
# within seconds, so if there is a gap, the cause is something that GitHub does not tell (like a resolved conversation), and there is no context.
gh_auto_merge_context() {
  local sha="$1" branch="$2" output_dir="$3" pull number merged_at head_sha encoded_branch rules protection required timeline statuses='[]' check_runs='[]' cause type value time id
  pull="$(gh_curl /commits/"$sha"/pulls 2>/dev/null | jq -c --arg sha "$sha" --arg branch "$branch" 'first(.[] | select(.merge_commit_sha == $sha and .base.ref == $branch and .merged_at != null and .auto_merge != null))')" || return 1
  [ -n "$pull" ] || return 1
  number="$(jq -r .number <<<"$pull")" merged_at="$(jq -r .merged_at <<<"$pull")" head_sha="$(jq -r .head.sha <<<"$pull")"
  # only required checks can be the cause, and without knowing them, any choice would be a guess
  encoded_branch="$(jq -rn --arg branch "$branch" '$branch | @uri')"
  rules="$(gh_curl_paginated /rules/branches/"$encoded_branch"'?per_page=100' 2>/dev/null)" || return 1
  protection="$(gh_curl /branches/"$encoded_branch" 2>/dev/null)" || return 1
  required="$(jq -cn --argjson rules "$(jq -cs add <<<"$rules")" --argjson branch "$protection" '[($rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context), ($branch.protection.required_status_checks.contexts // [])[]] | unique')" || return 1
  timeline="$(set -o pipefail && gh_curl_paginated /issues/"$number"/timeline'?per_page=100' 2>/dev/null | jq -cs 'add | map({ event, state, body, submitted_at, created_at, author_association, user: { type: .user.type } })')" || return 1
  if [ "$required" != '[]' ]; then
    statuses="$(set -o pipefail && gh_curl_paginated /commits/"$head_sha"/statuses'?per_page=100' 2>/dev/null | jq -cs 'add | map({ context, state, created_at, target_url })')" || return 1
    check_runs="$(set -o pipefail && gh_curl_paginated /commits/"$head_sha"/check-runs'?filter=all&per_page=100' 2>/dev/null | jq -cs 'map(.check_runs[]) | map({ name, conclusion, completed_at, details_url })')" || return 1
  fi
  # via files, because the lists can exceed the size limit of arguments
  cause="$(jq -rn --slurpfile timeline <(printf '%s' "$timeline") --slurpfile statuses <(printf '%s' "$statuses") --slurpfile check_runs <(printf '%s' "$check_runs") --argjson required "$required" --arg merged_at "$merged_at" '
    [
      ($timeline[0][]
        | if .event == "reviewed" and .state == "approved" and ((.author_association | IN("OWNER", "MEMBER", "COLLABORATOR")) or .user.type == "Bot") then { time: .submitted_at, type: "body", value: (.body // "") }
          elif .event == "ready_for_review" then { time: .created_at, type: "event", value: "ready_for_review" }
          elif .event // "" | test("^auto_(merge|squash|rebase)_enabled$") then { time: .created_at, type: "event", value: "closed" } # registered like that when enabling
          elif .event == "review_dismissed" then { time: .created_at, type: "unknown", value: "" }
          else empty end),
      # repeating a success changes nothing, so it is the first one since the last time it was anything else
      ($statuses[0] | map(select(.created_at <= $merged_at and (.context | IN($required[])))) | group_by(.context)[]
        | reduce (reverse | sort_by(.created_at))[] as $status (null; if $status.state != "success" then null else . // $status end)
        | select(. != null) | { time: .created_at, type: "run", value: (.target_url // "") }),
      ($check_runs[0] | map(select(.completed_at != null and .completed_at <= $merged_at and (.name | IN($required[])) and (.conclusion | IN("success", "neutral", "skipped")))) | group_by(.name)[]
        | max_by(.completed_at) | { time: .completed_at, type: "run", value: (.details_url // "") })
    ]
    | map(select(.time != null and .time <= $merged_at)) | max_by(.time)
    | select(. != null and ($merged_at | fromdateiso8601) - (.time | fromdateiso8601) <= 60)
    | .type, .time, .value')" || return 1
  [ -n "$cause" ] || return 1
  { read -r type && read -r time && value="$(cat)"; } <<<"$cause"
  mkdir -p "$output_dir"
  case "$type" in
    body) _gh_context_from_body "$output_dir" <<<"$value" ;;
    run) _gh_context_from_run_url "$value" "$time" "$output_dir" ;;
    event)
      _gh_context_from_cache "opentelemetry context pr $value $number" "$output_dir"
      if ! [ -s "$output_dir"/traceparent ] && ! [ -s "$output_dir"/b3 ]; then
        # via GraphQL, the pull request is only known by its id
        id="$(jq -r .node_id <<<"$pull" | tr '[:upper:]' '[:lower:]')"
        _gh_context_from_cache "opentelemetry context pr ${value/#closed/auto_merge_enabled} $id" "$output_dir"
      fi
      ;;
  esac
  [ -s "$output_dir"/traceparent ] || [ -s "$output_dir"/b3 ]
}
export -f gh_auto_merge_context
