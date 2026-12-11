#!/usr/bin/env bash
# Stage "rootfs": system stage + our zacos-* packages + live-session settings,
# initramfs and clean-up. This is exactly what goes into filesystem.squashfs.
# Cheap to rebuild (a copy of the system stage, no downloads), so editing a
# zacos-* package only re-runs this stage and the ISO assembly.
# Output: $ZACOS_BUILD_DIR/stages/rootfs and stages/rootfs.manifest
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

NAME=rootfs
shopt -s nullglob
DEBS=("${DEBS_DIR}"/zacos-*.deb)
[[ ${#DEBS[@]} -gt 0 ]] || die "no zacos-*.deb in ${DEBS_DIR}; run scripts/30-debs.sh first"
[[ -f "${STAGES_DIR}/system.stamp" ]] || die "system stage missing; run scripts/20-system.sh first"

KEY="$(hash_inputs "v1" "$(cat "${STAGES_DIR}/system.stamp")" "${DEBS[@]}" \
    "${ZACOS_REPO}/scripts/40-rootfs.sh" "${ZACOS_REPO}/scripts/lib.sh" "${ZACOS_REPO}/config/apt/ubuntu.sources.in" \
    "${ZACOS_IMAGE_MIRROR}" "${ZACOS_IMAGE_SECURITY_MIRROR}" "${ZACOS_LIVE_USER}" "${ZACOS_HOSTNAME}" "${ZACOS_NAME}")"

if stage_valid "${NAME}" "${KEY}"; then
    log "stage ${NAME}: up to date"
    exit 0
fi

stage_start "stage ${NAME}"
TMP="${STAGES_DIR}/${NAME}.tmp"
safe_rm "${TMP}"
copy_tree "${STAGES_DIR}/system" "${TMP}"

# --- our packages (all their dependencies are already in the system stage)
mkdir -p -- "${TMP}/tmp/zacos-debs"
cp -- "${DEBS[@]}" "${TMP}/tmp/zacos-debs/"
chroot_mount "${TMP}"
mapfile -t IN_DEBS < <(cd "${TMP}" && printf '/%s\n' tmp/zacos-debs/*.deb)
chroot_apt "${TMP}" --no-install-recommends install "${IN_DEBS[@]}"
safe_rm "${TMP}/tmp/zacos-debs"

# --- live session (the only settings the build writes directly; PLAN.md section 2)
cat > "${TMP}/etc/casper.conf" <<EOF
# zacOS live session (written by scripts/40-rootfs.sh)
export USERNAME="${ZACOS_LIVE_USER}"
export USERFULLNAME="Live session user"
export HOST="${ZACOS_HOSTNAME}"
export BUILD_SYSTEM="Ubuntu"
export FLAVOUR="${ZACOS_NAME}"
EOF

# --- apt sources as shipped (image mirror, not the build mirror)
subst_file "${ZACOS_REPO}/config/apt/ubuntu.sources.in" "${TMP}/etc/apt/sources.list.d/ubuntu.sources"

# --- initramfs with casper, our casper.conf and zstd compression
in_chroot "${TMP}" update-initramfs -u -k all

# --- package manifest for the ISO
# shellcheck disable=SC2016  # dpkg-query format string
in_chroot "${TMP}" dpkg-query -W -f='${binary:Package}\t${Version}\n' > "${STAGES_DIR}/${NAME}.manifest.tmp"

# sanity checks of what we ship
grep -q '^ID=zacos$' "${TMP}/usr/lib/os-release" || die "os-release is not zacOS"
[[ "$(cat "${TMP}/etc/hostname")" == "${ZACOS_HOSTNAME}" ]] || die "hostname is not ${ZACOS_HOSTNAME}"
! grep -q $'^snapd\t' "${STAGES_DIR}/${NAME}.manifest.tmp" || die "snapd is installed"
[[ "$(readlink "${TMP}/etc/systemd/system/NetworkManager-wait-online.service")" == /dev/null ]] \
    || die "NetworkManager-wait-online.service is not masked"

chroot_umount "${TMP}"

# --- clean-up: nothing build-specific may remain in the image
remove_policy_rc_d "${TMP}"
clean_rootfs "${TMP}"

mv -f -- "${STAGES_DIR}/${NAME}.manifest.tmp" "${STAGES_DIR}/${NAME}.manifest"
stage_commit "${NAME}" "${KEY}"
stage_done "stage ${NAME}"
