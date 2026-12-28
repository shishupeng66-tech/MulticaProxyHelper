# Repository working rules

- Preserve published Build 5/6 tags and release artifacts. Do not force-push or replace a published DMG under the same version.
- Never commit local account/configuration files, actual service or proxy addresses, credentials, business data, logs, workstation fingerprints or backups.
- Keep binary assets in GitHub Releases. Keep build outputs and private interpreters out of Git.
- Do not stop production Multica/Daemon/Runtime processes to test a change. Use isolated fixtures or a disposable macOS VM.
- Do not weaken task-state checks, certificate/security checks or macOS protections. Unknown state is not idle.
- Research code is not permission to expand production auto-stop support. Describe tests and remaining limitations accurately.
- Updating MPH on another machine must preserve its existing install location, settings and business processes. Use Docs/UPGRADE-WITH-CODEX.md.
