# AGENTS.md

Guidance for AI agents (and the people steering them) contributing to this repository. Read this before opening an issue or pull request. Human contributors are welcome to follow it too.

## What this project is

`tailscale-unifi` installs and runs Tailscale on UniFi OS 2.x and later devices (Cloud Gateways, NVRs, NAS, and similar). It installs Tailscale from Tailscale's apt repository, keeps it installed across firmware updates with systemd units and a boot hook, keeps it updated, and can register a Tailscale TLS certificate with UniFi OS.

Most users install it by piping `install.sh` into `sh` over SSH, then run `tailscale up`. They are not shell experts. Many reach their network remotely only through Tailscale, so a failed install, update, or restart can lock them out of the device and the home network behind it. Judge every change from their point of view.

## A person has to be involved

We accept AI-assisted work. We don't review work that no person has read. If you are an agent:

- **Stop before you submit.** Don't open an issue or PR, or post a comment or review, on your own. Prepare the branch and a draft, then hand both to the person you are working for. Submit only after they have read the whole diff or draft and told you to go ahead. A request to "fix this and open a PR" made before they saw the result doesn't count.
- **Identify yourself.** Start the body of every AI-assisted issue and PR with this line:

  ```text
  AI-assisted: <tool and model> | Read by a person: <yes/no> | Run on a device: <yes/no>
  ```

  Start comments you write with `AI-assisted: <tool and model>`.

- **Don't answer for the person.** Write "yes" or tick a template box only if it really happened: they told you they read it, or one of you ran it. If you don't know, the answer is "no".
- **Use the template.** `gh pr create --body` and the API skip it, so copy in `.github/PULL_REQUEST_TEMPLATE.md` and fill it out, including the AI box and how you used the tool. For issues, use the headings from the matching form in `.github/ISSUE_TEMPLATE/`.
- **Let the person explain why.** They should say in their own words what problem they hit and why this change fixes it. They also need to understand the change well enough to answer review comments. Don't post generated replies they haven't read.
- **Non-maintainers may have only one AI-assisted PR open at a time.**
- **Never approve or merge your own PR.**

If nobody has read the code, don't open a PR. Open an issue that describes the problem instead: what happened, what you expected, the device model and UniFi OS version, the command you ran, and its output with any keys removed. That is more useful to us than unread code. Report only problems someone has actually hit or reproduced, not ones guessed from reading the code.

PRs that no person has read will be closed without review.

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
6. **Agree on it first.** A small bug fix can go straight to a PR. Anything bigger needs an issue where a maintainer has agreed. Link the issue if there is one (`Fixes #123`), but don't open one only to have something to link.
7. **Use conventional commit titles**, such as `fix: ...`, `feat: ...`, `test: ...`, `docs: ...`, `ci: ...`.
8. **Don't add a CHANGELOG or bump a version.** Maintainers publish releases from the Release workflow, and release notes are generated from PR titles (`.github/release.yml`), so write a clear PR title.
9. **Look for existing work.** Search open and closed issues and PRs first. Don't open a second PR for the same change, or bring back a declined idea unless you have new information.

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
- The code must pass ShellCheck with no new warnings, using the same options as CI (`-S warning -x`).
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

## Before you open a PR

- [ ] A person has read the whole diff, can explain it, and said to submit it
- [ ] The PR body starts with the `AI-assisted:` line, if AI was used, and includes the filled-out template
- [ ] It's in scope, it's one change, and nobody has already proposed it
- [ ] There's an agreed issue and the PR links it, unless it's a small bug fix
- [ ] Install commands, paths, `manage.sh` commands, and `tailscale-env` defaults are unchanged, unless agreed
- [ ] No new tools, languages, or dependencies, unless agreed
- [ ] Tests added or updated, and `./tests/run.sh` passes
- [ ] ShellCheck passes, and the package builds
- [ ] The PR description says what changed, why, how it was tested, what wasn't, and how AI was used
