---
name: onboard
description: Onboard a GitHub repository to OpenTelemetry with this project (aka Thoth, opentelemetry-github, opentelemetry-shell, opentelemetry-bash). Use when asked to onboard, instrument, or observe a repository. Sets up the exporter configuration and authentication, adds the deploy workflow, and deploys dashboards.
---

# Onboard a Repository to OpenTelemetry for GitHub Actions

The **target repository** is the one the user wants to onboard. This repository (`plengauer/Thoth`) only provides the instrumentation, the documentation, and the dashboards. Make all changes in the target repository, never here.

Work through the three steps in order. Every step is idempotent: check what already exists, and only add what is missing. Never overwrite an existing variable, secret, workflow, or dashboard without asking.

## Ground Rules

### Never Handle Secrets

Tokens, API keys, passwords, and complete header values are secrets.

- Never ask the user to paste a secret into the chat, and never read, print, generate, copy, or store one. This includes reading them from files, shell history, the clipboard, or a web page.
- Let the user enter every secret value themselves, directly into the tool that stores it: an interactive prompt (like `gh secret set NAME --repo OWNER/REPO` without `--body`, run by the user in their own terminal) or the GitHub web page.
  With computer or browser use, you may navigate to the form and fill in the name, then hand over to the user for the value.
- Do not take screenshots or read page content while a secret is visible, for example right after a token was created.
- Verify secrets by their names only.
- If the user pastes a secret into the chat anyway, do not use it. Tell them to rotate it and to enter the new one themselves.

### Use Whatever Tools You Have

This skill is tool agnostic: it describes what to achieve, not which tool to use. Before each step, find out what you can do in your environment. Suggested are `git` and `gh` for everything on GitHub, and `dtctl` for Dynatrace. The commands below are examples with these tools, any other way to reach the same result is just as good:

- Connected GitHub or observability vendor tools (connectors, MCP servers, plugins).
- Installed or installable command line tools (`git`, `gh`, `dtctl`, ...).
- REST APIs, if you have authenticated access to them.
- Computer use or browser use.
- If none of these work, instruct the user: give the exact command or the exact page (URL and fields), wait until they are done, and verify the result as far as you can.

If one option fails, for example because of missing permissions, try the next one. Never silently skip anything; tell the user what is still open.

## Step 1: Configuration

### 1.1 Take Inventory

List, by name (and by value for variables), for example with `gh`:

- Repository variables and secrets (`gh variable list`, `gh secret list`), and organization ones visible to the repository (`GET /repos/{owner}/{repo}/actions/organization-variables` and `.../organization-secrets`).
- All environments (`GET /repos/{owner}/{repo}/environments`, all pages), and the variables and secrets of each (`--env NAME`).

### 1.2 Endpoints

Reuse what already exists. If an endpoint is only stored as a secret, keep it and reference `secrets.*` instead of `vars.*` in step 2. If nothing is configured and the user did not provide anything, ask for one of:

- **Global**: `OTEL_EXPORTER_OTLP_ENDPOINT`, the base URL for all signals. `/v1/traces`, `/v1/metrics`, and `/v1/logs` are appended automatically.
- **Signal specific**: any of `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT`, and `OTEL_EXPORTER_OTLP_LOGS_ENDPOINT`, each the full URL including the path. Signals without an endpoint are not exported.

The default protocol is `http/protobuf`. If the destination only offers gRPC, also set `OTEL_EXPORTER_OTLP_PROTOCOL` to `grpc`.

### 1.3 Register the Variables

Create every endpoint (and protocol) as a repository variable **and** as a variable in every environment of the repository, with the same name. Jobs that declare an `environment` see the environment variables, all others see the repository variables.

```bash
gh variable set OTEL_EXPORTER_OTLP_ENDPOINT --repo OWNER/REPO --body 'https://...'
gh variable set OTEL_EXPORTER_OTLP_ENDPOINT --repo OWNER/REPO --env ENVIRONMENT --body 'https://...'
```

If environments are meant to report to different destinations, ask for the value of each. If an organization variable already provides the right value, do not duplicate it.

### 1.4 Authentication

Ask how the endpoint authenticates, unless it is obvious from the destination or an existing secret. Some endpoints, like an internal collector, need no authentication at all.

- If a secret holding a token or the headers already exists, reuse it. Do not create a second one.
- Otherwise, agree on a name, preferably `OTEL_EXPORTER_OTLP_TOKEN` for a plain token (the header is then built in step 2), or `OTEL_EXPORTER_OTLP_HEADERS` for complete headers (`key=value,key=value`). Signal specific endpoints with different credentials need one secret per signal.
- Have the user set the secret for the repository **and** for every environment, as described in the ground rules. Tell them which permissions the token needs.

```bash
gh secret set OTEL_EXPORTER_OTLP_TOKEN --repo OWNER/REPO                   # run by the user, prompts for the value
gh secret set OTEL_EXPORTER_OTLP_TOKEN --repo OWNER/REPO --env ENVIRONMENT # repeat per environment
```

Common header formats (check the current documentation of the destination if the export is rejected):

| Destination   | Header                        | Note                                                                      |
|---------------|-------------------------------|---------------------------------------------------------------------------|
| Dynatrace     | `authorization=Api-Token ...` | token scopes `openTelemetryTrace.ingest`, `metrics.ingest`, `logs.ingest` |
| Grafana Cloud | `authorization=Basic ...`     | the value is the base64 of `instance-id:token`                            |
| Honeycomb     | `x-honeycomb-team=...`        |                                                                           |
| New Relic     | `api-key=...`                 |                                                                           |
| Other         | `authorization=Bearer ...`    |                                                                           |

