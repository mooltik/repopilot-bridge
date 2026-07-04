# Security

RepoPilot Bridge exposes the selected local repository via an HTTP API. This is convenient for AI agents, but this access should be treated as a working tool with clear boundaries, not as an absolute sandbox.

## What is Protected by Default

RepoPilot Bridge blocks:

- `.env` and similar environment configuration files;
- SSH keys;
- token/cookie files;
- private key files with extensions `.pem`, `.key`, `.p12`, `.pfx`;
- directory traversal outside of the selected repository;
- `git push`;
- changing Git remotes;
- `ssh`, `scp`, `sftp`;
- dangerous system commands like `shutdown`, `diskpart`, `format`, `bcdedit`;
- direct `git add` and `git commit` commands in `Autopilot` mode.

Commits in autopilot mode go through the secure endpoint `/git/commit`: it validates the branch name, the list of committed files, the staged diff, and scans for secrets.

## What Cannot Be Fully Protected

If the repository itself contains malicious or dangerous scripts in `package.json`, Gradle, Makefile, or other build files, executing tests or compilation steps might run those scripts.

Before using `Autopilot` or `Full` modes on untrusted/unknown repositories, inspect them using `Read Only` mode first.

## Recommendations

- For untrusted projects, start with `Read Only` mode.
- For typical development tasks, use `Autopilot` mode.
- Enable `Full` mode only when you fully understand the risks of the specific project.
- Do not use RepoPilot Bridge on repositories containing actual sensitive production secrets.
- Do not share your `X-API-Key` in plain text chat messages. Only enter it into secure integration fields.
- After completing work, close the server and tunnel windows, or select the `Stop servers` option in the launcher.
