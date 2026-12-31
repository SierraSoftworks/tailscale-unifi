#!/usr/bin/env bash
# Tests for repairing an incompletely installed Tailscale package.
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
export ON_BOOT_DIR="${WORKDIR}/on_boot.d"
export PATH="${WORKDIR}:${PATH}"

mkdir -p "${SYSTEMD_UNIT_DIR}"
# on-boot reads tailscale-env from PACKAGE_ROOT, so use a temporary copy.
mkdir -p "${WORKDIR}/package"
cp -R "${PACKAGE_ROOT}/." "${WORKDIR}/package/"
export PACKAGE_ROOT="${WORKDIR}/package"

mock "${WORKDIR}/curl" ""
mock "${WORKDIR}/jq" "1.2.0"
mock "${WORKDIR}/tee" ""
mock "${WORKDIR}/apt-key" ""
mock "${WORKDIR}/sleep" ""
mock "${WORKDIR}/tailscale" "1.1.0"

cat > "${WORKDIR}/dpkg-query" <<EOF
#!/usr/bin/env bash
if [ ! -e "${WORKDIR}/dpkg.status" ]; then
    echo "dpkg-query: no packages found matching tailscale" >&2
    exit 1
fi
case "\$2" in
    *Status-Abbrev*) cat "${WORKDIR}/dpkg.status" ;;
    *Version*)       cat "${WORKDIR}/dpkg.version" ;;
esac
EOF

cat > "${WORKDIR}/apt" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${WORKDIR}/apt.args"
echo "apt \$*" >> "${WORKDIR}/events"
if [ "\$1" = "install" ]; then
    if [ -e "${WORKDIR}/apt.fails" ]; then
        echo "E: mocked install failure"
        exit 100
    fi
    if [ -e "${WORKDIR}/dpkg.status" ] && [ ! -e "${WORKDIR}/apt.no-repair" ]; then
        printf 'ii \n' > "${WORKDIR}/dpkg.status"
    fi
fi
exit 0
EOF

cat > "${WORKDIR}/systemctl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${WORKDIR}/systemctl.args"
case "\$1" in
    "show")
        polls="\$(cat "${WORKDIR}/restore.polls" 2>/dev/null || echo 0)"
        if [ "\$polls" = "forever" ]; then
            echo "ActiveState=activating"
        elif [ "\$polls" -gt 0 ]; then
            echo \$((polls - 1)) > "${WORKDIR}/restore.polls"
            echo "ActiveState=activating"
        else
            if [ -e "${WORKDIR}/restore.repairs" ]; then
                printf 'ii \n' > "${WORKDIR}/dpkg.status"
            fi
            echo "ActiveState=inactive"
        fi
        ;;
    "is-active") [ ! -e "${WORKDIR}/tailscaled.down" ] ;;
    "restart")   [ ! -e "${WORKDIR}/tailscaled.down" ] ;;
    *) exit 0 ;;
esac
EOF
chmod +x "${WORKDIR}/dpkg-query" "${WORKDIR}/apt" "${WORKDIR}/systemctl"

reset() {
    rm -f "${WORKDIR}"/*.args "${WORKDIR}"/apt.fails "${WORKDIR}"/apt.no-repair \
          "${WORKDIR}"/dpkg.status "${WORKDIR}"/events "${WORKDIR}"/restore.* \
          "${WORKDIR}"/tailscaled.down
    cp "${PACKAGE_ROOT}/tailscale-env" "${WORKDIR}/tailscale-env"
    sed -i 's/^TAILSCALE_AUTOUPDATE=.*/TAILSCALE_AUTOUPDATE="false"/' "${WORKDIR}/tailscale-env" "${PACKAGE_ROOT}/tailscale-env"
    printf 'PORT="41641"\nFLAGS=""\n' > "${TAILSCALED_DEFAULTS_FILE}"
    printf '1.1.0\n' > "${WORKDIR}/dpkg.version"
    printf 'tailscale state\n' > "${WORKDIR}/tailscaled.state"
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$1" > "${WORKDIR}/dpkg.status"
    fi
}

run_manage() {
    set +e
    output=$("${PACKAGE_ROOT}/manage.sh" "$@" 2>&1)
    result=$?
    set -e
}

installs() {
    grep '^install ' "${WORKDIR}/apt.args" 2>/dev/null || true
}

expect_installs() {
    local actual
    actual="$(installs)"
    if [ "$actual" = "$1" ]; then
        true
    else
        printf 'Expected install: %s\nActual install:   %s\nOutput:\n%s\n' "$1" "$actual" "$output"
        false
    fi
    assert "$2"
}



for state in 'iHR' 'iH ' 'iU ' 'iF ' 'hHR' 'hiR'; do
    reset "$state"
    run_manage on-boot
    [[ $result -eq 0 ]]; assert "on-boot repairs package in state '$state'"
    expect_installs "install -y --reinstall tailscale=1.1.0" "on-boot reinstalls the recorded version for '$state'"
    assert_eq "$(cat "${WORKDIR}/tailscaled.state")" "tailscale state" "repair keeps Tailscale state"
done

for state in 'ii ' 'hi ' 'rc ' 'dH ' 'it ' 'iW '; do
    reset "$state"
    run_manage on-boot
    [[ $result -eq 0 ]]; assert "on-boot succeeds for package in state '$state'"
    [[ ! -e "${WORKDIR}/apt.args" ]]; assert "on-boot does not run apt for package in state '$state'"
done

