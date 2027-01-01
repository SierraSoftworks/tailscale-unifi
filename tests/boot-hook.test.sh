#!/usr/bin/env bash
# Tests for the on_boot.d hook handing over to tailscale-install.service.
set -e

ROOT="$(dirname "$(dirname "$0")")"
WORKDIR="$(mktemp -d || exit 1)"
trap 'rm -rf ${WORKDIR}' EXIT

# shellcheck source=tests/helpers.sh
. "${ROOT}/tests/helpers.sh"

PACKAGE_ROOT="$(cd "${ROOT}/package" && pwd)"
export PACKAGE_ROOT
export TAILSCALE_ROOT="${WORKDIR}"
export TAILSCALED_DEFAULTS_FILE="${WORKDIR}/tailscaled.defaults"
export SYSTEMD_UNIT_DIR="${WORKDIR}/systemd"
export OS_RELEASE_FILE="${ROOT}/tests/os-release"
export TAILSCALE_KEYRING_FILE="${WORKDIR}/tailscale-archive-keyring.gpg"
export PATH="${WORKDIR}:${PATH}"

mkdir -p "${SYSTEMD_UNIT_DIR}"
cp "${PACKAGE_ROOT}/tailscale-env" "${WORKDIR}/tailscale-env"
printf 'PORT="41641"\nFLAGS=""\n' > "${TAILSCALED_DEFAULTS_FILE}"

mock "${WORKDIR}/curl" ""
mock "${WORKDIR}/jq" "1.2.0"
mock "${WORKDIR}/tee" ""
mock "${WORKDIR}/sleep" ""
mock "${WORKDIR}/tailscale" "1.1.0"

cat > "${WORKDIR}/apt" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${WORKDIR}/apt.calls"
EOF

cat > "${WORKDIR}/systemctl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${WORKDIR}/systemctl.calls"
if [ -e "${WORKDIR}/handoff.fails" ] && [ "\$1 \$2" = "start --no-block" ]; then
    exit 1
fi
exit 0
EOF
chmod +x "${WORKDIR}/apt" "${WORKDIR}/systemctl"

reset() {
    rm -f "${WORKDIR}"/*.calls "${WORKDIR}/handoff.fails"
}

grep -qx 'exec /data/tailscale/manage.sh on-boot --handoff' "${PACKAGE_ROOT}/on-boot.sh"; assert "the boot hook hands over to systemd"

# An update is available here, so a full on-boot run would use apt.
reset
"${PACKAGE_ROOT}/manage.sh" on-boot --handoff >/dev/null 2>&1; assert "on-boot --handoff succeeds"
assert_contains "$(cat "${WORKDIR}/systemctl.calls")" "^start --no-block tailscale-install.service$" "on-boot --handoff starts tailscale-install.service without waiting for it"
assert_eq "$(tail -n 1 "${WORKDIR}/systemctl.calls")" "start --no-block tailscale-install.service" "on-boot --handoff starts the service after repairing the units"
[[ ! -e "${WORKDIR}/apt.calls" ]]; assert "on-boot --handoff does not run apt"
assert_not_contains "$(cat "${WORKDIR}/systemctl.calls")" "start tailscaled" "on-boot --handoff does not wait for tailscaled"
assert_file_exists "${SYSTEMD_UNIT_DIR}/tailscale-install.service" "on-boot --handoff installs tailscale-install.service"
assert_file_exists "${SYSTEMD_UNIT_DIR}/tailscale-install.timer" "on-boot --handoff installs tailscale-install.timer"

reset
touch "${WORKDIR}/handoff.fails"
set +e
"${PACKAGE_ROOT}/manage.sh" on-boot --handoff >/dev/null 2>&1
result=$?
set -e
[[ $result -ne 0 ]]; assert "on-boot --handoff fails when the service cannot be started"

# tailscale-install.service itself runs on-boot without the flag.
reset
"${PACKAGE_ROOT}/manage.sh" on-boot >/dev/null 2>&1; assert "on-boot without --handoff succeeds"
assert_contains "$(cat "${WORKDIR}/apt.calls")" "install -y tailscale=1.2.0" "on-boot without --handoff still installs updates"
assert_not_contains "$(cat "${WORKDIR}/systemctl.calls")" "no-block tailscale-install.service" "on-boot without --handoff does not start the service again"
grep -q 'manage.sh on-boot"$' "${PACKAGE_ROOT}/tailscale-install.service"; assert "tailscale-install.service runs the full on-boot"
