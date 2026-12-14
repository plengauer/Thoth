<!-- markdownlint-disable MD013 -->
<!-- markdownlint-disable-next-line MD041 -->
_(This repository is also available under the aliases `opentelemetry-bash`, `opentelemetry-shell`, and `opentelemetry-github`.)_

This project delivers [OpenTelemetry](https://opentelemetry.io/) traces, metrics and logs from shell scripts (sh, ash, dash, bash, busybox, and many other POSIX compliant shells) as well as from GitHub workflows (including shell, node, docker and composite actions). Compared to similar projects, it delivers not just a command-line SDK to create spans manually, but also provides automatic context propagation via HTTP (wget, wget2, curl, and netcat), auto-instrumentation of all available commands, auto-injection into child scripts, into executables using shebangs, and into GitHub actions, as well as automatic log collection from stderr and from GitHub action log commands. Its installable via a debian or rpm package from the releases in this repository, from the apt-repository below, and via distributable GitHub actions for workflow-level and job-level instrumentation. This project is not officially affiliated with the CNCF project [OpenTelemetry](https://opentelemetry.io/).

The project is named after [Thoth](https://en.wikipedia.org/wiki/Thoth), the Egyptian god of (among other things) wisdom, knowledge, and science (aka observability), writing and hieroglyphs (aka shell scripts), and judgment of the dead (aka troubleshooting). Thoth was also a member of the Ogdoad, a group of gods responsible for creating the world (aka probably the original GitHub CI/CD pipeline).

[![Tests](https://github.com/plengauer/Thoth/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/plengauer/Thoth/actions/workflows/test.yml)

# Overview
Check out our detailed [Demos](https://github.com/plengauer/Thoth/tree/main/demos).
A simple command like `curl http://www.google.at` on an AWS EC2 will produce a span like this:
```json
{
    "name": "curl http://www.google.at",
    "context": {
        "trace_id": "0xfecf2bf60c1433a33fc3b3715100f44a",
        "span_id": "0x0441d068e0d7d83a",
        "trace_state": "[]"
    },
    "kind": "SpanKind.CLIENT",
    "parent_id": "0x31877863ebe897a6",
    "start_time": "2024-04-07T15:27:35.230551Z",
    "end_time": "2024-04-07T15:27:35.790162Z",
    "status": {
        "status_code": "UNSET"
    },
    "attributes": {
        "shell.command_line": "curl http://www.google.at",
        "shell.command": "curl",
        "shell.command.type": "file",
        "shell.command.name": "curl",
        "subprocess.executable.path": "/usr/bin/curl",
        "subprocess.executable.name": "curl",
        "network.protocol.name": "http",
        "network.transport": "tcp",
        "http.request.method": "GET",
        "server.address": "www.google.at",
        "url.full": "http://www.google.at",
        "url.path": "/",
        "url.scheme": "http",
        "network.peer.address": "172.217.18.3",
        "network.peer.port": 80,
        "http.request.header.host": [ "www.google.at" ],
        "user_agent.original": "curl/8.2.1",
        "http.request.header.user-agent": [ "curl/8.2.1" ],
        "http.request.header.accept": [ "*/*" ],
        "http.request.header.traceparent": [ "00-fecf2bf60c1433a33fc3b3715100f44a-0441d068e0d7d83a-01" ],
        "http.response.status_code": 200,
        "http.response.header.date": [ "Sun, 07 Apr 2024 15:27:35 GMT" ],
        "http.response.header.expires": [ "-1" ],
        "http.response.header.cache-control": [ "private, max-age=0" ],
        "http.response.header.content-type": [ "text/html; charset=ISO-8859-1" ],
        "http.response.header.content-security-policy-report-only": [ "object-src 'none';base-uri 'self';script-src 'nonce-Z06PcaKXtGYEozZ8RwkRlA' 'strict-dynamic' 'report-sample' 'unsafe-eval' 'unsafe-inline' https: http:;report-uri https://csp.withgoogle.com/csp/gws/other-hp" ],
        "http.response.header.server": [ "gws" ],
        "http.response.header.x-xss-protection": [ "0" ],
        "http.response.header.x-frame-options": [ "SAMEORIGIN" ],
        "http.response.header.set-cookie": [ "AEC=AQTF6HxUMJNiGOP4fGxONroFJ61uidlU9uiGQsHcvRug4cz-d5iOLWCN7Q; expires=Fri, 04-Oct-2024 15:27:35 GMT; path=/; domain=.google.at; Secure; HttpOnly; SameSite=lax" ],
        "http.response.header.accept-ranges": [ "none" ],
        "http.response.header.vary": [ "Accept-Encoding" ],
        "http.response.header.transfer-encoding": [ "chunked" ],
        "http.response.body.size": 11984,
        "pipe.stdin.bytes": 0,
        "pipe.stdin.lines": 0,
        "pipe.stdout.bytes": 18750,
        "pipe.stdout.lines": 16,
        "pipe.stderr.bytes": 391,
        "pipe.stderr.lines": 4,
        "shell.command.exit_code": 0,
        "code.filepath": "./otel_demo_curl.sh",
        "code.lineno": 2,
    },
    "events": [],
    "links": [],
    "resource": {
        "attributes": {
            "telemetry.sdk.language": "shell",
            "telemetry.sdk.name": "opentelemetry",
            "telemetry.sdk.version": "4.2.1",
            "deployment.environment": "development",
            "service.name": "DemoService",
            "cloud.provider": "aws",
            "cloud.platform": "aws_ec2",
            "cloud.account.id": "785162395342",
            "cloud.region": "eu-central-1",
            "cloud.availability_zone": "eu-central-1b",
            "host.id": "i-099942b18fe209756",
            "host.type": "t3.small",
            "host.name": "ip-172-31-41-64.eu-central-1.compute.internal",
            "process.pid": 798293,
            "process.parent_pid": 786902,
            "process.executable.name": "bash",
            "process.executable.path": "/usr/bin/bash",
            "process.command_line": "bash ./otel_demo_curl.sh",
            "process.command": "bash",
            "process.owner": "ubuntu",
            "process.runtime.name": "bash",
            "process.runtime.description": "Bourne Again Shell",
            "process.runtime.version": "5.2.15-2ubuntu1",
            "process.runtime.options": "hB",
            "service.version": "1.0.0",
            "service.namespace": "Demo",
            "service.instance.id": ""
        },
        "schema_url": ""
    }
}
```

## Try For Yourself Locally
For local deployment in a shell script, install as described below. Put the following code at the start of an arbitrary script:
```bash
export OTEL_METRICS_EXPORTER=console
export OTEL_LOGS_EXPORTER=console
export OTEL_TRACES_EXPORTER=console
. otel.sh
```
Finally, run your script and see traces, metrics, and logs printed to stderr. For deployment in GitHub actions, refer to Automatic Instrumentation of GitHub Actions below.

# Security
Since version 3.43.0, this project generates artifact attestations to establish provenance for builds (<a href="https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations/using-artifact-attestations-to-establish-provenance-for-builds">link</a>) to harden against supply chain attacks. Download any build artifact from the repositories above or directly from the releases of this repository and use the following code snippet to verify that the package has indeed been built at this location.
```bash
gh attestation verify ./package.deb -R plengauer/opentelemetry-bash
```

# Documentation
You can either use the fully automatic instrumentation (recommended) or just import the API to do everything manually. In both cases, you can use the API to manually create customized spans and metrics. However, the automatic approach creates rich spans and logs fully automatically. We recommend to use the manual approach only to augment the automatic approach where necessary.

## Automatic Instrumentation of Shell Scrips
This project currently supports and is actively tested on debian-based (Debian and Ubuntu), rpm-based (Fedora, OpenSuse, and Red Hat Enterprise Linux (RHEL)) operating systems, Alpine Linux, as well as on the Windows Subsystem for Linux. The code also works on other Linux-based operating systems, however, there are no readily available installation packages for these systems. Mac-based operating systems are currently not supported. For deployment in GitHub actions, see Automatic Instrumentation of GitHub Actions below. For deployment on other any Linux-based system, install either via
```bash
wget -O - https://raw.githubusercontent.com/plengauer/opentelemetry-shell/main/INSTALL.sh | sh
```
or, for debian-based systems, via
```bash
echo "deb [arch=all trusted=yes] https://plengauer.github.io/Thoth stable main" | sudo tee /etc/apt/sources.list.d/otel.list
sudo apt-get update
sudo apt-get install opentelemetry-shell
```
Note: the apt repo only acts as a facade to offer a better debian-native installation option, internally it redirects the apt client to the releases of this repository.

Import the OpenTelemetry auto instrumentation as well as the API by sourcing the `otel.sh` file. This will both import the API described below (in case you need or want to extend manually) as well as initialize the SDK and the auto instrumentation. No explicit calls to `otel_init` at the start or to `otel_shutdown` at the end of the script are necessary. You can configure the SDK as described <a href="https://opentelemetry.io/docs/languages/sdk-configuration/">here</a>. We recommend not just setting configuration variables, but also exporting them so that automatically injected children inherit the same configuration.
```bash
export OTEL_SERVICE_NAME=Test
export OTEL_RESOURCE_ATTRIBUTES=foo=bar,baz=foo
# TODO more config
. otel.sh
# ...
```

All commands are automatically instrumented to create spans. This includes commands on the `PATH`, as well as all aliases and built-ins. Current limitations are shell functions as well as commands that are called via an absolute or relative path (`/bin/cat` rather than `cat`). For these cases, you can use `otel_observe` described below.
For all commands, attributes of the `shell.*` (describing the command being run), `pipe.*` (describing behavior of stdin, stdout, and stderr), `subprocess.executable.*` (describing the executable being run if any), and `code.*` (describing the location in the script) families are recorded. Additionally, all lines written to stderr are recorded as logs.

If the command is a shell or an executable with a shebang (meaning it itself is script rather a than a binary), OpenTelemetry will be automatically injected into it to continue observation. No setup code or configuration is necessary in these children.
If the command is just a wrapper for another command (e.g., `sudo`, `find`, `xargs`, `parallel`, ...), OpenTelemetry will automatically be injected into the inner command to continue observation as well.
If the command represents communication to a third party service (like a HTTP request via `curl` or `wget`, or `ssh` and also including other commands that use HTTP or `ssh` underneath like `git`, `scp`, `rsync` and others), relevant attributes from the `http.*`, `server.*`, `url.*`, and `network.*` families are added. Additionally, a W3C `traceparent` header, a `b3` header, or both are injected, depending on `OTEL_PROPAGATORS`, and a `baggage` header if `BAGGAGE` is set. or `ssh`, the trace context is passed as environment variables (`TRACEPARENT`/`TRACESTATE`/`B3`/`BAGGAGE`) which the server only accepts if it is configured with `AcceptEnv TRACEPARENT TRACESTATE B3 BAGGAGE`.

Finally, a single root span will be created and activated that represents the script. This span will automatically be deactivated and ended when the script ends.

## Automatic Instrumentation of GitHub Actions
To automatically monitor your GitHub Actions by exporting logs, metrics and traces, this project can be used to instrument at workflow level as well as on job level. The workflow-level instrumentation is deployed as a separate workflow (see below), triggered by `workflow run` events, and uses the GitHub API to create logs, metrics, and spans based on the meta data that GitHub provides. The job-level instrumentation is deployed as the first action within a job definition (see below) and runs on the GitHub runner itself. One can either deploy workflow-level and job-level instrumentation manually by adjusting all workflows, or use a separate deploy workflow to deploy it fully automatically on every change to any GitHub action.

The workflow-level instrumentation is a good starting point to get an overview of the GitHub actions of repository. It can export logs (all logs that GitHub records), metrics (count and duration metrics for workflows, jobs, steps, and actions), as well as spans for workflows, jobs, and steps. However, since it observes any signal only after the fact, it lacks depth and details. The job-level instrumentation can be deployed into any job running on a linux-based runner and exports the same logs, the same metrics for jobs, steps, and actions, and the same traces for jobs and steps. Since it is injected and running inside a job, metrics and spans are richer in details. For example, it can capture detailed input and output parameters to every step, as well as state transitions. Additionally, job-level instrumentation can actually inject into every GitHub step (no matter if its a shell action, node action, docker action, or composite action) and generate detailed traces describing their internal activities. Additionally, measurements are more accurate compared to the workflow-level instrumentation.

Both methods of instrumentation can be combined arbitrarily. Deploying them both at the same time, will combine their advantages without any double recording of any log, metric, trace or span.

### Self Monitoring of GitHub Instrumentations and Data Collection
To steer roadmap and maintenance efforts, job-level and workflow-level instrumentations report high-level usage metrics to the maintainers. This data includes invocation counts of the individual instrumentations and features therein, as well as reusable action names (e.g., `actions/checkout`), runner operating systems (e.g., `ubuntu`), architectures (e.g., `x64`) and types (e.g., `self-hosted`). The data is automatically collected for all repositories that are hosted on GitHub SaaS. For self-hosted GitHub servers, no data at all is collected. In all cases, no workflow data, code, secrets, artifacts, dynamic data or any personal data is collected. This default behavior can be overwritten on job-level and workflow-level instrumentations with the `self_monitoring` and `self_monitoring_anonymize` parameters.

### Automatic Deployment of Workflow-level and Job-level Instrumentations
To automatically deploy workflow-level and job-level instrumentations to all your GitHub actions, copy the following workflow into your `.github/workflows` directory. Make sure, the GitHub token has permissions to push contents or open pull requests (configurable in the repository settings) or specify a token with the correct permissions explicitly with the `github_token` parameter. This workflow will also update instrumentations when a new workflow is created. The configuration in the `env` section will be deployed to all instrumentations.
```yaml
name: 'Deploy OpenTelemetry'

on:
  push:
    branches: main
    paths:
      - .github/workflows/**

jobs:
  deploy:
    runs-on: ubuntu-latest
    concurrency:
      group: otel-deploy-job-${{ github.ref_name }}
    steps:
      - uses: plengauer/Thoth/actions/instrument/deploy@v5
        env:
          OTEL_EXPORTER_OTLP_ENDPOINT: '${{ secrets.OTEL_EXPORTER_OTLP_ENDPOINT }}'
          OTEL_EXPORTER_OTLP_HEADERS: '${{ secrets.OTEL_EXPORTER_OTLP_HEADERS }}'
        with:
          github_token: '${{ secrets.DEPLOY_OBSERVABILITY_TOKEN }}' # TODO configure a token that has permissions to push contents and open pull requests
          job_level_trace_detail_level: medium # one of low, medium, high, or max
```
For workflows with a job that is guaranteed to be the last one of the workflow run (without a matrix and running on an `ubuntu-*` runner, and either the only job of the workflow, or a job with `if: always()` that needs, directly or transitively, all other jobs, which in turn must all run on `ubuntu-*` runners with job-level instrumentation), the deploy workflow sets `is_finally_job: true` on the job-level instrumentation of that job and removes the workflow from the triggers of the workflow-level instrumentation. The job-level instrumentation then runs the workflow-level instrumentation itself at the very end of the job, which saves scheduling a separate job.
This workflow only deploys workflow-level and job-level instrumentations. It does not keep them up to date, for that we recommend to use <a href="https://docs.renovatebot.com/">renovate</a>.

### Manual Deployment of Workflow-level and Job-level Instrumentations
To deploy workflow-level instrumentation, use the code snippet below in a dedicated workflow to run after any other explicitly configured workflow. You can configure the SDK as described <a href="https://opentelemetry.io/docs/languages/sdk-configuration/">here</a> by adding according environment variables. Workflow-level instrumentation can be combined arbitrarily with job-level instrumentation.
```yaml
name: OpenTelemetry
on:
  workflow_run:
    workflows: [Build, Test, Publish] # TODO list the workflows that should be observed
    types:
      - completed
jobs:
  export:
    runs-on: ubuntu-latest
    steps:
      - uses: plengauer/opentelemetry-github/actions/instrument/workflow@v5
        env:
          OTEL_SERVICE_NAME: ${{ secrets.SERVICE_NAME }}
          # ...
```

To deploy job-level instrumentation, add the following step as first in every job you want to observe. You can configure the SDK as described <a href="https://opentelemetry.io/docs/languages/sdk-configuration/">here</a> by adding according environment variables to the setup step. Job-level instrumentation can be combined arbitrarily with workflow-level instrumentation.
```yaml
- uses: plengauer/opentelemetry-github/actions/instrument/job@v5
  env:
    OTEL_SERVICE_NAME: 'Test'
    # ...
- run: ...
```
The job instrumentation's `cache` input (default `true`) enables its dependency and instrumentation cache attempts; it does not grant cache access. GitHub's workflow/job `cache-mode` setting independently controls access: `read` permits restores only, `write-only` permits saves only, and `none` disables both. The effective mode is enforced by GitHub, including for reusable workflows. Cache operations rejected by that policy are treated as unavailable, and installation continues without relying on the cache. Set `cache: 'false'` to disable the instrumentation's cache attempts entirely.
Depending on the actions in use, GitHub `secrets` or other sensitive information could appear in command lines or action inputs/states which may captured as attributes on spans, metrics, or logs recorded by job-level instrumentation. To redact these secrets, use the following parameter to redact their values from any attribute. The value of the parameter must be a `json` object, whereas every value of every field is considered a secret to be redacted. By default, if left unset, the implicit GitHub token is redacted.
```yaml
- uses: plengauer/opentelemetry-github/actions/instrument/job@v5
  with:
    secrets_to_redact: '${{ toJSON(secrets) }}' # Redact all secrets from any attribute, span name, or log body.
```

The workflow-level and job-level instrumentations use <a href="https://docs.github.com/en/actions/security-for-github-actions/security-guides/automatic-token-authentication">automatic token authentication</a>. For private repositories and manual deployment, additional permissions need to be granted.
For private repositories only, one either must set the implicit GitHub token used for automatic token authentication to permissive (via Settings -> Actions -> General -> Workflow Permissions -> Read and Write Permissions) or grant the necessary scopes explicitly in every workflow with the following snippet:
```yaml
permissions:
  actions: read
```
When using automatic deployment, permissions are adjusted automatically.

## Context Propagation

In addition to propagating trace context over HTTP, this project propagates it via environment variables, following the OpenTelemetry specification for <a href="https://opentelemetry.io/docs/specs/otel/context/env-carriers/">Environment Variables as Context Propagation Carriers</a>. This makes it interoperable with any other tool that reads or writes the same variables, for example <a href="https://github.com/tobert/otel-cli">otel-cli</a>.

The propagators are selected with `OTEL_PROPAGATORS`. Supported values are `tracecontext`, `b3` (single header), `baggage`, and `none`. The default is `tracecontext,baggage`. If both `tracecontext` and `b3` are configured, both are written, and on extraction the last one with a valid context wins. Empty entries and duplicates are ignored, and so are unsupported propagators.

Note that `none` (or only `baggage`) disables trace context propagation entirely, including between processes that are both instrumented by this project. Every child script, `sudo`, `xargs`, or other injected subprocess then starts a new trace instead of continuing the trace of its parent, so a single script run is split into many disconnected traces.

| Variable      | Direction                                | Behavior                                                                                                                                                                                                                                 |
|---------------|------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `TRACEPARENT` | read and written with `tracecontext`     | Extracted once at startup. Rewritten whenever a span is activated, so every child process sees the innermost enclosing span as its parent.                                                                                               |
| `TRACESTATE`  | read, passed through with `tracecontext` | Propagated unchanged. This project never adds, removes, or modifies entries.                                                                                                                                                             |
| `B3`          | read and written with `b3`               | Same behavior as `TRACEPARENT`, in the single header B3 format.                                                                                                                                                                          |
| `BAGGAGE`     | passed through with `baggage`            | This project never creates or modifies entries. If set, it is passed on to child processes and as a `baggage` header on outgoing requests. Job-level GitHub Actions instrumentation merges the baggage of the caller into it, see below. |

Context is extracted from the environment when a script starts. If `TRACEPARENT` or `B3` is already set, the root span of the script becomes a child of the incoming span. If it is not set, the script starts a new trace. Context is injected whenever a span is activated, which for automatic instrumentation means once per observed command. A tool invoked by an instrumented script therefore becomes a child of the span for the command that invoked it, not of the script as a whole. If traces are disabled, no trace context is written and any incoming `TRACEPARENT` or `B3` is left untouched. Variables belonging to propagators that are not configured are unset when the API is loaded.

In GitHub actions, job-level instrumentation writes the trace context of the job into `$GITHUB_ENV` before any other step runs, so all subsequent steps inherit it. Steps are additionally wrapped so that each step sees the trace context of its own step span, and each command within a step sees the trace context of its own command span. On runners where the wrapping cannot be installed, steps fall back to the trace context of the job.

```yaml
steps:
  - uses: plengauer/Thoth/actions/instrument/job@v5
    env:
      OTEL_EXPORTER_OTLP_ENDPOINT: ${{ secrets.OTEL_EXPORTER_OTLP_ENDPOINT }}

  - name: Instrument custom build command
    run: otel-cli exec --name build -- make build
```

Note that `otel-cli` defaults to gRPC and does not support the `http/json` protocol, so it needs a compatible endpoint and protocol configuration if the defaults of this project are overridden.

Trace context is also propagated across workflow runs that are triggered by an instrumented `gh` command. For `gh workflow run` and dispatch requests via `gh api`, it is added to the inputs (if the dispatched workflow declares `traceparent`, `tracestate`, `b3`, or `baggage` inputs) or to the client payload of a repository dispatch. For commands that write a body (`gh issue create|comment|edit|close|reopen`, `gh pr create|comment|edit|review|close|reopen`, `gh release create|edit`, and `gh api` requests with a `body` field to the issue, pull request, review, release, and commit comment endpoints), it is appended to the body as an invisible HTML comment like `<!-- traceparent=... tracestate=... b3=... baggage=... -->`. Existing comments are left in place, and the last one in a body is the one that counts. For requests to the REST API (`gh api` and `gh release`), like for dispatches, the context is the one of the HTTP request that writes the body. The other commands write bodies via GraphQL, where that request cannot be told apart from the other GraphQL requests of the same command, so they carry the context of the `gh` command instead. Only bodies that are given explicitly are changed, a body that `gh` would prompt for is left as is. For releases with generated notes (`gh release create --generate-notes` or `--notes-from-tag`, or `generate_release_notes` in the API) without a given body, the comment is passed as the body, and GitHub puts the generated notes after it. The same is done for requests from node.js to the GitHub REST API (`GITHUB_API_URL`), for example by `actions/github-script` or any action or script using Octokit, `fetch`, `undici`, or the `http`/`https` modules, if the request is a `POST`, `PATCH`, or `PUT` of a JSON object with a `body` field (or `generate_release_notes` without a `body`) to the same endpoints. Such requests made with `fetch` are sent with chunked transfer encoding, because their length changes after it has been fixed. With deep instrumentation, the context is the one of the HTTP request span of the instrumentation, otherwise the one of the node.js process. Job-level instrumentation extracts the trace context from dispatch inputs and payloads, and from the last such comment in the body of `issues` and `pull_request`/`pull_request_target` (opened, edited), `issue_comment`, `pull_request_review_comment`, `commit_comment`, `discussion_comment`, and `discussion` (created, edited), `pull_request_review` (submitted, edited), and `release` (published, created, released, prereleased, edited) events. Other actions of these events, like labeling an issue, are not caused by whoever wrote the body, so they are propagated via the cache instead (see below). A workflow run triggered by a `workflow_run` event continues the trace of the triggering workflow run if that run was instrumented at job level, its workflow span becomes a child of the workflow span of the triggering run. Both injection and extraction follow `OTEL_PROPAGATORS`, and extracted values that are not well formed are ignored, because bodies can be written by anyone who can comment. Extracted baggage is merged into a `BAGGAGE` set in the `env` of the workflow or job instead of replacing it, so that both reach the steps. The extracted entries come first, so entries that are set explicitly win on duplicate keys. If the merged value would exceed 8192 bytes, only the explicitly set value is kept.

Pushes and events like assigning or labeling an issue carry no payload for a trace context, so it is passed via the GitHub Actions cache instead. The cache key is always `opentelemetry context <thing> <action> <id>...`, where the thing is what the event is about (`content`, `issue`, or `pr`), the action is what happened to it (`push`, `assigned`, `labeled`, ...), and the ids narrow it down (a commit sha, an issue or pull request number, a login or label name). Ids are lowercased and have blanks replaced by `_`, a leading `@` and a trailing `[bot]` are dropped, and `copilot-swe-agent` is `copilot`. The key does not depend on who or what wrote it, so everything that can see the event can look it up. When an instrumented command in a GitHub Actions job with job-level instrumentation causes such an event and the Actions runtime token is available in the environment (`ACTIONS_RUNTIME_TOKEN` and `ACTIONS_RESULTS_URL`), the context is saved right before it, once per id in the event. Without the token, no context is propagated. This is done for
- `git push` (`content push <sha>`) for every commit that is about to be pushed (the source of each refspec, the current branch without a refspec, or all branches with `--all`). Dry runs, deletions, and mirror pushes save nothing.
- `gh issue edit` (`issue assigned|unassigned|labeled|unlabeled <number> <login|label>`), `gh issue close|reopen` (`issue closed|reopened <number>`), `gh pr edit` (additionally `pr review_requested|review_request_removed <number> <login>`), `gh pr close|reopen|merge|ready` (`pr closed|reopened|ready_for_review|converted_to_draft <number>`), and `gh api` requests to the labels, assignees, requested reviewers, and state endpoints of an issue or pull request. The issue or pull request must be given by number or URL and be in the repository of the job, because the context is looked up there. Issues and pull requests share their numbers, so where the API does not tell them apart, the context is saved for both.
- requests from node.js to the same REST endpoints (`actions/github-script`, Octokit, `fetch`, `undici`, `http`/`https`), with the context of the request.

A workflow run with job-level instrumentation looks up the entry for what triggered it and continues that trace, just like it would for a dispatch. This is done for `push` events (`content push <GITHUB_SHA>`), for `pull_request` and `pull_request_target` events with the action `synchronize` (`content push <head sha>`), for `check_suite` events (the head commit of the suite), and for `issues`, `pull_request`, and `pull_request_target` events with the actions `assigned`, `unassigned`, `labeled`, `unlabeled`, `review_requested`, `review_request_removed`, `closed`, `reopened`, `ready_for_review`, and `converted_to_draft`. Caches are scoped to branches, so this only works if the saving job runs on the branch of the reading workflow run or on the default branch. Entries cannot be overwritten, so the first context saved for a key stays, for example when the same label is added to an issue twice. Also note that pushes and changes with the default `GITHUB_TOKEN` do not trigger workflows at all.

Workflow runs that GitHub creates itself (for example the coding agent, code scanning, or dependency graph runs, which have the event `dynamic`) have no job-level instrumentation, so the workflow-level instrumentation does the best it can if job-level instrumentation did not resolve a trace for the run. The run only tells its event, its head commit, its pull requests, and when it was created, so it prefers what carries the context in a body and only then falls back to the cache. In this order, it tries the body of the issues and pull requests that were created around the time the run was created (up to two minutes before, restricted to the pull requests of the run if there are any), the cache keys of what happened to issues and pull requests around that time (closest first, same restriction), the cache key of the head commit of the run, and finally the body of the pull requests of the run, whatever their age. The first context that is found becomes the parent of the workflow span. This is a guess, and it is only as good as the timing of the events: it can be wrong if several things happened to the same repository within a few seconds.

Environment variables are visible to other processes, and to other users with sufficient permissions. This project copies the trace context into child processes, into containers started by instrumented `docker` commands, across `sudo`, and into `$GITHUB_ENV`. Trace context itself is not sensitive, but this is a reason not to place sensitive information into `TRACESTATE`.

## Manual Instrumentation
Import the API by referencing the `otelapi.sh` file. This is only necessary if you do not choose a fully automatic approach described above. In case you use automatic instrumentation, the API will be imported automatically for you.
The SDK needs to be initialized and shut down manually at the start and at the end of your script respectively. All config must be set before the call to `otel_init`. You can configure the underlying SDK with the same variables as any other OpenTelemetry SDK as described <a href="https://opentelemetry.io/docs/languages/sdk-configuration/">here</a>. We recommend not just setting the environment variables, but also exporting them so that automatically injected children inherit the same configuration.
```bash
export OTEL_SERVICE_NAME=Test
export OTEL_RESOURCE_ATTRIBUTES=foo=bar,baz=foo
# TODO more config
. otelapi.sh

otel_init
# ... 
otel_shutdown
```

## Configuration
You can configure the underlying SDK with the same variables as any other OpenTelemetry SDK as described <a href="https://opentelemetry.io/docs/languages/sdk-configuration/">here</a>. Currently only the `otlp`, `console`, and `none` exporters are supported. For the `otlp` exporter, the protocols `http/protobuf` (default), `http/json`, and `grpc` are supported via `OTEL_EXPORTER_OTLP_PROTOCOL` (or the signal specific `OTEL_EXPORTER_OTLP_{TRACES,METRICS,LOGS}_PROTOCOL`). The `grpc` protocol is only available on `x86_64` and `aarch64`, because the gRPC library does not provide pre-built packages for other architectures. In addition to that, use the following environment variables to further configure behavior of this project:

| Variable                                    | Values          | Default                                      | Description                                                                                 | State        |
|---------------------------------------------|-----------------|----------------------------------------------|---------------------------------------------------------------------------------------------|--------------|
| OTEL_SHELL_CONFIG_OBSERVE_PIPES             | `TRUE`, `FALSE` | `TRUE` for GitHub Actions, `FALSE` otherwise | Count bytes and lines on stdout, and stderr and add counts as attributes on spans.          | stable       |
| OTEL_SHELL_CONFIG_OBSERVE_PIPES_STDIN       | `TRUE`, `FALSE` | `FALSE`                                      | Count bytes and lines on stdin and add counts as attributes on spans.                       | unsafe       |
| OTEL_SHELL_CONFIG_MUTE_INTERNALS            | `TRUE`, `FALSE` | `FALSE`                                      | Only create `SERVER`, `CONSUMER`, `CLIENT` and `PRODUCER` spans, mute all `INTERNAL` spans. | stable       |
| OTEL_SHELL_CONFIG_MUTE_BUILTINS             | `TRUE`, `FALSE` | `TRUE` for GitHub Actions, `FALSE` otherwise | Do not create spans for built-in commands like `echo`, `printf`, `[`, ...                   | stable       |
| OTEL_SHELL_CONFIG_INJECT_DEEP               | `TRUE`, `FALSE` | `TRUE` for GitHub Actions, `FALSE` otherwise | Inject native OpenTelemetry into scripting languages like node.js, python or java.          | stable       |
| OTEL_SHELL_CONFIG_INSTRUMENT_ABSOLUTE_PATHS | `TRUE`, `FALSE` | `FALSE`                                      | Create spans for commands with an absolute path to the executable.                          | experimental |
| OTEL_SHELL_CONFIG_OBSERVE_SIGNALS           | `TRUE`, `FALSE` | `TRUE` for GitHub Actions, `FALSE` otherwise | Create events for received signals.                                                         | stable       |
| OTEL_SHELL_CONFIG_OBSERVE_SUBPROCESSES      | `TRUE`, `FALSE` | `TRUE` for GitHub Actions, `FALSE` otherwise | Create additional minimal spans for all indirect subprocesses.                              | stable       |

Flags that are marked as `stable` are tested and verified in tests and real-world scenarios. Flags marked as `experimental` are new features that are tested but still lack long-term verification in real-world applications. They will eventually reach `stable` or `unsafe`. Flags marked as `unsafe` have implicit assumptions about the nature of the instrumented scripts and will therefore never reach `stable`.

## Limitations

While OpenTelemetry for shell provides comprehensive automatic instrumentation, there are some technical limitations to be aware of:

### Shell Functions
By design, shell functions are not automatically instrumented. The aliasing mechanism used for auto-instrumentation only works for external commands, built-ins, and aliases, but cannot intercept function calls within the shell's execution context.

**Workaround:** Use `otel_observe` to manually instrument function calls where observability is needed.

### Absolute and Relative Path Commands
Commands called via absolute or relative paths (e.g., `/bin/cat` or `./mycommand`) are not automatically instrumented by default. The auto-instrumentation mechanism relies on command name resolution through the shell's normal lookup process, which bypasses aliasing for explicit paths.

**Workaround:** Use `otel_observe` to manually instrument these commands, or enable `OTEL_SHELL_CONFIG_INSTRUMENT_ABSOLUTE_PATHS=TRUE` (experimental) to instrument them automatically.

### Shell Functions Without the `function` Keyword
Shell functions can be defined in two ways: using the `function` keyword (`function mycommand() { ... }`) or without it (`mycommand() { ... }`). When a function is defined without the `function` keyword and its name collides with an actual command on the system (e.g., defining `curl() { ... }` when `/usr/bin/curl` exists), the instrumentation system may not correctly distinguish between the function and the command. This is because the aliasing mechanism used for auto-instrumentation relies on command type detection, which can be ambiguous in these cases.

**Workaround:** Use the `function` keyword when defining functions, or choose function names that don't collide with system commands. Alternatively, use `otel_observe` to manually instrument the function calls.

### File Descriptor Conflicts
The instrumentation uses file descriptor 7 as a communication channel to the OpenTelemetry SDK backend. If your script explicitly uses file descriptor 7 for its own purposes (e.g., `exec 7>myfile.txt`), this will interfere with OpenTelemetry's internal communication and may cause telemetry data to be lost or written to the wrong location.

**Workaround:** Avoid using file descriptor 7 in your scripts. If you must use a specific file descriptor, choose a different number (e.g., 8, 9, or higher). You can also override the file descriptor used by OpenTelemetry by setting the `OTEL_REMOTE_SDK_FD` environment variable to a different number before sourcing the instrumentation.

### Restricted Mode
Shells running in restricted mode (`set -r`) are not supported. The instrumentation requires the ability to modify the shell environment, set aliases, and execute arbitrary commands, which are prohibited in restricted mode.

### PID Tracking for Background Processes
When commands are instrumented, they are wrapped in shell functions rather than being executed directly. This means that if you save the PID of a background process (using `$!`) and later try to kill it, you may end up killing the instrumentation wrapper subshell instead of the actual command. This can result in the command continuing to run even though you attempted to terminate it.

**Workaround:** Instead of relying on `$!` immediately after launching a background command, use `ps` and `grep` to find the actual process by its command name and then use `kill <PID>` with the specific numeric PID. For example: `pid=$(ps -o pid,comm | grep mycommand | grep -v grep | awk '{print $1}')` followed by `kill $pid`. Alternatively, implement proper process tracking using PID files or other inter-process communication mechanisms.

## Traces
The API described below is for manually creating and customizing spans. We recommend to do this only if the automatic instrumentation is not sufficient.

### Spans
Create spans with a span kind (`SERVER`, `CONSUMER`, `CLIENT`, `PRODUCER`, `INTERNAL`) and an arbitrary name. The returned span handle is used to end the span and to customize it (see below). The span handle is similar to a file descriptor. It is only valid within this process and used for subsequent calls for customization. It is not the actual span ID.
```bash
span_handle="$(otel_span_start INTERNAL my span)"
# ... 
otel_span_end "$span_handle"
```

Creating a span alone will not make new spans its children (see span activation below). Start and end time of the span as well as its parent (if another span is currently active) is automatically recorded.

### Span Attributes
Customize your spans by manually setting span attributes with the span handle. This is only possible between `otel_span_start` and `otel_span_end` for the respective span handle. Valid types are `string`, `int`, `float`, and `auto`. The `auto` type will try to guess the type based on the value.
```bash
otel_span_attribute "$span_handle" key=value
otel_span_attribute_typed "$span_handle" string foo=bar
otel_span_attribute_typed "$span_handle" int numberkey=0
```

### Span Events
Customize your spans by manually adding span events with the span handle. This is only possible between `otel_span_start` and `otel_span_end` for the respective span handle. Valid types for event attributes `string`, `int`, `float`, and `auto`. The `auto` type will try to guess the type based on the value.
```bash
event_handle="$(otel_event_create "my event")"
otel_event_attribute "$event_handle" key=value
otel_event_attribute_typed "$event_handle" string foo=bar
otel_event_add "$event_handle" "$span_handle"
```

### Span Links
Customize your spans by manually adding span links to other spans. This is only possible between `otel_span_start` and `otel_span_end` for the respective span handle. Valid types for link attributes `string`, `int`, `float`, and `auto`. The `auto` type will try to guess the type based on the value.
```bash
link_handle="$(otel_link_create "$foreign_traceparent" "$foreign_tracestate" "$foreign_b3")" # the third argument is optional
otel_link_attribute "$link_handle" key=value
otel_link_attribute_typed "$link_handle" string foo=bar
otel_link_add "$link_handle" "$span_handle"
```

### Span Error
Customize your spans by marking them as failed. This is only possible between `otel_span_start` and `otel_span_end` for the respective span handle.
```bash
otel_span_error "$span_handle"
```

### Span Restart and Cancel
Sometimes the context of a span is needed before the operation it represents actually starts, e.g., to hand it to a remote system. Create the span early, use its context, and then either move its start time to the actual start of the operation or throw the span away if the operation never happens. Both are only possible between `otel_span_start` and `otel_span_end` for the respective span handle. A cancelled span is never exported and its handle must not be used afterwards. Please note, that context that was already handed out will then refer to a span that does not exist.
```bash
span_handle="$(otel_span_start CLIENT my span)"
# ... hand out the context of the span, prepare the operation
otel_span_restart "$span_handle" # the span starts now (an optional @timestamp can be passed as second argument)
# ... run the operation
otel_span_end "$span_handle"

span_handle="$(otel_span_start CLIENT my other span)"
otel_span_cancel "$span_handle" # the span is dropped without being exported
```

### Span Activation
Customize your spans by marking them as failed. This is only possible between `otel_span_start` and `otel_span_end` for the respective span handle. Please note, that `span_start` does not automatically activate a span, nor does `span_end` automatically deactivate it.
```bash
otel_span_activate "$span_handle"
# ... all spans created here will be children of the activated span
otel_span_deactivate
```

The trace context of a span can be retrieved from its handle in either format.
```bash
traceparent="$(otel_span_traceparent "$span_handle")"
b3="$(otel_span_b3 "$span_handle")"
```

### Semi-automatic Spans
The easiest way to create a span manually and fill it with some simple default attributes is to use the command `otel_observe`. This command acts as a wrapper for the given command. It first starts an `INTERNAL` span with the command as name, records some default attributes, activates the span (in case the command in turn creates spans), and then runs the command. After the command terminates, it deactivates the span and ends it. The automatically recorded attributes are of the `shell.*`, `pipe.*`, and `subprocess.executable.*` families. All lines, written to stderr will be recorded as logs. The command is fully transparent in its behavior, i.e., stdin, stdout, and stderr of the wrapped command are piped to the caller accordingly, and the command exits with the same exit code as the wrapped command does.
```bash
otel_observe cat file.txt
```

Please note, that this command will not perform injection or context propagation. This can only be done via the fully automatic approach described above.

## Metrics
To record metric data points, first create a new counter with a type, name, unit, and description. Valid types are `counter`, `up_down_counter`, `gauge`, and `histogram` as well as `observable_counter`, `observable_up_down_counter`, and `observable_gauge`. Then create an observation with the amount and arbitrary attributes. The observable counters will continuously report every observation until its replaced with another observation with the same attribute values. The returned counter handle is used to observe data points and their attributes. Valid observation attribute types are `string`, `int`, `float`, and `auto`. The `auto` type will try to guess the type based on the value.
```bash
counter_handle="$(otel_counter_create up_down_counter my.metric MB 'this is an example metric')"
observation_handle="$(otel_observation_create 5)"
otel_observation_attribute "$observation_handle" key=value
otel_observation_attribute_typed "$observation_handle" string foo=bar
otel_counter_observe "$counter_handle" "$observation_handle"
observation_handle="$(otel_observation_create -3)"
otel_observation_attribute "$observation_handle" key=value
otel_observation_attribute_typed "$observation_handle" string foo=bar
otel_counter_observe "$counter_handle" "$observation_handle"
```

For histograms, you can optionally specify explicit bucket boundaries as a comma-separated list of values as an additional parameter after the unit. Currently, histograms use default buckets; explicit bucket boundary configuration via Views is planned for a future enhancement:
```bash
# Histogram without explicit buckets (uses defaults)
histogram_handle="$(otel_counter_create histogram my.duration.histogram ms '' 'this is a histogram metric')"
observation_handle="$(otel_observation_create 2.5)"
otel_observation_attribute "$observation_handle" operation=fetch
otel_counter_observe "$histogram_handle" "$observation_handle"

# Histogram with explicit buckets (parameter accepted for future use)
histogram_handle="$(otel_counter_create histogram my.duration.histogram ms '0.1,0.5,1.0,5.0,10.0' 'histogram with explicit buckets')"
observation_handle="$(otel_observation_create 2.5)"
otel_counter_observe "$histogram_handle" "$observation_handle"
```

## Logs
As of now, there is no way to manually record logs. Logs, i.e., lines that are written to stderr, are recorded automatically when using auto-instrumentation and when using `otel_observe` as described above.

# Performance
Every command executed in an automatically instrumented script produces a small amount of constant overhead. This is usually not a problem, especially in traditional scripts where the heavy lifting is done within external processes and not in the script itself.

When a script is instrumented for the first time, instrumenting will cause some additional overhead. To speed up subsequent invocations of the same script, an instrumentation cache is created. The cache will be invalidated if the script changes or additional executables are installed on the system and will be automatically rebuilt on the next invocation of the script.

# Extension to Semantic Conventions
This projects adheres to the <a href="https://opentelemetry.io/docs/specs/semconv">OpenTelemetry Semantic Conventions</a>, but it also defines a number of shell-specific extensions.

## Shell Commands

| Attribute               | Type   | Description                                                                                     | Examples                                          |
|-------------------------|--------|-------------------------------------------------------------------------------------------------|---------------------------------------------------|
| shell.command_line      | string | The full command line as it appears in the script, with all variables resolved to their values. | `echo hello world`, `/bin/cat file.txt`           |
| shell.command           | string | The 0-th string of the command line.                                                            | `echo`, `/bin/cat`                                |
| shell.command.name      | string | The 0-th string of the command line resolved to its name only.                                  | `echo`, `cat`                                     |
| shell.command.type      | string | The type of the command.                                                                        | `file`, `builtin`, `function`, `alias`, `keyword` |
| shell.command.exit_code | int    | The exit code of the command.                                                                   | `0`, `1`, `127`                                   |

## Pipes

| Attribute         | Type | Description                                   | Examples |
|-------------------|------|-----------------------------------------------|----------|
| pipe.stdin.bytes  | int  | The number of bytes read from stdin (fd 0).   | `0`      |
| pipe.stdin.lines  | int  | The number of lines read from stdin (fd 0).   | `0`      |
| pipe.stdout.bytes | int  | The number of bytes written to stdout (fd 1). | `0`      |
| pipe.stdout.lines | int  | The number of lines written to stdout (fd 1). | `0`      |
| pipe.stderr.bytes | int  | The number of bytes written to stderr (fd 2). | `0`      |
| pipe.stderr.lines | int  | The number of lines written to stderr (fd 2). | `0`      |

## SSH
These attributes are set when the script is called via an SSH connection.

| Attribute | Type   | Description                                           | Examples  |
|-----------|--------|-------------------------------------------------------|-----------|
| ssh.ip    | string | The IP address of the ssh daemon used for connecting. | `1.1.1.1` |
| ssh.port  | int    | The port of the ssh daemon used for connecting.       | `1.1.1.1` |

## Debian
These attributes are set when the script is a debian package maintainer script (`preinst`, `postinst`, `prerm`, `postrm`)

| Attribute              | Type   | Description                 | Examples              |
|------------------------|--------|-----------------------------|-----------------------|
| debian.package.name    | string | The name of the package.    | `opentelemetry-shell` |
| debian.package.version | string | The version of the package. | `1.2.3`               |
