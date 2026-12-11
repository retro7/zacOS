#!/usr/bin/env bash
# Stage "base": debootstrap a minimal Ubuntu rootfs and point apt at the archive.
# Output: $ZACOS_BUILD_DIR/stages/base (cached; rebuilt only when inputs change).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

NAME=base
KEY="$(hash_inputs "v1" "${ZACOS_SUITE}" "${ZACOS_ARCH}" "${ZACOS_MIRROR}" "${ZACOS_SECURITY_MIRROR}" \
    "${ZACOS_COMPONENTS}" "${ZACOS_DEBOOTSTRAP_SCRIPT}" "${ZACOS_KEYRING}" \
    "${ZACOS_REPO}/scripts/10-base.sh" "${ZACOS_REPO}/scripts/lib.sh" \
    "${ZACOS_REPO}/config/apt/ubuntu.sources.in" \
    "${ZACOS_REPO}/config/apt/preferences.d/zacos-no-snap.pref")"

if stage_valid "${NAME}" "${KEY}"; then
    log "stage ${NAME}: up to date"
    exit 0
fi

stage_start "stage ${NAME}"
command -v debootstrap >/dev/null || die "debootstrap is not installed on the host"
[[ -f "${ZACOS_DEBOOTSTRAP_SCRIPT}" ]] || die "debootstrap script ${ZACOS_DEBOOTSTRAP_SCRIPT} not found"
[[ -f "${ZACOS_KEYRING}" ]] || die "archive keyring ${ZACOS_KEYRING} not found (install ubuntu-keyring)"

TMP="${STAGES_DIR}/${NAME}.tmp"
safe_rm "${TMP}"
mkdir -p -- "${STAGES_DIR}" "${CACHE_DIR}/debootstrap"

debootstrap --variant=minbase --arch="${ZACOS_ARCH}" \
    --components="${ZACOS_COMPONENTS// /,}" \
    --keyring="${ZACOS_KEYRING}" \
    --cache-dir="${CACHE_DIR}/debootstrap" \
    "${ZACOS_SUITE}" "${TMP}" "${ZACOS_MIRROR}" "${ZACOS_DEBOOTSTRAP_SCRIPT}"

# apt sources: the build mirror while building. 40-rootfs.sh rewrites this file
# with ZACOS_IMAGE_MIRROR for the shipped image.
rm -f -- "${TMP:?}/etc/apt/sources.list"
mkdir -p -- "${TMP}/etc/apt/sources.list.d" "${TMP}/etc/apt/preferences.d"
(
    # shellcheck disable=SC2030,SC2034  # consumed by subst_file in this subshell
    ZACOS_IMAGE_MIRROR="${ZACOS_MIRROR}"
    # shellcheck disable=SC2034
    ZACOS_IMAGE_SECURITY_MIRROR="${ZACOS_SECURITY_MIRROR}"
    subst_file "${ZACOS_REPO}/config/apt/ubuntu.sources.in" "${TMP}/etc/apt/sources.list.d/ubuntu.sources"
)
install -m 0644 "${ZACOS_REPO}/config/apt/preferences.d/zacos-no-snap.pref" "${TMP}/etc/apt/preferences.d/"
# debootstrap leaves its .debs in the target (they are also in its --cache-dir).
find "${TMP}/var/cache/apt/archives" -maxdepth 1 -type f -name '*.deb' -delete
# The host's hostname must not leak into the image; zacos-core sets the real one.
printf 'localhost\n' > "${TMP}/etc/hostname"

chroot_mount "${TMP}"
chroot_apt "${TMP}" update
chroot_apt "${TMP}" --no-install-recommends dist-upgrade
chroot_umount "${TMP}"

stage_commit "${NAME}" "${KEY}"
stage_done "stage ${NAME}"
