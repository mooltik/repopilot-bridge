# Contributing to RepoPilot Bridge

Thank you for your interest in contributing. The core principle of RepoPilot Bridge is: convenience for the user must never compromise security restrictions.

## Local Verification

Before submitting changes, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1 -NoPause
```

At a minimum, verify Python syntax:

```powershell
python -m py_compile .\server\repo_tools.py
```

If Python packages are only installed inside the internal RepoPilot runtime, use:

```powershell
& "$env:LOCALAPPDATA\RepoPilotBridge\.venv\Scripts\python.exe" -m py_compile .\server\repo_tools.py
```

## What Must Be Preserved

- Do not add endpoints that expose secrets or bypass repository boundary constraints.
- Do not allow `git push` through the API.
- Do not bypass `/git/commit` with direct `git add` / `git commit` commands in `Autopilot` mode.
- All user-facing text, prompt hints, and documentation must be in English.
- Technical endpoint names and JSON payload fields should remain English for OpenAPI integration compatibility.

## Code and Contribution Guidelines

- Keep PowerShell scripts straightforward and understandable.
- Error messages must explain what happened and suggest what to do next.
- For new features, update `README.md`, `QUICKSTART.md`, or `TROUBLESHOOTING.md` as necessary.
- If security behavior or constraints change, update `SECURITY.md`.
