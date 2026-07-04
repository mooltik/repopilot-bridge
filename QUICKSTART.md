# Quick Start

## 1. Installation

Open PowerShell and execute:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/mooltik/repopilot-bridge/main/bootstrap.ps1 | iex"
```

The command will download RepoPilot Bridge from GitHub, check for Python, Git, cloudflared, Node.js/npm, and Python dependencies. If any dependencies are missing, the installer will ask for permission to install them via `winget`, and then immediately start RepoPilot Bridge.

## 2. Launching

To launch the tool in the future, simply run:

```powershell
repopilot
```

Alternatively:

```powershell
powershell -ExecutionPolicy Bypass -File .\start.ps1
```

For typical development workflows, choose `Autopilot` mode.

## 3. Adding a Project

Select `N` (New) in the launcher and paste the absolute path to your local Git repository. Successfully added projects are stored in:

```text
%APPDATA%\RepoPilotBridge\repos.json
```

## 4. Connecting Your AI Agent

The launcher will display the tunnel URL, `X-API-Key`, connection prompts, and task templates.

Copy the connection prompt into PromptQL or another OpenAPI-compatible client. Always input the API key in the secure integration fields, never in plain chat messages.

The session title you specify in RepoPilot is only used for local task history. Write your actual task instructions in a separate message to your AI client, or paste them into the task template before sending.

## 5. Working with the Agent

In `Autopilot` mode, the agent can read and modify files, run tests, clean generated files, and commit changes via the secure `/git/commit` endpoint.

Direct execution of `git push` is blocked.

## 6. Diagnostic Verification

Validate environment integrity and dependency health using:

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1
```

## 7. Clean Re-installation

To completely reinstall the bridge:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/mooltik/repopilot-bridge/main/bootstrap-clean.ps1 | iex"
```
