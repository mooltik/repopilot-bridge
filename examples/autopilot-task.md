# Example Task for Autopilot Mode

```text
Analyze the current repository, find the smallest real issue that can be verified with a test/check, fix it, run relevant tests/builds, clean up generated files, and make a commit using /git/commit.

Rules:
- do not perform git push;
- use /git/commit instead of direct git commit;
- for large outputs, use capture=file;
- display a task report at the end.
```
