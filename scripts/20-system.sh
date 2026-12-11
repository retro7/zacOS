#!/usr/bin/env bash
# Stage "system": base + every Ubuntu package from config/packages/*.list for
# the selected PROFILE/BROWSER, plus locale/timezone/keyboard defaults.
# No zacos-* package is installed here, so editing packages/zacos-* never
# invalidates this (expensive) stage.
# Output: $ZACOS_BUILD_DIR/stages/system
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"
[[ -f "${STAGES_DIR}/base.stamp" ]] || die "base stage missing; run scripts/10-base.sh first"

NAME=system
LISTS=(base hardware live desktop apps installer)
EXCLUDE_LIST="${ZACOS_REPO}/config/packages/exclude.list"
LIST_FILES=()
for l in "${LISTS[@]}"; do LIST_FILES+=("${ZACOS_REPO}/config/packages/${l}.list"); done

KEY="$(hash_inputs "v1" "$(cat "${STAGES_DIR}/base.stamp")" "${PROFILE}" "${BROWSER}" \
    "${ZACOS_LOCALES}" "${ZACOS_DEFAULT_LANG}" "${ZACOS_TIMEZONE}" "${ZACOS_XKB_LAYOUTS}" \
    "${ZACOS_REPO}/scripts/20-system.sh" "${ZACOS_REPO}/scripts/lib.sh" "${LIST_FILES[@]}" "${EXCLUDE_LIST}")"

if stage_valid "${NAME}" "${KEY}"; then
    log "stage ${NAME}: up to date (PROFILE=${PROFILE} BROWSER=${BROWSER})"
    exit 0
fi

# PLAN.md 4.8: Firefox comes from Mozilla's APT repository, never from a snap.
if [[ "${BROWSER}" == firefox ]]; then
    if ! curl -fsS --max-time 30 -o /dev/null https://packages.mozilla.org/apt/repo-signing-key.gpg; then
        die "BROWSER=firefox needs Mozilla's APT repository (packages.mozilla.org), which is not reachable from this machine.
Re-run with BROWSER=falkon, e.g.: make iso BROWSER=falkon"
    fi
fi

stage_start "stage ${NAME} (PROFILE=${PROFILE} BROWSER=${BROWSER})"
TMP="${STAGES_DIR}/${NAME}.tmp"
safe_rm "${TMP}"
copy_tree "${STAGES_DIR}/base" "${TMP}"

chroot_mount "${TMP}"
chroot_apt "${TMP}" update

# Debconf answers for the localisation packages (non-interactive install).
locale_lines=""
for l in ${ZACOS_LOCALES}; do locale_lines+="${locale_lines:+, }${l} ${l#*.}"; done
in_chroot "${TMP}" debconf-set-selections <<EOF
locales locales/locales_to_be_generated multiselect ${locale_lines}
locales locales/default_environment_locale select ${ZACOS_DEFAULT_LANG}
tzdata tzdata/Areas select ${ZACOS_TIMEZONE%%/*}
tzdata tzdata/Zones/${ZACOS_TIMEZONE%%/*} select ${ZACOS_TIMEZONE#*/}
keyboard-configuration keyboard-configuration/layoutcode string ${ZACOS_XKB_LAYOUTS}
keyboard-configuration keyboard-configuration/modelcode string pc105
keyboard-configuration keyboard-configuration/toggle select Alt+Shift
EOF

# Resolve the package lists.
PKGS=()
while IFS= read -r p; do
    if [[ "${p}" == "%kernel" ]]; then
        # The kernel image + modules that linux-image-generic depends on,
        # without linux-firmware and CPU microcode.
        deps="$(in_chroot "${TMP}" apt-cache show --no-all-versions linux-image-generic | sed -n 's/^Depends: //p')"
        found=0
        for d in ${deps//,/ }; do
            if [[ "${d}" =~ ^linux-(image|modules)-[0-9] ]]; then
                PKGS+=("${d}"); found=1
            fi
        done
        [[ ${found} -eq 1 ]] || die "could not resolve %kernel from linux-image-generic (Depends: ${deps})"
    else
        PKGS+=("${p}")
    fi
done < <(read_package_list "${LIST_FILES[@]}")
mapfile -t EXCLUDES < <(read_package_list "${EXCLUDE_LIST}")
for x in "${EXCLUDES[@]}"; do
    in_chroot "${TMP}" apt-cache show --no-all-versions "${x}" >/dev/null 2>&1 \
        || die "exclude.list: package '${x}' does not exist in ${ZACOS_SUITE}"
    for p in "${PKGS[@]}"; do
        [[ "${p}" != "${x}" ]] || die "'${x}' is both in a package list and in exclude.list"
    done
done
log "installing ${#PKGS[@]} packages with Recommends: ${PKGS[*]}"
log "excluded: ${EXCLUDES[*]:-(none)}"
# "pkg-" tells apt not to install pkg (build-time only; nothing is pinned).
chroot_apt "${TMP}" --install-recommends install "${PKGS[@]}" "${EXCLUDES[@]/%/-}"

# Locales, time zone (the packages honour the debconf answers above; make sure).
: > "${TMP}/etc/locale.gen"
for l in ${ZACOS_LOCALES}; do printf '%s %s\n' "${l}" "${l#*.}" >> "${TMP}/etc/locale.gen"; done
in_chroot "${TMP}" locale-gen
in_chroot "${TMP}" update-locale "LANG=${ZACOS_DEFAULT_LANG}"
[[ -e "${TMP}/usr/share/zoneinfo/${ZACOS_TIMEZONE}" ]] || die "unknown time zone ${ZACOS_TIMEZONE}"
ln -sfn "/usr/share/zoneinfo/${ZACOS_TIMEZONE}" "${TMP}/etc/localtime"
in_chroot "${TMP}" dpkg-reconfigure -f noninteractive tzdata

# snapd must never be present (it is pinned to -1 by config/apt as well).
# shellcheck disable=SC2016  # dpkg-query format string
if in_chroot "${TMP}" dpkg-query -W -f='${db:Status-Status}' snapd 2>/dev/null | grep -qx installed; then
    die "snapd got installed; check the package lists"
fi

chroot_umount "${TMP}"
stage_commit "${NAME}" "${KEY}"
stage_done "stage ${NAME}"
