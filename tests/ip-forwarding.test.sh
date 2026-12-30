#!/usr/bin/env bash
# Tests for TAILSCALE_IPV4_FORWARDING: opt-in, and restored after a firmware update.
set -e

ROOT="$(dirname "$(dirname "$0")")"
WORKDIR="$(mktemp -d || exit 1)"
trap 'rm -rf ${WORKDIR}' EXIT

# shellcheck source=tests/helpers.sh
. "${ROOT}/tests/helpers.sh"

# on-boot reads tailscale-env from the package folder, so run a copy whose
# settings the tests can change, laid out like /data/tailscale on a device.
BIN="${WORKDIR}/bin"
export PACKAGE_ROOT="${WORKDIR}/data/tailscale"
export TAILSCALE_ROOT="${PACKAGE_ROOT}"
export TAILSCALED_DEFAULTS_FILE="${WORKDIR}/tailscaled.defaults"
export SYSTEMD_UNIT_DIR="${WORKDIR}/systemd"
export OS_RELEASE_FILE="${ROOT}/tests/os-release"
export TAILSCALE_KEYRING_FILE="${WORKDIR}/tailscale-archive-keyring.gpg"
export PATH="${BIN}:${PATH}"
MANAGE="${PACKAGE_ROOT}/manage.sh"

mkdir -p "${BIN}" "${SYSTEMD_UNIT_DIR}" "$(dirname "${PACKAGE_ROOT}")"
cp -R "${ROOT}/package" "${PACKAGE_ROOT}"

mock "${BIN}/curl" ""
mock "${BIN}/jq" "1.1.0"
mock "${BIN}/tee" ""
mock "${BIN}/sleep" ""

# systemctl mock: records tailscaled (re)starts in order with the sysctl writes.
cat > "${BIN}/systemctl" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
    "start tailscaled"*|"restart tailscaled"*) echo "\$1 tailscaled" >> "${WORKDIR}/events" ;;
esac
exit 0
EOF

# sysctl mock: ${WORKDIR}/ip_forward stands in for the kernel's value, and writes
# fail when ${WORKDIR}/sysctl.fails exists.
cat > "${BIN}/sysctl" <<EOF
#!/usr/bin/env bash
case "\$*" in
    "-n net.ipv4.ip_forward") cat "${WORKDIR}/ip_forward" ;;
    "-w net.ipv4.ip_forward=1")
        echo "sysctl" >> "${WORKDIR}/events"
        [ ! -e "${WORKDIR}/sysctl.fails" ] || exit 1
        echo 1 > "${WORKDIR}/ip_forward"
        ;;
    *) echo "Unexpected sysctl call: \$*" >&2; exit 1 ;;
esac
EOF

# apt mock: records installs in order, and puts tailscale back on the PATH.
cat > "${BIN}/apt" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "install" ]; then
    echo "apt install" >> "${WORKDIR}/events"
    printf '#!/usr/bin/env bash\necho 1.1.0\n' > "${BIN}/tailscale"
    chmod +x "${BIN}/tailscale"
fi
EOF
chmod +x "${BIN}/systemctl" "${BIN}/sysctl" "${BIN}/apt"

# reset [tailscale-env line]: forwarding off and Tailscale installed.
reset() {
    rm -f "${WORKDIR}/events" "${WORKDIR}/sysctl.fails"
    echo 0 > "${WORKDIR}/ip_forward"
    cp "${ROOT}/package/tailscale-env" "${PACKAGE_ROOT}/tailscale-env"
    if [ -n "${1:-}" ]; then printf '%s\n' "$1" >> "${PACKAGE_ROOT}/tailscale-env"; fi
    printf 'PORT="41641"\nFLAGS=""\n' > "${TAILSCALED_DEFAULTS_FILE}"
    mock "${BIN}/tailscale" "1.1.0"
}

# ── off unless asked for ──────────────────────────────────────────────────────
reset
"$MANAGE" on-boot >/dev/null 2>&1; assert "on-boot succeeds with the default settings"
"$MANAGE" install! >/dev/null 2>&1; assert "install! succeeds with the default settings"
assert_eq "$(cat "${WORKDIR}/ip_forward")" "0" "IPv4 forwarding is left alone by default"

reset
sed -i '/^TAILSCALE_IPV4_FORWARDING=/d' "${PACKAGE_ROOT}/tailscale-env"
"$MANAGE" on-boot >/dev/null 2>&1; assert "on-boot succeeds when tailscale-env predates the setting"
assert_eq "$(cat "${WORKDIR}/ip_forward")" "0" "IPv4 forwarding is left alone when the setting is missing"

# ── restored after a firmware update ──────────────────────────────────────────
# The update wipes the tailscale package, the units in /etc and the sysctl value;
# only /data survives.
reset 'TAILSCALE_IPV4_FORWARDING="true"'
rm -f "${BIN}/tailscale" "${SYSTEMD_UNIT_DIR}"/tailscale-*
if command -v tailscale >/dev/null 2>&1; then
    echo "  ⚠️  tailscale is installed on this machine, skipping the firmware update test"
else
    output=$("$MANAGE" on-boot 2>&1); assert "on-boot succeeds after a firmware update"
    assert_contains "$output" "Enabling IPv4 forwarding" "on-boot reports that it enabled IPv4 forwarding"
    assert_eq "$(cat "${WORKDIR}/ip_forward")" "1" "on-boot restores IPv4 forwarding after a firmware update"
    assert_eq "$(tr '\n' ',' < "${WORKDIR}/events")" "sysctl,apt install,restart tailscaled,start tailscaled," "IPv4 forwarding is enabled once, before tailscaled starts"
fi

# ── restored on an ordinary reboot ────────────────────────────────────────────
reset 'TAILSCALE_IPV4_FORWARDING="true"'
"$MANAGE" on-boot >/dev/null 2>&1; assert "on-boot succeeds when Tailscale is still installed"
assert_eq "$(tr '\n' ',' < "${WORKDIR}/events")" "sysctl,start tailscaled," "on-boot enables IPv4 forwarding without reinstalling Tailscale"

output=$("$MANAGE" on-boot 2>&1); assert "on-boot succeeds when IPv4 forwarding is already on"
assert_not_contains "$output" "IPv4 forwarding" "on-boot does nothing when IPv4 forwarding is already on"

# ── applied by install! ───────────────────────────────────────────────────────
reset 'TAILSCALE_IPV4_FORWARDING="true"'
"$MANAGE" install! >/dev/null 2>&1; assert "install! succeeds with IPv4 forwarding turned on"
assert_eq "$(cat "${WORKDIR}/ip_forward")" "1" "install! applies the setting without a reboot"

# ── a failure never keeps Tailscale down ──────────────────────────────────────
reset 'TAILSCALE_IPV4_FORWARDING="true"'
touch "${WORKDIR}/sysctl.fails"
output=$("$MANAGE" on-boot 2>&1); assert "on-boot succeeds when IPv4 forwarding cannot be enabled"
assert_contains "$output" "Warning: failed to enable IPv4 forwarding" "on-boot reports that IPv4 forwarding could not be enabled"
assert_contains "$output" "Tailscaled started successfully" "on-boot still starts tailscaled when IPv4 forwarding cannot be enabled"
