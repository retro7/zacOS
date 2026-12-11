#!/usr/bin/env bash
# Shared helpers for the zacOS build scripts. Source it; do not execute it.
#
# Safety model (PLAN.md section 4):
#  * every build script calls zacos_init, which re-executes the script inside a
#    private mount namespace, so a crash can never leave mounts behind on the host;
#  * all mounts go through chroot_mount, which registers an EXIT trap that
#    unmounts them in reverse order;
#  * all deletions go through safe_rm, which only deletes below ZACOS_BUILD_DIR,
#    refuses when anything is mounted below the target and uses --one-file-system;
#  * package-manager commands only ever run through in_chroot, which refuses to
#    run unless the target is a prepared rootfs below ZACOS_BUILD_DIR.
set -euo pipefail

ZACOS_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
readonly ZACOS_REPO

# ---------------------------------------------------------------- logging
log()  { printf '\033[1;34m[zacos]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[zacos] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[zacos] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- config
load_config() {
    # shellcheck source=../build.conf
    source "${ZACOS_REPO}/build.conf"

    case "${PROFILE}" in full|dev) ;; *) die "PROFILE must be 'full' or 'dev' (got '${PROFILE}')";; esac
    case "${BROWSER}" in firefox|falkon) ;; *) die "BROWSER must be 'firefox' or 'falkon' (got '${BROWSER}')";; esac
    case "${COMPRESS}" in max|fast) ;; *) die "COMPRESS must be 'max' or 'fast' (got '${COMPRESS}')";; esac

    local bd="${ZACOS_BUILD_DIR:-${ZACOS_REPO}/build}"
    [[ "${bd}" == /* ]] || die "ZACOS_BUILD_DIR must be an absolute path (got '${bd}')"
    bd="$(realpath -m -- "${bd}")"
    # Refuse obviously dangerous build directories: the build deletes things below it.
    case "${bd}" in
        /|/bin|/boot|/dev|/etc|/home|/lib|/lib64|/opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/var|/mnt|/media)
            die "ZACOS_BUILD_DIR='${bd}' is a system directory; refusing" ;;
    esac
    [[ "$(tr -cd '/' <<<"${bd}" | wc -c)" -ge 2 ]] || die "ZACOS_BUILD_DIR='${bd}' is too shallow; use a dedicated directory"
    # The build dir may live inside the repo (the default build/), but must not
    # be the repo itself or one of its ancestors.
    [[ "${ZACOS_REPO}/" != "${bd}/"* ]] || die "ZACOS_BUILD_DIR='${bd}' is or contains the repository; refusing"
    ZACOS_BUILD_DIR="${bd}"

    # shellcheck disable=SC2034  # used by the scripts that source this file
    {
    STAGES_DIR="${ZACOS_BUILD_DIR}/stages"
    CACHE_DIR="${ZACOS_BUILD_DIR}/cache"
    APT_CACHE_DIR="${CACHE_DIR}/apt-archives"
    DEBS_DIR="${ZACOS_BUILD_DIR}/debs"
    ISO_ROOT="${ZACOS_BUILD_DIR}/iso-root"
    ISO_DIR="${ZACOS_BUILD_DIR}/iso"
    TEST_DIR="${ZACOS_BUILD_DIR}/test"
    }
    export ZACOS_BUILD_DIR PROFILE BROWSER COMPRESS
}

# ---------------------------------------------------------------- entry point
# zacos_init "$@" — call first thing in every build script.
zacos_init() {
    [[ "$(id -u)" -eq 0 ]] || die "the build must run as root (it uses debootstrap, mount and chroot)"
    load_config
    if [[ "${ZACOS_MOUNT_NS:-}" != "$$" ]]; then
        # Re-exec in a private mount namespace: mounts made by the build are
        # invisible to the host and vanish when the script exits, whatever happens.
        command -v unshare >/dev/null || die "unshare(1) is required"
        local script
        script="$(realpath -- "$0")"
        # exec keeps our PID, so ZACOS_MOUNT_NS=$$ marks "already inside" for
        # this script only (a child script gets its own namespace).
        exec unshare --mount --propagation private -- /usr/bin/env ZACOS_MOUNT_NS="$$" bash "${script}" "$@"
    fi
    trap _zacos_on_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    mkdir -p -- "${ZACOS_BUILD_DIR}"
}

# ---------------------------------------------------------------- paths
# assert_build_path PATH — PATH must be strictly below ZACOS_BUILD_DIR.
assert_build_path() {
    local p="${1:?assert_build_path: empty path}"
    local rp
    rp="$(realpath -m -- "${p}")"
    [[ "${rp}" == "${ZACOS_BUILD_DIR:?}/"?* ]] || die "path '${p}' (-> '${rp}') is not below ZACOS_BUILD_DIR='${ZACOS_BUILD_DIR}'"
    printf '%s\n' "${rp}"
}

# mounts_below PATH — print every mount point equal to or below PATH.
mounts_below() {
    local p
    p="$(realpath -m -- "${1:?mounts_below: empty path}")" || exit 1
    # Field 5 of mountinfo is the mount point, with spaces etc. octal-escaped.
    awk '{print $5}' /proc/self/mountinfo | while IFS= read -r mp; do
        mp="$(printf '%b' "${mp}")"
        if [[ "${mp}" == "${p}" || "${mp}" == "${p}/"* ]]; then
            printf '%s\n' "${mp}"
        fi
    done
}

# safe_rm PATH — delete a build artefact, refusing anything dangerous.
safe_rm() {
    local target
    target="$(assert_build_path "${1:?safe_rm: empty path}")" || exit 1
    [[ -e "${target}" || -L "${target}" ]] || return 0
    local busy
    busy="$(mounts_below "${target}")"
    if [[ -n "${busy}" ]]; then
        die "refusing to delete '${target}': still mounted below it:
${busy}
Unmount these first (or simply re-run: the build uses a private mount namespace)."
    fi
    rm -rf --one-file-system -- "${target:?}"
}

# ---------------------------------------------------------------- mounts
declare -a ZACOS_MOUNTS=()

_zacos_mount() {
    # _zacos_mount MOUNTPOINT mount-args... — mount and register for cleanup.
    local mp="$1"; shift
    [[ -e "${mp}" ]] || mkdir -p -- "${mp}"
    mount "$@" "${mp}"
    ZACOS_MOUNTS+=("${mp}")
}

# chroot_mount ROOT — prepare ROOT for chroot use: proc, sys, dev, dev/pts, run,
# the shared apt .deb cache and DNS. Everything is undone by chroot_umount or,
# if the script dies, by the EXIT trap.
chroot_mount() {
    local root
    root="$(assert_build_path "${1:?chroot_mount: empty root}")" || exit 1
    [[ -x "${root}/usr/bin/dpkg" ]] || die "'${root}' does not look like a Debian rootfs"
    [[ -z "$(mounts_below "${root}")" ]] || die "'${root}' already has mounts below it"

    _zacos_mount "${root}/proc"    -t proc   -o nosuid,nodev,noexec proc
    # Maintainer scripts must not change host kernel settings.
    _zacos_mount "${root}/proc/sys" --bind "${root}/proc/sys"
    mount -o remount,bind,ro "${root}/proc/sys"
    if [[ -e "${root}/proc/sysrq-trigger" ]]; then
        _zacos_mount "${root}/proc/sysrq-trigger" --bind "${root}/proc/sysrq-trigger"
        mount -o remount,bind,ro "${root}/proc/sysrq-trigger"
    fi
    _zacos_mount "${root}/sys"     -t sysfs  -o ro,nosuid,nodev,noexec sysfs
    # A private /dev: nodev tmpfs with only the standard pseudo-devices
    # (individually bind-mounted from the host), a private devpts instance and
    # no block devices, so nothing in the chroot can reach the host's disks.
    _zacos_mount "${root}/dev"     -t tmpfs  -o mode=0755,nosuid,nodev,size=8m tmpfs
    local d
    for d in null zero full random urandom tty console; do
        [[ -c "/dev/${d}" ]] || die "host /dev/${d} is not a character device"
        : > "${root}/dev/${d}"
        _zacos_mount "${root}/dev/${d}" --bind "/dev/${d}"
    done
    _zacos_mount "${root}/dev/pts" -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 devpts
    ln -s pts/ptmx "${root}/dev/ptmx"
    ln -s /proc/self/fd "${root}/dev/fd"
    ln -s /proc/self/fd/0 "${root}/dev/stdin"
    ln -s /proc/self/fd/1 "${root}/dev/stdout"
    ln -s /proc/self/fd/2 "${root}/dev/stderr"
    _zacos_mount "${root}/dev/shm" -t tmpfs  -o mode=1777,nosuid,nodev tmpfs
    _zacos_mount "${root}/run"     -t tmpfs  -o mode=0755,nosuid,nodev tmpfs
    mkdir -p -- "${APT_CACHE_DIR}/partial"
    _zacos_mount "${root}/var/cache/apt/archives" --bind "${APT_CACHE_DIR}"

    # DNS for the chroot lives on the tmpfs /run, so nothing of the host's
    # resolver configuration can end up in the image. /etc/resolv.conf is
    # pointed at it (systemd-resolved's stub path) — that symlink is also the
    # correct final state of the image.
    mkdir -p -- "${root}/run/systemd/resolve"
    cat /etc/resolv.conf > "${root}/run/systemd/resolve/stub-resolv.conf"
    if [[ ! -L "${root}/etc/resolv.conf" ]]; then
        rm -f -- "${root:?}/etc/resolv.conf"
        ln -s ../run/systemd/resolve/stub-resolv.conf "${root}/etc/resolv.conf"
    fi

    # Never start services inside the chroot (PLAN.md 4.5).
    printf '#!/bin/sh\n# zacOS build: do not start services in the chroot\nexit 101\n' > "${root}/usr/sbin/policy-rc.d"
    chmod 0755 "${root}/usr/sbin/policy-rc.d"

    assert_chroot_isolated "${root}"
}

# assert_chroot_isolated ROOT — fail unless the prepared chroot shows no block
# device and has a read-only /proc/sys.
assert_chroot_isolated() {
    local root="$1" blk
    blk="$(find "${root}/dev" -xdev -type b 2>/dev/null | head -n 5)"
    [[ -z "${blk}" ]] || die "block device nodes visible in chroot ${root}: ${blk}"
    awk -v mp="${root}/proc/sys" '$5 == mp { split($6, o, ","); for (i in o) if (o[i] == "ro") ok = 1 } END { exit !ok }' \
        /proc/self/mountinfo || die "${root}/proc/sys is not mounted read-only"
    awk -v mp="${root}/dev" '$5 == mp { split($6, o, ","); for (i in o) if (o[i] == "nodev") ok = 1 } END { exit !ok }' \
        /proc/self/mountinfo || die "${root}/dev is not mounted nodev"
}

# chroot_bind ROOT HOSTDIR INNERDIR [ro] — bind a build directory into a
# chroot prepared by chroot_mount (e.g. the tools chroot). Registered for
# cleanup like every other mount.
chroot_bind() {
    local root src inner
    root="$(assert_build_path "${1:?chroot_bind: empty root}")" || exit 1
    src="$(assert_build_path "${2:?chroot_bind: empty source}")" || exit 1
    [[ "${3:?chroot_bind: empty target}" == /* && "${3}" != *..* ]] || die "chroot_bind: target must be an absolute path without .."
    inner="${root}${3}"
    [[ -d "${src}" ]] || die "chroot_bind: '${src}' is not a directory"
    _zacos_mount "${inner}" --bind "${src}"
    if [[ "${4:-}" == ro ]]; then
        mount -o remount,bind,ro "${inner}"
    fi
}

# chroot_umount ROOT — undo chroot_mount for ROOT (leaves policy-rc.d in place;
# remove_policy_rc_d is a separate, explicit step before squashing).
chroot_umount() {
    local root
    root="$(assert_build_path "${1:?chroot_umount: empty root}")" || exit 1
    local i mp
    for (( i=${#ZACOS_MOUNTS[@]}-1; i>=0; i-- )); do
        mp="${ZACOS_MOUNTS[i]}"
        if [[ "${mp}" == "${root}/"* ]]; then
            _zacos_umount_one "${mp}"
            unset 'ZACOS_MOUNTS[i]'
        fi
    done
    ZACOS_MOUNTS=("${ZACOS_MOUNTS[@]}")
    local left
    left="$(mounts_below "${root}")"
    [[ -z "${left}" ]] || die "mounts still present below '${root}':
${left}"
}

_zacos_umount_one() {
    local mp="$1"
    mountpoint -q -- "${mp}" || return 0
    local _
    for _ in 1 2 3 4 5; do
        umount -- "${mp}" 2>/dev/null && return 0
        sleep 1
    done
    warn "lazy-unmounting busy mount ${mp}"
    umount -l -- "${mp}"
}

_zacos_on_exit() {
    local rc=$?
    local i
    for (( i=${#ZACOS_MOUNTS[@]}-1; i>=0; i-- )); do
        _zacos_umount_one "${ZACOS_MOUNTS[i]}" || warn "could not unmount ${ZACOS_MOUNTS[i]}"
    done
    ZACOS_MOUNTS=()
    if [[ ${rc} -ne 0 ]]; then
        warn "$(basename -- "$0") failed with exit code ${rc}"
    fi
    return "${rc}"
}

remove_policy_rc_d() {
    local root
    root="$(assert_build_path "${1:?remove_policy_rc_d: empty root}")" || exit 1
    rm -f -- "${root}/usr/sbin/policy-rc.d"
}

# clean_rootfs ROOT — remove caches, logs and per-machine state from an
# unmounted rootfs before it is squashed.
clean_rootfs() {
    local r
    r="$(assert_build_path "${1:?clean_rootfs: empty root}")" || exit 1
    [[ -z "$(mounts_below "${r}")" ]] || die "clean_rootfs: '${r}' still has mounts"
    [[ -x "${r:?}/usr/bin/dpkg" ]] || die "clean_rootfs: '${r}' is not a rootfs"
    find "${r:?}/var/cache/apt/archives" -xdev -maxdepth 1 -type f -name '*.deb' -delete
    find "${r:?}/var/cache/apt" -xdev -maxdepth 1 -type f -name '*.bin' -delete
    find "${r:?}/var/lib/apt/lists" -xdev -mindepth 1 -maxdepth 1 -type f ! -name lock -delete
    find "${r:?}/tmp" "${r:?}/var/tmp" -xdev -mindepth 1 -delete
    find "${r:?}/var/log" -xdev -type f \( -name '*.log' -o -name '*.gz' -o -name '*.[0-9]' \) -delete
    rm -f -- "${r:?}/root/.bash_history" "${r:?}"/boot/*.old
    [[ -L "${r:?}/var/lib/dbus/machine-id" ]] || rm -f -- "${r:?}/var/lib/dbus/machine-id"
    # Empty machine-id: systemd generates a unique one on every (live) boot.
    : > "${r:?}/etc/machine-id"
    # No proxy or build-host configuration may leak into the image.
    if grep -rqsiE '(^|[^a-z])proxy' "${r:?}/etc/apt/apt.conf.d" "${r:?}/etc/environment"; then
        die "proxy configuration found in ${r}/etc"
    fi
}

# ---------------------------------------------------------------- chroot exec
# in_chroot ROOT CMD [ARGS...] — the only way the build runs anything inside a
# rootfs, in particular apt and dpkg. It refuses to run unless ROOT is a rootfs
# below ZACOS_BUILD_DIR that was prepared by chroot_mount in this process.
in_chroot() {
    local root
    root="$(assert_build_path "${1:?in_chroot: empty root}")" || exit 1
    shift
    [[ $# -gt 0 ]] || die "in_chroot: no command given"
    [[ "${root}" != "/" ]] || die "in_chroot: refusing to use / as chroot"
    local m found=0
    for m in "${ZACOS_MOUNTS[@]}"; do
        [[ "${m}" == "${root}/proc" ]] && found=1
    done
    [[ ${found} -eq 1 ]] || die "in_chroot: '${root}' was not prepared with chroot_mount"
    [[ -x "${root}/usr/sbin/policy-rc.d" ]] || die "in_chroot: policy-rc.d missing in '${root}'"
    # Without CAP_MKNOD nothing in the chroot can create its own device nodes
    # (e.g. a block device for a host disk); no module loading or raw I/O either.
    # A clean environment: no host proxy settings, locale or PATH leak into the image.
    setpriv --bounding-set -mknod,-sys_module,-sys_rawio --inh-caps -mknod,-sys_module,-sys_rawio \
        chroot "${root}" /usr/bin/env -i \
        HOME=/root TERM="${TERM:-dumb}" LANG=C.UTF-8 LC_ALL=C.UTF-8 \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true \
        "$@"
}

# chroot_apt ROOT ARGS... — apt-get inside the chroot with build-friendly options.
chroot_apt() {
    local root="${1:?}"; shift
    in_chroot "${root}" apt-get -y -q \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
        -o APT::Keep-Downloaded-Packages=true \
        "$@"
}

# ---------------------------------------------------------------- package lists
# read_package_list FILE... — print package names, honouring per-line filters:
#   pkg                      always
#   [dev] pkg / [full] pkg   only for that PROFILE
#   [browser=falkon] pkg     only for that BROWSER
# Comments start with '#'.
read_package_list() {
    local f line tag pkg
    for f in "$@"; do
        [[ -f "${f}" ]] || die "package list '${f}' not found"
        while IFS= read -r line || [[ -n "${line}" ]]; do
            line="${line%%#*}"
            line="$(xargs <<<"${line}")"
            [[ -n "${line}" ]] || continue
            tag=""
            if [[ "${line}" == \[*\]* ]]; then
                tag="${line%%]*}"; tag="${tag#[}"
                line="$(xargs <<<"${line#*]}")"
            fi
            for pkg in ${line}; do
                case "${tag}" in
                    "") ;;
                    dev|full) [[ "${PROFILE}" == "${tag}" ]] || continue ;;
                    browser=*) [[ "${BROWSER}" == "${tag#browser=}" ]] || continue ;;
                    *) die "${f}: unknown tag [${tag}]" ;;
                esac
                printf '%s\n' "${pkg}"
            done
        done < "${f}"
    done
}

# ---------------------------------------------------------------- stage cache
# A stage is a directory below STAGES_DIR plus a "<name>.stamp" file holding a
# hash of everything the stage was built from. A stage is valid only if its
# stamp matches; it is built in "<name>.tmp" and renamed when complete.
stage_valid() {
    local name="$1" key="$2"
    [[ -d "${STAGES_DIR}/${name}" && -f "${STAGES_DIR}/${name}.stamp" ]] || return 1
    [[ "$(cat "${STAGES_DIR}/${name}.stamp")" == "${key}" ]]
}

stage_commit() {
    local name="$1" key="$2"
    safe_rm "${STAGES_DIR}/${name}"
    rm -f -- "${STAGES_DIR:?}/${name}.stamp"
    mv -T -- "${STAGES_DIR}/${name}.tmp" "${STAGES_DIR}/${name}"
    printf '%s\n' "${key}" > "${STAGES_DIR}/${name}.stamp"
}

# hash_inputs ARG... — sha256 over strings and (if they are files) file contents.
hash_inputs() {
    local a
    for a in "$@"; do
        printf 'arg:%s\n' "${a}"
        if [[ -f "${a}" ]]; then sha256sum < "${a}"; fi
    done | sha256sum | cut -d' ' -f1
}

# copy_tree SRC DST — copy a rootfs preserving everything (hardlinks, xattrs, ACLs).
copy_tree() {
    local src dst
    src="$(assert_build_path "$1")" || exit 1
    dst="$(assert_build_path "$2")" || exit 1
    [[ ! -e "${dst}" ]] || die "copy_tree: destination '${dst}' exists"
    [[ -z "$(mounts_below "${src}")" ]] || die "copy_tree: '${src}' has mounts below it"
    cp -a --reflink=auto -- "${src}" "${dst}"
}

# subst_file IN OUT — replace @VARS@ placeholders with build configuration values.
subst_file() {
    sed -e "s|@ZACOS_NAME@|${ZACOS_NAME}|g" \
        -e "s|@ZACOS_ID@|${ZACOS_ID}|g" \
        -e "s|@ZACOS_VERSION@|${ZACOS_VERSION}|g" \
        -e "s|@ZACOS_PKG_VERSION@|${ZACOS_PKG_VERSION}|g" \
        -e "s|@ZACOS_HOME_URL@|${ZACOS_HOME_URL}|g" \
        -e "s|@ZACOS_HOSTNAME@|${ZACOS_HOSTNAME}|g" \
        -e "s|@ZACOS_MAINTAINER@|${ZACOS_MAINTAINER}|g" \
        -e "s|@ZACOS_SUITE@|${ZACOS_SUITE}|g" \
        -e "s|@ZACOS_ARCH@|${ZACOS_ARCH}|g" \
        -e "s|@ZACOS_LIVE_USER@|${ZACOS_LIVE_USER}|g" \
        -e "s|@ZACOS_ISO_LABEL@|${ZACOS_ISO_LABEL}|g" \
        -e "s|@ZACOS_IMAGE_MIRROR@|${ZACOS_IMAGE_MIRROR}|g" \
        -e "s|@ZACOS_IMAGE_SECURITY_MIRROR@|${ZACOS_IMAGE_SECURITY_MIRROR}|g" \
        -e "s|@ZACOS_MIRROR@|${ZACOS_MIRROR}|g" \
        -e "s|@ZACOS_SECURITY_MIRROR@|${ZACOS_SECURITY_MIRROR}|g" \
        -e "s|@ZACOS_COMPONENTS@|${ZACOS_COMPONENTS}|g" \
        "$1" > "$2"
    if grep -q '@ZACOS_[A-Z_]*@' "$2"; then
        die "unsubstituted placeholder in $1: $(grep -o '@ZACOS_[A-Z_]*@' "$2" | sort -u | tr '\n' ' ')"
    fi
}

# timer helpers
stage_start() { ZACOS_STAGE_T0=$(date +%s); log "== $* =="; }
stage_done()  { log "== done: $* ($(( $(date +%s) - ZACOS_STAGE_T0 )) s) =="; }
