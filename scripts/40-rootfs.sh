#!/usr/bin/env bash
# Stage "rootfs": system stage + our zacos-* packages + live-session settings,
# initramfs and clean-up. This is exactly what goes into filesystem.squashfs.
# Cheap to rebuild (a copy of the system stage, no downloads), so editing a
# zacos-* package only re-runs this stage and the ISO assembly.
# Output: $ZACOS_BUILD_DIR/stages/rootfs, stages/rootfs.manifest, rootfs.sizes.txt,
#         rootfs.missing-recommends.txt, rootfs.unattended-upgrades.txt
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

NAME=rootfs
EXCLUDE_LIST="${ZACOS_REPO}/config/packages/exclude.list"
shopt -s nullglob
DEBS=("${DEBS_DIR}"/zacos-*.deb)
[[ ${#DEBS[@]} -gt 0 ]] || die "no zacos-*.deb in ${DEBS_DIR}; run scripts/30-debs.sh first"
[[ -f "${STAGES_DIR}/system.stamp" ]] || die "system stage missing; run scripts/20-system.sh first"

KEY="$(hash_inputs "v1" "$(cat "${STAGES_DIR}/system.stamp")" "${DEBS[@]}" \
    "${ZACOS_REPO}/scripts/40-rootfs.sh" "${ZACOS_REPO}/scripts/lib.sh" "${ZACOS_REPO}/config/apt/ubuntu.sources.in" \
    "${EXCLUDE_LIST}" "${ZACOS_REPO}/scripts/recommends-report.py" \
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
mapfile -t EXCLUDES < <(read_package_list "${EXCLUDE_LIST}")
chroot_apt "${TMP}" --install-recommends install "${IN_DEBS[@]}" "${EXCLUDES[@]/%/-}"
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

# installed sizes, largest first (KiB), so bloat stays visible
# shellcheck disable=SC2016  # dpkg-query format string
in_chroot "${TMP}" dpkg-query -W -f='${Installed-Size}\t${binary:Package}\n' | sort -rn > "${STAGES_DIR}/${NAME}.sizes.txt.tmp"

# Every unsatisfied Recommends must be a deliberate exclusion.
printf '%s\n' "${EXCLUDES[@]}" > "${STAGES_DIR}/${NAME}.excludes.tmp"
if ! python3 -I "${ZACOS_REPO}/scripts/recommends-report.py" "${TMP}" \
        "${STAGES_DIR}/${NAME}.excludes.tmp" "${STAGES_DIR}/${NAME}.missing-recommends.txt.tmp"; then
    cat "${STAGES_DIR}/${NAME}.missing-recommends.txt.tmp" >&2
    die "unsatisfied Recommends not covered by config/packages/exclude.list (see above)"
fi
rm -f -- "${STAGES_DIR:?}/${NAME}.excludes.tmp"

# Automatic security updates must match Ubuntu's archive (os-release says zacOS).
# shellcheck disable=SC2016  # Python code run inside the chroot
in_chroot "${TMP}" python3 -I -c '
import importlib.machinery, importlib.util, apt
loader = importlib.machinery.SourceFileLoader("uu", "/usr/bin/unattended-upgrade")
spec = importlib.util.spec_from_loader("uu", loader)
uu = importlib.util.module_from_spec(spec)
loader.exec_module(uu)
allowed = uu.get_allowed_origins()
print("Allowed origins are:", allowed)
cache = apt.Cache()
shown = ok = 0
for pkg in sorted(cache, key=lambda p: p.name):
    if not pkg.is_installed or not pkg.candidate:
        continue
    for o in pkg.candidate.origins:
        if o.archive.endswith("-security"):
            hit = uu.is_allowed_origin(o, allowed)
            print("%s %s: o=%s,a=%s -> %s" % (pkg.name, pkg.candidate.version, o.origin, o.archive,
                                               "allowed" if hit else "NOT allowed"))
            shown += 1; ok += bool(hit)
    if shown >= 8:
        break
if not ok:
    raise SystemExit("no installed package from the -security pocket is allowed for unattended upgrades")
' > "${STAGES_DIR}/${NAME}.unattended-upgrades.txt.tmp"
in_chroot "${TMP}" unattended-upgrade --dry-run --debug >> "${STAGES_DIR}/${NAME}.unattended-upgrades.txt.tmp" 2>&1 \
    || die "unattended-upgrade --dry-run failed (see ${STAGES_DIR}/${NAME}.unattended-upgrades.txt.tmp)"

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

for f in manifest sizes.txt missing-recommends.txt unattended-upgrades.txt; do
    mv -f -- "${STAGES_DIR}/${NAME}.${f}.tmp" "${STAGES_DIR}/${NAME}.${f}"
done
stage_commit "${NAME}" "${KEY}"
stage_done "stage ${NAME}"
