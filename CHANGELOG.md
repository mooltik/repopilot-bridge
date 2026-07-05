# Changelog

## 3.6.9

- Blocked autopilot whitelist bypass via cmd chaining metacharacters (`&&`, `||`, `|`, `;`, `^`, `<`, `>`, `%`): commands like `npm run build && del ...` are no longer permitted.
- `/git/commit` now returns `unstagedByCommit` — a list of files that were staged manually and reset before committing (previously `git reset --` happened silently).
- Command sensitive fragment filters (`password`, `.env`, `id_rsa`, etc.) now match by token boundaries to prevent false positives (e.g. `check_password_policy.py`, `build-environment` are no longer blocked).
- Pre-commit checks are now configurable via the `REPO_TOOLS_PRECHECK_CMD` environment variable (default remains `npm run compile && npm test`).
- Secret scanner no longer triggers on its own markers in `repo_tools.py` (markers are assembled via string concatenation).
- Global exception handler: any unhandled server error returns a structured JSON (`ok`, `detail`, `hint`), is written to audit logs, and does not crash the server.
- `/run` returns a structured error object instead of HTTP 500 if a command is not found (`exitCode: 127`) or is non-executable (`exitCode: 126`).
- `POST /file` and `DELETE /file` return a clear HTTP 409 error if a file is locked or busy.
- `/files/batch-write` validates all file paths prior to writing and returns file-specific errors without leaving partial writes on validation failure.

## 3.6.8

- The API now forbids creating and running helper scripts intended for agent orchestration, commit/check/push, such as `commit2.py` and `push_and_check.py`.
- Helper files are classified as generated and cannot be committed via `/git/commit`.
- The connection prompt and task template explicitly block helper scripts, guiding the agent to use `/run`, `/git/cleanup-generated`, and `/git/commit` instead.

## 3.6.7

- The installer no longer fails when `cloudflared.exe` is already present in `%LOCALAPPDATA%\RepoPilotBridge\bin` and matches the target file.
- Re-running the bootstrap/install script now successfully reuse the installed `cloudflared.exe`.
- PowerShell scripts configure the console codepage to UTF-8 to prevent character encoding issues.

## 3.6.6

- The launcher now prompts for a `Session Title` rather than a `Task Name`: this is purely a label for history and resuming runs.
- The `/health` and `/session` API endpoints explicitly expose `sessionTitle` and `taskNote` so the AI does not mistake the session title for the actual task instructions.
- The connection prompt instructs the agent to wait for a separate message containing the task details instead of starting based only on the session title.
- The task prompt is now a template, allowing the user to paste actual task instructions in a separate block before sending to the AI.

## 3.6.5

- The launcher explicitly prints the tunnel-specific `provider id` adjacent to the tunnel URL.
- Added option `P` to the launcher menu to copy the provider ID.
- The connection prompt explains that an `Allowed base URLs` error indicates a stale provider/credential and requires the new provider ID from the current launch session.

## 3.6.4

- The connection prompt now generates a unique `provider id` based on the active trycloudflare host.
- This bypasses stale credential binding in PromptQL where the old key remains bound to the previous tunnel URL and the proxy rejects the new host.

## 3.6.3

- The launcher accepts direct paths to normal folders.
- If the selected directory does not have a `.git` repository, RepoPilot offers to initialize it with `git init` and creates an empty commit so diffs, branches, and `/git/commit` function properly without manual preparation.

## 3.6.2

- Installation commands in the documentation are switched to release tags to avoid caching issues with `raw.githubusercontent.com/main`.
- `bootstrap-clean.ps1` pulls `bootstrap.ps1` from the release tag and strips the UTF-8 BOM before execution.

## 3.6.1

- `bootstrap.ps1` and `bootstrap-clean.ps1` are saved without a UTF-8 BOM to allow running via `irm ... | iex`.
- `bootstrap-clean.ps1` strips the BOM of the downloaded `bootstrap.ps1` before creating the scriptblock.

## 3.6.0

- Fully internationalized launcher, installer, doctor script, documentation, and examples.
- Installer refactored to eliminate duplicate code paths and register the global `repopilot` CLI command.
- The launcher waits for the local API server to respond before spinning up the Cloudflare Tunnel.
- Installer supports `-Start` flag to install and start with a single command.
- Added `bootstrap.ps1` and `bootstrap-clean.ps1` scripts for one-click installation and cleanup.
- Added root endpoint `/` with standard RepoPilot Bridge status details.
- Updated OpenAPI title and description.
- Added `doctor.ps1 -NoPause` mode for non-interactive diagnostics.
- Python dependencies locked with compatible semantic version ranges.
- Added `CHANGELOG.md` and `CONTRIBUTING.md`.

## 3.5.0

- Added task sessions, audit logs, task reports, secure `/git/commit`, generated file cleanup, and expanded file search/read endpoints.
