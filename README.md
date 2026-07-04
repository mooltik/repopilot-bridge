# RepoPilot Bridge

**RepoPilot Bridge** is a local, secure bridge between an AI coding agent and your Git repository.

You run RepoPilot Bridge on your machine, select a local project, and the AI agent gets HTTP/OpenAPI access restricted strictly to the selected repository. The agent can read code, write files, run tests/checks, view diffs, clean temporary files, and perform commits via a secure endpoint.

All interfaces, console outputs, prompts, logs, and API messages operate in English. Technical OpenAPI endpoint names remain standard to ensure predictable tool integration.

## Key Features

- Connect a local Git repository to any remote or local AI coding agent.
- Ephemeral Cloudflare Tunnel to expose your local API to external AI services.
- Endpoint authorization secured via custom `X-API-Key` headers.
- Multi-tier operation modes: `Read Only`, `Autopilot`, and `Full`.
- Automatic blocking of sensitive paths like `.env` files, SSH keys, cookies, tokens, and private keys (`.pem`, `.key`, etc.).
- Absolute blocking of out-of-boundary path traversal.
- Absolute blocking of `git push`, remote mutations, and destructive system commands.
- Secure, validated commits via the `/git/commit` endpoint.
- Blocking of unexpected helper/agent scripts (e.g. `commit2.py`, `push_and_check.py`).
- Detailed audit logging, runtime logs, task reports, and environment integrity self-checks (`doctor`).
- Remembers previously linked repository paths.
- Global `repopilot` command for quick access after installation.

## Quick Start

Open PowerShell and execute the one-line command below:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/mooltik/repopilot-bridge/main/bootstrap.ps1 | iex"
```

This bootstrap script downloads RepoPilot Bridge from GitHub, installs Python and all necessary dependencies, configures the global `repopilot` command path, and starts the launcher immediately.

Once installed, future launches are as simple as running:

```powershell
repopilot
```

If your terminal session was not refreshed to recognize the new global command, open a new PowerShell window or execute directly from your repository copy:

```powershell
powershell -ExecutionPolicy Bypass -File .\start.ps1
```

For a clean re-installation:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/mooltik/repopilot-bridge/main/bootstrap-clean.ps1 | iex"
```

For local development execution from this repository:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Start
```

For a comprehensive guide, see [QUICKSTART.md](QUICKSTART.md).

## Operational Modes

### Read Only
The agent is restricted to file and folder reading. Writing files, deleting files, or executing console commands is completely disabled.

### Autopilot
The recommended mode for typical AI agent development. RepoPilot creates a secure development branch prefix `promptql/*`, allowing the agent to modify files, run validation commands, and stage/commit changes via the secure `/git/commit` endpoint. Direct command execution of `git push` is blocked.

### Full
An advanced execution mode within the repository root. This is suitable for complex refactoring/build steps but requires caution, as project-level build or test scripts still run under your user shell environment.

## Connecting Your AI Agent

Upon launch, RepoPilot Bridge prints:
- Tunnel URL
- `X-API-Key`
- Connection Prompts
- Task Templates

The task session title you enter in the console is solely used to label local logs and restore active sessions. Actual task instructions should be sent directly to your AI client or pasted into the task template before initiating.

In PromptQL or any other OpenAPI-compatible agent, configure:
- `base_url`: Tunnel URL
- `api_docs_url`: `<Tunnel URL>/openapi.json`
- Auth Header: `X-API-Key`
- Ensure you input the API key in the secure header field, not as plain text inside prompt messages.

## Diagnostic Checks

Verify installation integrity and dependency health using:

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1
```

To run diagnostics non-interactively (without waiting for keypress):

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1 -NoPause
```

## Storage Locations

- Link repository list: `%APPDATA%\RepoPilotBridge\repos.json`
- App runtime, log history, and python virtualenv: `%LOCALAPPDATA%\RepoPilotBridge`
- Doctor diagnostic reports: `%LOCALAPPDATA%\RepoPilotBridge\doctor`

## Documentation

- [QUICKSTART.md](QUICKSTART.md) — Quick launch guide.
- [SECURITY.md](SECURITY.md) — Security model and restrictions.
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md) — FAQ and error resolutions.
- [CONTRIBUTING.md](CONTRIBUTING.md) — How to contribute.
- [CHANGELOG.md](CHANGELOG.md) — Version history.

## License

See [LICENSE](LICENSE).
