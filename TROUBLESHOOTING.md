# Troubleshooting

## HTTP 401

Invalid `X-API-Key`.

Copy the key from the launcher again and reconnect the integration. Do not send the key as a plain message in the chat.

## HTTP 403

Action blocked by RepoPilot policy.

Common reasons:

- safe review (read-only) mode is selected;
- attempt to read `.env` or another sensitive file;
- the path is outside the selected repository;
- the agent is trying to perform a direct `git commit` instead of `/git/commit`;
- the agent is trying to perform `git push`;
- the command is not allowed in `Autopilot` mode.

## HTTP 530 / Cloudflare 1033

The tunnel URL has expired or the local server/tunnel is not running.

Restart RepoPilot Bridge and update the OpenAPI integration with the new tunnel URL.

## AI agent asks for confirmation on every HTTP call

For the `repo-tools` integration, select permanent permission in the current chat/project if your AI tool supports it.

## The tunnel URL changes constantly

Quick Cloudflare tunnels are temporary. This is normal. Each new launch will generate a new URL, which needs to be updated in the integration settings.

## Server started, but AI tool does not connect

Make sure both windows are open:

- `RepoPilot: server`;
- `RepoPilot: tunnel`.

Also, make sure the integration specifies:

- `base_url`: tunnel URL without `/openapi.json`;
- `api_docs_url`: tunnel URL + `/openapi.json`;
- auth header: `X-API-Key`.

## The `repopilot` command is not found

After installation, open a new PowerShell window. If that doesn't work, run:

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RepoPilotBridge\bin\repopilot.ps1"
```

## Doctor check fails

Run:

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1
```

A path to the report will be displayed at the end. When asking for help, please attach the `[FAIL]` lines and the path to the report.
