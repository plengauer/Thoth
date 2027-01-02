#!/bin/bash
# Asserts the spans that the workflow-level and job-level instrumentation produced for the chain of test workflows in
# tests/github/propagation/workflows (queried from Dynatrace via dtctl, all spans of the test repository).
#
#   assert.sh <spans.json> [--quiet]
#
# The service name (OTEL_SERVICE_NAME) is the same for all test repositories and all runs, it only groups the telemetry in Dynatrace.
# It must never be used here, spans of different tests would influence each other. Spans of a test are told apart by the repository name only.
#
# Exits with 0 if everything holds, with 1 otherwise (and prints every violated assertion unless --quiet).
set -u

file="${1:?usage: assert.sh <spans.json> [--quiet]}"
quiet="${2:-}"
# the trace detail level the test repository was deployed with, it decides which data is expected
level="${TEST_TRACE_DETAIL_LEVEL:-medium}"
case "$level" in low | medium | high | max) ;; *)
  echo "unsupported trace detail level $level" >&2
  exit 2
  ;;
esac

problems="$(jq -r --arg level "$level" '
  # field access that works for flat records ("trace.id") as well as nested ones ({trace: {id}})
  def f($k): .[$k] // (try getpath($k | split(".")) catch null);
  # all ancestors of a span (the span itself included, nearest first), cycle safe
  def ancestors($by; $id):
    [ limit(64; $id | recurse(if . != "" and $by[.] != null then $by[.].parent else empty end) | select(. != "" and $by[.] != null) | $by[.]) ];

  (if type == "array" then . elif type == "object" and has("records") then .records else [.] end
    | map({
        trace: f("trace.id"),
        id: f("span.id"),
        parent: (f("span.parent_id") // ""),
        name: f("span.name"),
        kind: ((f("span.kind") // "") | tostring | ascii_downcase),
        type: f("github.actions.type"),
        event: f("github.actions.event.name"),
        ref: f("github.actions.event.ref.name"),
        conclusion: f("github.actions.conclusion"),
        method: (f("http.request.method") // ""),
        path: (f("url.path") // "")
      })
    | map(select(.id != null and .trace != null))) as $S
  | (reduce $S[] as $s ({}; .[$s.id] = $s)) as $by
  # spans of other workflows of the repository (e.g. copilot-setup-steps) are not subject of the assertions
  | [
      { name: "Relay push to repository dispatch",                event: "push",                jobs: ["prepare", "dispatch-repository"] },
      { name: "Relay repository dispatch to workflow dispatch",   event: "repository_dispatch", jobs: ["dispatch-workflow"] },
      { name: "Relay workflow dispatch to workflow run",          event: "workflow_dispatch",   jobs: ["work"] },
      { name: "Relay workflow run to push",                       event: "workflow_run",        jobs: ["prepare", "push"] },
      { name: "Relay push to issue open",                         event: "push",                jobs: ["create-issue"] },
      { name: "Relay issue open to issue comment",                event: "issues",              jobs: ["comment-issue"] },
      { name: "Relay issue comment to issue close",               event: "issue_comment",       jobs: ["close-issue"] },
      { name: "Relay issue close to pr open",                     event: "issues",              jobs: ["open-pr"] },
      { name: "Relay pr open to pr comment",                      event: "pull_request",        jobs: ["comment-pr"] },
      { name: "Relay pr comment to pr close",                     event: "pull_request_review", jobs: ["close-pr"] },
      { name: "Relay pr close to end",                            event: "pull_request",        jobs: ["observe"] },
      { name: "Relay issue close to renovate",                    event: "issues",              jobs: ["renovate"] },
      { name: "Relay renovate push to end",                       event: "push",                jobs: ["push-observe"] },
      { name: "Relay renovate pr open to pr update",              event: "pull_request",        jobs: ["update-pr"] },
      { name: "Relay renovate pr update to end",                  event: "pull_request",        jobs: ["observe-update"] },
      { name: "Relay push to api commit",                         event: "push",                jobs: ["commit"] },
      { name: "Relay api commit to end",                          event: "push",                jobs: ["finish"] },
      { name: "Relay api commit to plain push",                   event: "push",                jobs: ["plain-push"] },
      { name: "Relay plain push to end",                          event: "push",                jobs: ["observe-latest", "warm-slim", "observe-slim"] },
      { name: "Relay plain push to auto merge",                 event: "push",                jobs: ["auto-merge"] },
      { name: "Relay auto merge to end",                        event: "push",                jobs: ["observe-auto-merge"] },
      { name: "Relay push to release",                            event: "push",                jobs: ["release"] },
      # one run per release, "ref" is the tag of the release, which is the same as its name here
      { name: "Relay release to end",      ref: "relay-assets",   event: "release",             jobs: ["observe-release"] },
      { name: "Relay release to end",      ref: "relay-draft",    event: "release",             jobs: ["observe-release"] }
    ] as $workflows
  | ($workflows | map(.jobs[]) | unique) as $jobnames
  | ($S | map(select((.type == "workflow" and (.name | startswith("Relay "))) or (.type == "job" and ([.name] | inside($jobnames)))))) as $R
  # the propagation points: the workflow span of "to" must descend from the job "job" of the workflow "from", from within the job (with
  # the exception of workflow runs, where the workflow span of the triggering run is the parent).
  # If "request" is given, the direct parent must be the very http request that triggered the workflow ("<method> <path below the repository>", a
  # regular expression). Without it, any span within the job is accepted. A git push is several requests, only the last one (the POST) pushes.
  # The issue and pull request commands of gh use GraphQL, where all requests have the same path.
  | [
      { from: "Relay push to repository dispatch",              to: "Relay repository dispatch to workflow dispatch", job: "dispatch-repository", exact: false, request: "POST /dispatches" },
      { from: "Relay repository dispatch to workflow dispatch", to: "Relay workflow dispatch to workflow run",        job: "dispatch-workflow",   exact: false, request: "POST /actions/workflows/[^/]+/dispatches" },
      { from: "Relay workflow dispatch to workflow run",        to: "Relay workflow run to push",                     job: null,                  exact: true },
      { from: "Relay workflow run to push",                     to: "Relay push to issue open",                       job: "push",                exact: false, request: "POST /git-receive-pack" },
      { from: "Relay push to issue open",                       to: "Relay issue open to issue comment",              job: "create-issue",        exact: false, request: "POST /graphql" },
      { from: "Relay issue open to issue comment",              to: "Relay issue comment to issue close",             job: "comment-issue",       exact: false, request: "POST /graphql" },
      { from: "Relay issue comment to issue close",             to: "Relay issue close to pr open",                   job: "close-issue",         exact: false, request: "POST /graphql" },
      { from: "Relay issue close to pr open",                   to: "Relay pr open to pr comment",                    job: "open-pr",             exact: false, request: "POST /graphql" },
      { from: "Relay pr open to pr comment",                    to: "Relay pr comment to pr close",                   job: "comment-pr",          exact: false, request: "POST /graphql" },
      { from: "Relay pr comment to pr close",                   to: "Relay pr close to end",                          job: "close-pr",            exact: false, request: "POST /graphql" },
      # renovate runs in a container, it pushes a branch (continued by a workflow reacting to the push, keyed by ref and commit) and opens a pull
      # request (continued via the body of the pull request). A workflow of the pull request pushes to the branch again (synchronize).
      { from: "Relay issue comment to issue close",             to: "Relay issue close to renovate",                  job: "close-issue",         exact: false, request: "POST /graphql" },
      { from: "Relay issue close to renovate",                  to: "Relay renovate push to end",                     job: "renovate",            exact: false, request: "POST /git-receive-pack" },
      { from: "Relay issue close to renovate",                  to: "Relay renovate pr open to pr update",            job: "renovate",            exact: false, request: "POST /pulls" },
      { from: "Relay renovate pr open to pr update",            to: "Relay renovate pr update to end",                job: "update-pr",           exact: false, request: "POST /git-receive-pack" },
      # the push of this one is a commit created via the api (tree, commit, ref update), not a git push
      { from: "Relay workflow run to push",                     to: "Relay push to api commit",                       job: "push",                exact: false, request: "POST /git-receive-pack" },
      { from: "Relay push to api commit",                       to: "Relay api commit to end",                        job: "commit",              exact: false, request: "PATCH /git/refs/.+" },
      # nothing but plain git commands in a run step (the credentials for the cache come from the job level instrumentation), the end has one job per runner type
      { from: "Relay push to api commit",                       to: "Relay api commit to plain push",                 job: "commit",              exact: false, request: "PATCH /git/refs/.+" },
      { from: "Relay api commit to plain push",                 to: "Relay plain push to end",                        job: "plain-push",          exact: false, request: "POST /git-receive-pack" },
      # nobody pushes the commit of an auto-merge, it is caused by the status that made the pull request mergeable, so the parent is the workflow run that reported it
      { from: "Relay api commit to plain push",                 to: "Relay plain push to auto merge",                 job: "plain-push",          exact: false, request: "POST /git-receive-pack" },
      { from: "Relay plain push to auto merge",                 to: "Relay auto merge to end",                        job: null,                  exact: true },
      { from: "Relay api commit to plain push",                 to: "Relay push to release",                          job: "plain-push",          exact: false, request: "POST /git-receive-pack" },
      # the parent must be the request that publishes the release, not the one that creates the draft
      { from: "Relay push to release",                          to: "Relay release to end",     ref: "relay-assets",   job: "release",             exact: false, request: "PATCH /releases/[0-9]+" },
      { from: "Relay push to release",                          to: "Relay release to end",     ref: "relay-draft",    job: "release",             exact: false, request: "PATCH /releases/[0-9]+" }
    ] as $edges
  # at the level low the steps are not instrumented (OTEL_GITHUB_INJECT_STEP=FALSE, decorate_action.sh runs the step bare), and the context
  # is injected by the instrumented gh/git/curl calls within the steps. So only the workflow run hop and the auto-merge hop (the workflow span
  # parents to the triggering workflow span, no injection needed) are connected at low, which is expected and observed (9 traces for the 6 workflows).
  # Every other level must connect the whole chain.
  | ($level != "low") as $connected
  | (if $connected then ($S | map(select(.type == "workflow" and .name == "Relay push to repository dispatch")) | .[0].trace) else null end) as $trace
  # spans of commands within steps, i.e. the processes started by a step (curl, git, gh, ...), as opposed to workflow, job, and step spans
  # (not the ones of renovate, which runs a whole application with all of its own processes in a container, which has nothing to do with the detail level of the steps)
  | ($S | map(select(.type == null and ((ancestors($by; .parent) | any(.type == "step")) and (ancestors($by; .parent) | any(.type == "job" and ([.name] | inside($jobnames)))) and (ancestors($by; .parent) | any(.type == "job" and .name == "renovate") | not))))) as $commands
  | (
      if ($S | length) == 0 then "no spans found for the repository"
      else empty end,

      # all workflow spans and job spans are present, and correct
      ( $workflows[] as $w
        | ($S | map(select(.type == "workflow" and .name == $w.name and ($w.ref == null or .ref == $w.ref)))) as $ws
        | (if $w.ref == null then $w.name else "\($w.name)\" of \"\($w.ref)" end) as $title
        | if ($ws | length) != 1 then "workflow span \"\($title)\": expected exactly 1, found \($ws | length)"
          else
            $ws[0] as $x
            | (if $x.event != $w.event then "workflow span \"\($w.name)\": expected event \($w.event), found \($x.event)" else empty end),
              (if $x.conclusion != "success" then "workflow span \"\($w.name)\": expected conclusion success, found \($x.conclusion)" else empty end),
              (if $x.kind != "consumer" then "workflow span \"\($w.name)\": expected kind consumer, found \($x.kind)" else empty end),
              (if $trace != null and $x.trace != $trace then "workflow span \"\($w.name)\": not in the trace of \"Relay push to repository dispatch\" (\($x.trace) vs \($trace))" else empty end),
              ( $w.jobs[] as $jn
                | ($S | map(select(.type == "job" and .name == $jn and .parent == $x.id))) as $js
                | if ($js | length) != 1 then "job span \"\($w.name)\" / \"\($jn)\": expected exactly 1 child of the workflow span, found \($js | length)"
                  else
                    (if $js[0].conclusion != "success" then "job span \"\($w.name)\" / \"\($jn)\": expected conclusion success, found \($js[0].conclusion)" else empty end),
                    (if $js[0].kind != "server" then "job span \"\($w.name)\" / \"\($jn)\": expected kind server, found \($js[0].kind)" else empty end),
                    (if $trace != null and $js[0].trace != $trace then "job span \"\($w.name)\" / \"\($jn)\": not in the trace of \"Relay push to repository dispatch\"" else empty end)
                  end
              )
          end
      ),
      ( $S | map(select(.type == "workflow" and (.name | startswith("Relay ")) and (. as $x | $workflows | any(.name == $x.name and (.ref == null or .ref == $x.ref)) | not)))
        | .[] | "unexpected workflow span \"\(.name)\"" ),
      ( $R | map(select(.type == "job")) | map(select(.parent == "" or $by[.parent] == null or $by[.parent].type != "workflow"))
        | .[] | "job span \"\(.name)\" is not a child of a workflow span" ),

      # all workflow and job spans of the test workflows are in the same trace
      ( ($R | map(.trace) | unique) as $traces
        | if $connected and ($traces | length) != 1 then "expected all spans of the test workflows in exactly 1 trace, found \($traces | length): \($traces | join(", "))" else empty end ),

      # the trace is one tree rooted at the first workflow, nothing is missing in between
      ( if $trace == null then empty
        else
          ($S | map(select(.trace == $trace))) as $T
          | ($T | map(select(.parent == ""))) as $roots
          | ($T | map(select(.parent != "" and $by[.parent] == null))) as $orphans
          | (if ($roots | length) != 1 or $roots[0].name != "Relay push to repository dispatch" or $roots[0].type != "workflow" then "expected exactly 1 root span (workflow \"Relay push to repository dispatch\"), found \($roots | map("\(.type // "span") \"\(.name)\"") | join(", "))" else empty end),
            (if ($orphans | length) > 0 then "\($orphans | length) spans have a missing parent (e.g. \($orphans | .[0:5] | map("\(.type // "span") \"\(.name)\"") | join(", ")))" else empty end)
        end ),

      # every job has steps
      ( $R | map(select(.type == "job")) | .[] as $j
        | if ($S | map(select(.type == "step" and .parent == $j.id)) | length) == 0 then "job span \"\($j.name)\" has no step spans" else empty end ),

      # the trace detail level, thresholds from observed runs within the trace of the test chain (client spans below steps: 14 for medium,
      ( ($commands | map(select(.kind == "client")) | length) as $client
        | ($commands | map(select(.kind == "internal")) | length) as $internal
        | if $level == "low" then (if ($commands | length) > 0 then "trace detail level low, but there are \($commands | length) spans below steps (e.g. \($commands | .[0:5] | map("\(.kind) \"\(.name)\"") | join(", ")))" else empty end)
          else
            (if $client < 10 then "trace detail level \($level), but there are only \($client) client spans below steps (expected at least 10)" else empty end),
            (if $level == "medium" and $internal >= 45 then "trace detail level medium, but there are \($internal) internal spans below steps (expected only a few)" else empty end),
            (if $level == "high" and $internal < 45 then "trace detail level high, but there are only \($internal) internal spans below steps (expected the full process tree)" else empty end),
            (if $level == "max" and $internal < 45 then "trace detail level max, but there are only \($internal) internal spans below steps (expected the full process tree)" else empty end)
          end ),

      # the propagation points
      ( $edges[] | select($connected or .exact) as $e
        | ($S | map(select(.type == "workflow" and .name == $e.from))) as $from
        | ($S | map(select(.type == "workflow" and .name == $e.to and ($e.ref == null or .ref == $e.ref)))) as $to
        | if ($from | length) != 1 or ($to | length) != 1 then empty
          else
            $from[0] as $f | $to[0] as $t
            | ("propagation \"\($e.from)\" -> \"\($e.to)\"" + (if $e.ref == null then "" else " of \"\($e.ref)\"" end)) as $label
            | if $t.parent == "" then "\($label): workflow span has no parent"
              elif $by[$t.parent] == null then "\($label): parent span of the workflow span does not exist"
              elif $e.exact then (if $t.parent != $f.id then "\($label): expected the workflow span of the triggering run as parent" else empty end)
              else
                ancestors($by; $t.parent) as $a
                | (if $t.parent == $f.id or $by[$t.parent].type == "job" then "\($label): parent must be a span within the job \"\($e.job)\", not the workflow or job span itself" else empty end),
                  (if any($a[]; .type == "job" and .name == $e.job and .parent == $f.id) | not then "\($label): parent span does not descend from job \"\($e.job)\" of \"\($e.from)\"" else empty end),
                  (if any($a[]; .id == $f.id) | not then "\($label): parent span does not descend from the workflow span of \"\($e.from)\"" else empty end),
                  ( $by[$t.parent] as $p
                    | if $e.request != null and ($p.kind != "client" or ("\($p.method) \($p.path)" | test("^" + ($e.request | if endswith("/graphql") then . elif endswith("/git-receive-pack") then sub(" "; " /[^/]+/[^/]+") else sub(" "; " (/api/v3)?/repos/[^/]+/[^/]+") end) + "$") | not))
                      then "\($label): expected the request \"\($e.request)\" as direct parent, found \($p.kind) \"\($p.name)\" \($p.path)" else empty end )
              end
          end
      )
    )
' "$file" 2>&1)" || {
  echo "failed to evaluate spans in $file: $problems" >&2
  exit 2
}

if [ -n "$problems" ]; then
  # shellcheck disable=SC2001 # prefixing every line is not what parameter expansion is for
  [ "$quiet" = --quiet ] || { echo "$problems" | sed 's/^/FAIL: /' >&2; }
  if [ "$quiet" != --quiet ]; then
    echo "workflow and job spans found (trace, type, name, event, conclusion, parent):" >&2
    jq -r '(if type == "array" then . elif type == "object" and has("records") then .records else [.] end)[]
      | select(."github.actions.type" == "workflow" or ."github.actions.type" == "job")
      | [."trace.id", ."github.actions.type", ."span.name", ."github.actions.event.name", ."github.actions.conclusion", ."span.parent_id"] | @tsv' "$file" 2>&1 | sort | sed 's/^/  /' >&2
  fi
  exit 1
fi
[ "$quiet" = --quiet ] || echo "all assertions hold"
