#!/usr/bin/env bash
# Build our own packages: packages/zacos-*/ -> $ZACOS_BUILD_DIR/debs/*.deb
#
# Layout of a package source directory: the file tree as installed, plus
# DEBIAN/ (control, maintainer scripts, conffiles, triggers). Any file named
# "*.in" is passed through subst_file (@ZACOS_*@ placeholders from build.conf)
# and installed without the suffix. A package is only rebuilt when its sources
# or the build configuration change, so its .deb (and everything downstream)
# stays byte-identical otherwise.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

command -v dpkg-deb >/dev/null || die "dpkg-deb is required on the build host"

# hash of a source tree: relative paths, modes and contents
tree_hash() {
    (cd "$1" && find . \( -type f -o -type l -o -type d \) -printf '%P %y %m %l\n' | LC_ALL=C sort \
        && find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum) | sha256sum | cut -d' ' -f1
}

stage_start "zacos packages"
mkdir -p -- "${DEBS_DIR}"
STAGING="${DEBS_DIR}/.staging"

shopt -s nullglob
built=0
present=()
for src in "${ZACOS_REPO}"/packages/zacos-*/; do
    src="${src%/}"
    name="$(basename -- "${src}")"
    [[ -f "${src}/DEBIAN/control.in" ]] || die "${name}: DEBIAN/control.in missing"
    present+=("${name}")

    key="$(hash_inputs "v1" "$(tree_hash "${src}")" "${ZACOS_REPO}/scripts/30-debs.sh" "${ZACOS_REPO}/scripts/lib.sh" \
        "${ZACOS_REPO}/build.conf" "${ZACOS_NAME}" "${ZACOS_ID}" "${ZACOS_VERSION}" "${ZACOS_PKG_VERSION}" \
        "${ZACOS_HOME_URL}" "${ZACOS_HOSTNAME}" "${ZACOS_MAINTAINER}" "${ZACOS_SUITE}" "${ZACOS_LIVE_USER}")"
    deb="${DEBS_DIR}/${name}_${ZACOS_PKG_VERSION}_all.deb"
    if [[ -f "${deb}" && -f "${DEBS_DIR}/${name}.stamp" && "$(cat "${DEBS_DIR}/${name}.stamp")" == "${key}" ]]; then
        log "${name}: up to date"
        continue
    fi

    work="${STAGING}/${name}"
    safe_rm "${work}"
    mkdir -p -- "${work}"
    cp -a -- "${src}/." "${work}/"

    # Substitute *.in templates.
    while IFS= read -r -d '' tmpl; do
        subst_file "${tmpl}" "${tmpl%.in}"
        chmod --reference="${tmpl}" -- "${tmpl%.in}"
        rm -f -- "${tmpl}"
    done < <(find "${work}" -type f -name '*.in' -print0)

    # Normalise permissions: git only tracks the executable bit.
    find "${work}" -type d -exec chmod 0755 {} +
    find "${work}" -type f -perm /0111 -exec chmod 0755 {} +
    find "${work}" -type f ! -perm /0111 -exec chmod 0644 {} +
    for s in preinst postinst prerm postrm config; do
        [[ ! -f "${work}/DEBIAN/${s}" ]] || chmod 0755 "${work}/DEBIAN/${s}"
    done

    # Sanity checks on the control file.
    ctl="${work}/DEBIAN/control"
    [[ "$(sed -n 's/^Package: //p' "${ctl}")" == "${name}" ]] || die "${name}: Package field does not match directory name"
    [[ "$(sed -n 's/^Version: //p' "${ctl}")" == "${ZACOS_PKG_VERSION}" ]] || die "${name}: Version must be @ZACOS_PKG_VERSION@"
    [[ "$(sed -n 's/^Architecture: //p' "${ctl}")" == all ]] || die "${name}: only Architecture: all is supported"
    if [[ -f "${work}/DEBIAN/conffiles" ]]; then
        while IFS= read -r cf; do
            [[ -n "${cf}" ]] || continue
            [[ -f "${work}${cf}" ]] || die "${name}: conffile ${cf} is not in the package"
        done < "${work}/DEBIAN/conffiles"
    fi
    size_kb="$(du -sk --exclude=DEBIAN "${work}" | cut -f1)"
    printf 'Installed-Size: %s\n' "${size_kb}" >> "${ctl}"

    # Fixed member timestamps: rebuilding unchanged sources gives the same .deb.
    epoch="$(date -d '2026-01-01 00:00:00 UTC' +%s)"
    find "${work}" -exec touch -h -d "@${epoch}" {} +
    rm -f -- "${deb}" "${DEBS_DIR}/${name}.stamp"
    SOURCE_DATE_EPOCH="${epoch}" dpkg-deb --root-owner-group -Zxz --build "${work}" "${deb}" >/dev/null
    printf '%s\n' "${key}" > "${DEBS_DIR}/${name}.stamp"
    safe_rm "${work}"
    log "${name}: built $(basename -- "${deb}")"
    built=$((built + 1))
done
[[ ${#present[@]} -gt 0 ]] || die "no packages/zacos-*/ found"

# Drop .debs of packages that no longer exist or have another version.
for f in "${DEBS_DIR}"/*.deb; do
    base="$(basename -- "${f}")"
    keep=0
    for n in "${present[@]}"; do
        [[ "${base}" == "${n}_${ZACOS_PKG_VERSION}_all.deb" ]] && keep=1
    done
    if [[ ${keep} -eq 0 ]]; then
        log "removing stale ${base}"
        rm -f -- "${f}"
    fi
done
safe_rm "${STAGING}"
stage_done "zacos packages (${built} rebuilt)"
