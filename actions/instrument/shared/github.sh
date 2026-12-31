#!/bin/false
# shellcheck shell=bash

# Helpers to talk to GitHub, used by all GitHub instrumentations.
# They cover the REST API (runs, jobs, logs, artifacts, checks, deployments, ...) including pagination and rate limits,
# as well as the GitHub Actions cache to store and look up small entries like trace contexts.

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
    grep '^link: ' "$headers" | cut -d ' ' -f 2- | tr -d ' <>' | tr ',' '\n' |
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
  gh_curl /actions/runs/"$1"/artifacts'?per_page=100&'name="$3" | jq '.artifacts | sort_by(.created_at, .id) | .[0].id' | grep -v '^null$' | xargs -r -I '{}' bash -c 'gh_curl "$@"' bash /actions/artifacts/'{}'/zip --head | tr -d '\r' | grep '^location:' | cut -d ' ' -f 2- | xargs -r wget -q -O "$artifact_filename" && [ -s "$artifact_filename" ] && unzip -o "$artifact_filename" -d "$4" >&2 && status=0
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
