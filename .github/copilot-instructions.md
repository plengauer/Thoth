# Thoth - AI Instructions

Thoth brings OpenTelemetry traces, metrics, and logs to two places that are usually blind spots:

- **Shell**: scripts are observed without changing them (besides sourcing one file). Every command becomes a span, and context is propagated into whatever a script calls: other scripts, HTTP requests, containers, ssh, node.js, python, java, ...
- **GitHub**: workflows, jobs, steps, checks, and the repository itself are observed with a set of actions. They are built on top of the shell part.

The result is one package (`opentelemetry-shell` for deb, rpm, and apk) and the actions in this repository. Names used for the same project: Thoth, `opentelemetry-shell`, `opentelemetry-bash`, `opentelemetry-github`.

## File Intros: Read Them First, Keep Them Up To Date

Every file with production code (`src`, `meta`, `actions`) starts with a short intro comment saying what the file does. Read these intros to find your way around before reading entire files.

- **When you change a file, check its intro and adjust it in the same change if it no longer fits.** When you add a file, give it an intro. Files that are pure declarations (`package.json`, `control`, `Dockerfile`, ...) do not need one.
- Keep it to about 3-5 lines, for humans as much as for AI: what it does and why, and how only on a high level.
- Do not mention specific functions, variables, or line numbers. The intro must stay correct when details change.
- It goes to the very top, but after the shebang and file-wide linter directives. Always use line comments, also in python, because some files are embedded into others. For the same reason, never use `%` in the intros in `meta/debian`, they end up in the rpm spec.

## How The Shell Part Works

A script sources the agent. The agent aliases all commands to functions that start a span, run the original command, and end the span. These functions use the API, which sends simple text commands via a named pipe to an SDK process in the background, which exports the data.

Everything is in `src/usr/share/opentelemetry_shell` (`src` mirrors the file system after installation, `src/usr/bin` has mostly symlinks):

| What | Where |
| --- | --- |
| **API**: create spans, metrics, logs, ... manually | `api.sh`, `api.observe.*.sh` (available as `otelapi.sh`) |
| **SDK**: background process around the OpenTelemetry Python SDK | `sdk.py`, dependencies in `src/opt/opentelemetry_shell` |
| **Agent**: automatic instrumentation | `agent.sh` (available as `otel.sh`) |
| **Instrumentations**: special knowledge about a single command | `agent.instrumentation.<command>.sh`, with a directory of the same name for helpers in other languages |
| **Injection**: run something instrumented from the outside | `agent.injection*.sh` (available as `otel4sh`, `otel4netcat`, ...) |

Instrumentations do one or both of these:

- **Describe** a command better than a generic span can, like `curl`, `git`, or `psql` with their semantic conventions.
- **Inject** into child processes to continue the trace there, like `bash`, `sudo`, `docker`, or `ssh`. *Deep injection* does this for other languages (`node`, `python`, `java`).

## How The GitHub Part Works

Everything is in `actions/instrument`. The levels complement each other, share their trace context, and do not report anything twice:

| Level | Goal |
| --- | --- |
| `job` | The most detailed one. Runs as first step inside a job, and observes the job, its steps, and every command within. |
| `workflow` | Runs after a workflow run completed, and rebuilds the run from the GitHub API. Ties jobs together and covers those without job-level instrumentation. |
| `checksuite` | Same idea for checks of external apps, which are not GitHub Actions workflows. |
| `repository` | Metrics about the repository, like changes, branches, contributors, or time to merge. |
| `deploy`, `deploy-local` | Add all of the above to the workflows of a repository and keep them up to date. `deploy-local` only changes files on disk, `deploy` also pushes or opens a pull request. |
| `shared` | Common helpers: configuration, installation, GitHub API. |

Workflows that trigger each other end up in one trace. The context travels via artifacts, the GitHub Actions cache, workflow inputs, or invisible comments in issues and pull requests.

## Everything Else

- `meta`: package metadata and install scripts for deb, rpm, and apk.
- `tests`: tests by category (`unit`, `sdk`, `auto`, `integration`, `performance`, `github`), `run_tests.sh`, and `assert.sh`.
- `demos`, `dashboards`: examples with recorded output, and dashboards for the exported data.
- `.github/workflows`: `test.yml` is the entry point for pull requests and calls `ci.yml`, which calls `build.yml`, `test_shell.yml`, and `test_github.yml`. A change of `VERSION` on `main` triggers `publish.yml`, which creates a release.
- `.github/skills`: detailed guides. Use them when you build, package, write tests, work on instrumentations or actions, or troubleshoot CI.

## Rules

### Shell code

- Code that runs inside an observed script must prefix every command with a backslash (`\cat`, `\grep`), otherwise it calls the aliases and instruments itself.
- It must work in bash, dash, ash, and busybox. Stick to POSIX, unless the file only ever runs in bash.
- Variables are lower case with underscores. Internal functions start with `_otel_`, public ones with `otel_`.
- Prefer piping, and keep dependencies to a minimum. New dependencies must be added to `meta/debian/control`, `meta/rpm/opentelemetry-shell.spec`, and `meta/apk/APKBUILD`.
- Never break the observed script. If something cannot be instrumented, run it untouched.
- Keep code minimal. Besides the intro, only comment what the code cannot say on its own.

### Building and testing

- There is no local build script, `build.yml` is the source of truth. Use the build skill and build only what you need, a deb without node, python, java, and http is enough for most tasks.
- Tests need the package to be installed. Then run `cd tests && bash run_tests.sh bash` (or `dash`, `ash`, `busybox`).
- Never write simulated tests that copy the code under test. If the real code cannot be used, prefer no test.
- Check syntax with `bash -n` and `dash -n`.

### Reviewing

- Do not complain about `OTEL_*` secrets missing in the secret redaction of instrumented workflows.
- `*.lock.yml` files are generated from the `.md` files next to them with `gh aw compile`. Never edit them, and do not flag SHA bumps in them.