### 1.5 Deploy Token

The deploy workflow of step 2 changes workflow files, which the automatic `GITHUB_TOKEN` of GitHub Actions is not allowed to do. It needs a token in the repository secret `DEPLOY_OBSERVABILITY_TOKEN`, unless the repository already has another way to obtain such a token (then use that).

The user creates it and stores it themselves: for example a fine-grained personal access token for the target repository with read and write permissions for contents, pull requests, and workflows.

## Step 2: Deploy Workflow

1. Read the README of this repository (<https://raw.githubusercontent.com/plengauer/Thoth/main/README.md>), section "Automatic Deployment of Workflow-level and Job-level Instrumentations". Use the template found there, not one from memory.
2. Create `.github/workflows/observability_deploy.yml` in the target repository from that template. If a workflow already uses `actions/instrument/deploy`, update that one instead.
3. Adjust the template:
   - Set `branches` to the default branch of the target repository.
   - In `env`, list exactly the variables and secrets that exist after step 1, and nothing else. The deploy fails on empty values. Everything listed there is copied verbatim into all instrumentations.
   - Reference endpoints as `vars`, and build headers from the secrets.

   With a global endpoint and an existing token secret:

   ```yaml
   env:
     OTEL_EXPORTER_OTLP_ENDPOINT: '${{ vars.OTEL_EXPORTER_OTLP_ENDPOINT }}'
     OTEL_EXPORTER_OTLP_HEADERS: 'authorization=Bearer ${{ secrets.TOKEN }}'
   ```

   With signal specific endpoints:

   ```yaml
   env:
     OTEL_EXPORTER_OTLP_TRACES_ENDPOINT: '${{ vars.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT }}'
     OTEL_EXPORTER_OTLP_METRICS_ENDPOINT: '${{ vars.OTEL_EXPORTER_OTLP_METRICS_ENDPOINT }}'
     OTEL_EXPORTER_OTLP_HEADERS: '${{ secrets.OTEL_EXPORTER_OTLP_HEADERS }}'
   ```

   Use the header name and scheme of the destination (see step 1.4) and the actual secret name. If there is no authentication, leave the headers out.

4. Deliver the file. First try to commit it directly to the default branch (usually `main`):

   ```bash
   git add .github/workflows/observability_deploy.yml
   git commit -m 'Deploy OpenTelemetry'
   git push origin HEAD:main
   ```

   If that is not possible, for example because the branch is protected, push to a new branch instead, and open a pull request that is ready for review (not a draft).

   Then try to assign it to the current user and to enable auto-merge. Both are best effort: if either fails, continue and mention it in the wrap up.

   ```bash
   git push origin HEAD:refs/heads/deploy-opentelemetry
   gh pr create --repo OWNER/REPO --base main --head deploy-opentelemetry --title 'Deploy OpenTelemetry' --body 'Adds the workflow that deploys OpenTelemetry instrumentation.'
   gh pr edit deploy-opentelemetry --repo OWNER/REPO --add-assignee @me
   gh pr merge deploy-opentelemetry --repo OWNER/REPO --auto --squash
   ```

   Once the file is on the default branch, the workflow runs and instruments all workflows, either directly or with another pull request named "Deploy OpenTelemetry" that needs to be merged, too.

## Step 3: Dashboards

1. Determine the destination from the endpoint. For example, `*.dynatrace.com` and `*.dynatracelabs.com` are Dynatrace, `*.grafana.net` is Grafana Cloud, `*.honeycomb.io` is Honeycomb, and `*.nr-data.net` is New Relic. If it is unclear, like a collector or a custom domain, ask where the data ends up.
2. Check the `dashboards` directory of this repository (<https://github.com/plengauer/Thoth/tree/main/dashboards>) for a subdirectory for that destination. If there is none, say so and finish.
3. Deploy every dashboard in it that does not exist yet. The file name without extension is the dashboard name. Leave existing ones untouched, unless the user asks for an update.

### Dynatrace

Use [`dtctl`](https://github.com/Dynatrace/dtctl), and consult `dtctl --help` if a command does not behave as written here.

1. Install it if missing (`brew install dynatrace-oss/tap/dtctl`, or see its installation instructions).
2. Log in. The user completes the login in the browser; for a headless setup, they configure a platform token with the scopes `document:documents:read` and `document:documents:write` themselves. The ingest token of step 1 cannot be used for this.

   ```bash
   dtctl auth login --context otel-onboarding --environment 'https://ENVIRONMENT_ID.apps.dynatrace.com' --safety-level readwrite-mine
   ```

   The environment URL is not the OTLP endpoint: `https://ENVIRONMENT_ID.live.dynatrace.com/api/v2/otlp` belongs to `https://ENVIRONMENT_ID.apps.dynatrace.com`. Ask if it cannot be derived.

3. For every dashboard, check whether one with exactly that name exists (`--name` also matches partially), and create it if not.

   ```bash
   dtctl get dashboards --context otel-onboarding --name 'GitHub Health' -o json
   dtctl create dashboard --context otel-onboarding -f 'GitHub Health.json' --name 'GitHub Health'
   ```

## Wrap Up

Report what was configured (names, not secret values), link the commit or pull request and the dashboards, and list everything the user still has to do. Once everything is on the default branch, verify that the "Deploy OpenTelemetry" run succeeded, that later workflow runs do not log export errors, and, if you can query the destination, that data arrives.