reset
run_manage on-boot
[[ $result -eq 0 ]]; assert "on-boot succeeds for a Tailscale binary without a dpkg record"
[[ ! -e "${WORKDIR}/apt.args" ]]; assert "on-boot leaves a Tailscale binary without a dpkg record alone"

reset 'iHR'
run_manage on-boot
[[ $result -eq 0 ]]; assert "on-boot repairs a half-installed package"
rm -f "${WORKDIR}/apt.args"
run_manage on-boot
[[ $result -eq 0 ]]; assert "on-boot succeeds after the package was repaired"
[[ ! -e "${WORKDIR}/apt.args" ]]; assert "on-boot does not reinstall an already repaired package"

reset 'iHR'
sed -i 's/^TAILSCALE_AUTOUPDATE=.*/TAILSCALE_AUTOUPDATE="true"/' "${WORKDIR}/tailscale-env" "${PACKAGE_ROOT}/tailscale-env"
mock "${WORKDIR}/jq" "1.1.0"
run_manage on-boot
[[ $result -eq 0 ]]; assert "on-boot repairs with automatic updates enabled"
expect_installs "install -y --reinstall tailscale=1.1.0" "automatic update does not install again after a successful repair to the latest version"
mock "${WORKDIR}/jq" "1.2.0"

reset 'iHR'
run_manage install
[[ $result -eq 0 ]]; assert "install repairs a half-installed package while tailscaled is running"
expect_installs "install -y --reinstall tailscale=1.1.0" "install reinstalls the recorded version"

reset 'iHR'
run_manage install 1.3.0
[[ $result -eq 0 ]]; assert "install repairs with an explicitly requested version"
expect_installs "install -y --reinstall tailscale=1.3.0" "install honors the requested version"

reset 'iHR'
run_manage install! 1.1.0
[[ $result -eq 0 ]]; assert "install! repairs a half-installed package"
expect_installs "install -y --reinstall tailscale=1.1.0" "install! forces a reinstall of the broken package"

reset 'ii '
run_manage install
[[ $result -eq 0 ]]; assert "install succeeds when Tailscale is healthy and running"
assert_contains "$output" "already installed and running" "install keeps a healthy running installation"
expect_installs "" "install does not reinstall a healthy running installation"

reset 'ii '
run_manage install! 1.1.0
[[ $result -eq 0 ]]; assert "install! succeeds for a healthy package"
expect_installs "install -y tailscale=1.1.0" "install! keeps the previous apt command for a healthy package"

reset 'iHR'
printf '\n' > "${WORKDIR}/dpkg.version"
mock "${WORKDIR}/jq" ""
run_manage on-boot
[[ $result -eq 0 ]]; assert "repair without a recorded or latest version succeeds"
expect_installs "install -y --reinstall tailscale" "repair without a known version reinstalls from the repository"
mock "${WORKDIR}/jq" "1.2.0"

reset 'iHR'
touch "${WORKDIR}/apt.fails"
run_manage on-boot
[[ $result -ne 0 ]]; assert "on-boot fails when the repair install fails"
assert_not_contains "$output" "Configuring Tailscale port" "failed repair stops before configuring Tailscale"

reset 'iHR'
touch "${WORKDIR}/apt.no-repair"
run_manage on-boot
[[ $result -ne 0 ]]; assert "on-boot fails when apt leaves the package incomplete"
assert_contains "$output" "still not fully installed" "on-boot reports a package that remains incomplete"

reset 'iHR'
echo 2 > "${WORKDIR}/restore.polls"
run_manage on-boot
[[ $result -eq 0 ]]; assert "repair succeeds after UniFi application restore finishes"
assert_contains "$output" "Waiting for UniFi application restore" "repair waits for UniFi application restore"
expect_installs "install -y --reinstall tailscale=1.1.0" "repair reinstalls after UniFi application restore"

reset 'iHR'
echo 1 > "${WORKDIR}/restore.polls"
touch "${WORKDIR}/restore.repairs"
run_manage on-boot
[[ $result -eq 0 ]]; assert "on-boot succeeds when UniFi restores the package while waiting"
expect_installs "install -y tailscale=1.1.0" "repair rechecks package state after UniFi application restore"

reset 'iHR'
echo forever > "${WORKDIR}/restore.polls"
export UNIFI_RESTORE_TIMEOUT=10
run_manage on-boot
unset UNIFI_RESTORE_TIMEOUT
[[ $result -ne 0 ]]; assert "repair fails when UniFi application restore times out"
[[ ! -e "${WORKDIR}/apt.args" ]]; assert "repair does not run apt while UniFi application restore is running"

# Missing binary: keep the existing behavior and use the latest version.
reset 'iHR'
mv "${WORKDIR}/tailscale" "${WORKDIR}/.tailscale.saved"
mkdir -p "${WORKDIR}/bin"
for command_name in bash cmp cp dirname grep readlink rm sed cat env tail cut; do
    ln -s "$(command -v "$command_name")" "${WORKDIR}/bin/$command_name"
done
set +e
output=$(PATH="${WORKDIR}:${WORKDIR}/bin" "${PACKAGE_ROOT}/manage.sh" on-boot 2>&1)
result=$?
set -e
mv "${WORKDIR}/.tailscale.saved" "${WORKDIR}/tailscale"
[[ $result -eq 0 ]]; assert "on-boot installs when the Tailscale command is missing"
expect_installs "install -y --reinstall tailscale=1.2.0" "missing command keeps the existing latest-version install"
