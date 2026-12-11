#!/usr/bin/env bash
# Stage "tools": a build-only chroot (never shipped) of the target release with
# the ISO mastering tools, plus the signed UEFI boot chain extracted from the
# archive (shim-signed, grub-efi-amd64-signed). Running grub-mkimage, xorriso
# and mksquashfs from here keeps every boot loader piece at the target
# release's version, whatever the build host runs.
# Output: $ZACOS_BUILD_DIR/stages/tools (boot files in /opt/zacos-boot).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"
[[ -f "${STAGES_DIR}/base.stamp" ]] || die "base stage missing; run scripts/10-base.sh first"

NAME=tools
KEY="$(hash_inputs "v1" "$(cat "${STAGES_DIR}/base.stamp")" \
    "${ZACOS_REPO}/scripts/15-tools.sh" "${ZACOS_REPO}/scripts/lib.sh" "${ZACOS_REPO}/config/packages/tools.list")"

if stage_valid "${NAME}" "${KEY}"; then
    log "stage ${NAME}: up to date"
    exit 0
fi

stage_start "stage ${NAME}"
TMP="${STAGES_DIR}/${NAME}.tmp"
safe_rm "${TMP}"
copy_tree "${STAGES_DIR}/base" "${TMP}"

mapfile -t PKGS < <(read_package_list "${ZACOS_REPO}/config/packages/tools.list")

chroot_mount "${TMP}"
chroot_apt "${TMP}" update
chroot_apt "${TMP}" --no-install-recommends install "${PKGS[@]}"
# Signed boot chain: downloaded and unpacked only (no maintainer scripts run).
# shellcheck disable=SC2016  # expanded inside the chroot
in_chroot "${TMP}" bash --norc --noprofile -euo pipefail -c '
    mkdir -p /opt/zacos-boot/debs /opt/zacos-boot/root
    cd /opt/zacos-boot/debs
    apt-get download -q shim-signed grub-efi-amd64-signed
    for d in ./*.deb; do dpkg-deb -x "$d" /opt/zacos-boot/root; done
    dpkg-deb -f shim-signed_*.deb Version > /opt/zacos-boot/shim.version
    dpkg-deb -f grub-efi-amd64-signed_*.deb Version > /opt/zacos-boot/grub.version
'
chroot_umount "${TMP}"

stage_commit "${NAME}" "${KEY}"
stage_done "stage ${NAME}"
