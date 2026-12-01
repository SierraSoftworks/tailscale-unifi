# AGENTS.md

Guidance for AI agents (and the people steering them) contributing to this repository. Read this before opening an issue or pull request. Human contributors are welcome to follow it too.

## What this project is

`tailscale-unifi` installs and runs Tailscale on UniFi OS 2.x and later devices (Cloud Gateways, NVRs, NAS, and similar). It installs Tailscale from Tailscale's apt repository, keeps it installed across firmware updates with systemd units and a boot hook, keeps it updated, and can register a Tailscale TLS certificate with UniFi OS.

Most users install it by piping `install.sh` into `sh` over SSH, then run `tailscale up`. They are not shell experts. Many reach their network remotely only through Tailscale, so a failed install, update, or restart can lock them out of the device and the home network behind it. Judge every change from their point of view.

## Scope

**In scope:**

- `install.sh`, `package/manage.sh` and its commands, the systemd units, the boot hook, and `package/helpers/`
- Keeping Tailscale installed and running across reboots and firmware updates
- Device and firmware detection, and device advisories
- Tests, packaging, and CI for the above

**Out of scope:**

- UniFi OS 1.x. That lives on the `legacy` branch and is no longer maintained.
- Devices listed as not compatible in the README (UCK-G1, USG, UTR, BusyBox devices)
- Configuring the tailnet for the user (routes, exit nodes, ACLs). Users do that with `tailscale up`.
- Changing UniFi network or firewall settings beyond what the README already documents
- Anything that adds new setup steps for users, such as extra config files or tools to install

If you are unsure whether something is in scope, open an issue and ask before writing code.

## Rules for pull requests

1. **One change per PR.** One bug fix, one feature, or one test area. If your branch touches several unrelated things, split it before asking for review. Large PRs will be sent back to be split, not reviewed.
2. **Keep it small.** Prefer the smallest change that fixes the problem. Do not refactor, rename, reformat, or "modernize" code you didn't need to touch.
3. **No new tools, languages, or dependencies without asking first.** Don't add new CI jobs, linters, or package manifests without an issue where a maintainer has agreed.
4. **No style-only churn.** Do not mix formatting changes into behavior changes.
5. **Don't change user-facing behavior silently.** If a change makes a previously working install, update, or command behave differently, say so plainly in the PR description.
6. **Link an issue.** Reference the issue the PR fixes (`Fixes #123`). For anything beyond a small bug fix, the issue should exist and be agreed upon before the PR.
7. **Use conventional commit titles**, such as `fix: ...`, `feat: ...`, `test: ...`, `docs: ...`, `ci: ...`.
8. **Don't add a CHANGELOG or bump a version.** Maintainers publish releases from the Release workflow, and release notes are generated from PR titles (`.github/release.yml`), so write a clear PR title.

## What users rely on

Users and their scripts depend on these. Don't change any of them without an agreed issue.

- The install command in the README, and `install.sh <version>` to install a specific release
- The package lives in `/data/tailscale`, and its boot hook is `on_boot.d/10-tailscaled.sh`
- The `manage.sh` commands: `status`, `start`, `stop`, `restart`, `install`, `install!`, `uninstall`, `update`, `update!`, `on-boot`, and `cert`
- `install` and `update` stop early when that is safer for someone connected over Tailscale; the `!` forms go ahead anyway
- The settings in `tailscale-env` and their defaults (`TAILSCALE_AUTOUPDATE="true"`, `TAILSCALE_CHANNEL="stable"`, and so on). `TS_` entries are synced into the managed section of `/etc/default/tailscaled`.

## Writing the scripts

- `install.sh` and `package/manage.sh` are `#!/bin/sh` and must stay POSIX `sh`. `install.sh` is piped into `sh`. The tests are Bash.
- Use only what ships on UniFi OS (`curl`, `apt`, `systemctl`, `ubnt-device-info`, and coreutils). Don't assume anything else is installed.
- Keep paths overridable through the existing environment variables (`TAILSCALE_ROOT`, `SYSTEMD_UNIT_DIR`, `TAILSCALED_DEFAULTS_FILE`, `UNIFI_CONFIG_DIR`, and so on), with the real paths as defaults, so the tests can run against a temporary directory.
- Don't `source` `tailscale-env` in code paths that only need to read a setting. Parse it, as `read_env_setting` does.
- Match the indentation of the file you are editing (2 spaces in `manage.sh`, 4 in the tests).
- The code must pass ShellCheck with no new warnings, using the same options as CI (`-e SC2148 -x`).
- If a new file has to ship, make sure `build/package.sh` puts it in the package.

## Safety rules

These scripts run as root on the device the user may be connected through.

- **Fail closed.** If a lookup, download, check, or write fails, stop with a clear error. Never fall back to a guessed version or OS, or carry on after a failed step.
- **Don't cut off a remote user.** Anything that stops or restarts `tailscaled` must be safe to run over Tailscale, or must refuse without the `!` form and say why.
- **Survive firmware updates.** Firmware updates replace the root filesystem, but `/data` persists. Everything needed to reinstall must come from `/data`. Wait for UniFi's own restore to finish before running `apt`.
- **Don't touch files you didn't create.** Only change the managed section of `/etc/default/tailscaled`, and make `uninstall` remove only what this package installed.
- **Advisories stay advisory.** Device notices print guidance and never change configuration.
- **Keep secrets out of logs.** Never print auth keys, certificate private keys, or the contents of `tailscale-env`.

## Output for users

- Messages should say what happened and what to do next, in plain words.
- Any command the script prints for users to copy must work when pasted as-is: quote paths and values.
- Keep output short. Don't add banners, emoji, promotional links, or extra links without maintainer agreement.

## Tests

- Run the suite on any Linux machine with Bash, never on a UniFi device:
  ```bash
  ./tests/run.sh
  ```
- Each `tests/*.test.sh` file covers one area, mocks system tools (`apt`, `systemctl`, `ubnt-device-info`, and so on) in a temporary directory, and uses the assertions in `tests/helpers.sh`.
- Add or update a test for any behavior you change. Test `manage.sh` or `install.sh` itself, not a copy.
- Run your test file on its own and with the full suite.
- Don't change existing assertions to make them pass. If a test fails, fix the code or explain in the PR why the expected behavior changed.
- Check that the package still builds: `./build/package.sh ./ ./dist`.

## Being honest about testing

- Mocked tests are not device tests. Never claim a device or firmware works if you didn't run it there.
- In the PR description, say exactly what you ran: the tests, ShellCheck, the device model and UniFi OS version, whether you rebooted, and whether you went through a firmware update, and what you didn't.
- If CI hasn't run yet (fork workflows need maintainer approval), say so rather than reporting it as passing.

## AI disclosure

- Tick the AI box in the PR template and say which tool you used and how.
- Say what a human actually checked: what was read, what was run, and what was not.
- Non-maintainers may have only one AI-assisted PR open at a time.
- An agent must not approve or merge its own PR.

## Before you open a PR

- [ ] It's in scope, and it's one change
- [ ] There's an agreed issue, and the PR links it
- [ ] Install commands, paths, `manage.sh` commands, and `tailscale-env` defaults are unchanged, unless agreed
- [ ] No new tools, languages, or dependencies, unless agreed
- [ ] Tests added or updated, and `./tests/run.sh` passes
- [ ] ShellCheck passes, and the package builds
- [ ] The PR description says what changed, why, how it was tested, and how AI was used
