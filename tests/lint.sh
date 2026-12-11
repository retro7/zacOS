#!/usr/bin/env bash
# Static checks for the repository (make lint). Needs: shellcheck, python3;
# grub-script-check is used when available. Does not need root or a build.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "${REPO}"
fails=0
mark=0
pass() { printf 'ok    %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
# begin; ...checks...; done_section NAME — prints "ok NAME" only if the section added no failure.
begin() { mark=${fails}; }
done_section() { [[ ${fails} -ne ${mark} ]] || pass "$*"; }

command -v shellcheck >/dev/null || { echo "shellcheck is not installed (apt-get install shellcheck)" >&2; exit 2; }

# ------------------------------------------------------------ shell scripts
mapfile -t BASH_SCRIPTS < <(ls scripts/*.sh tests/*.sh)
mapfile -t MAINT_SCRIPTS < <(find packages -path '*/DEBIAN/*' -type f \
    \( -name preinst -o -name postinst -o -name prerm -o -name postrm \
       -o -name 'preinst.in' -o -name 'postinst.in' -o -name 'prerm.in' -o -name 'postrm.in' \) | sort)
mapfile -t PKG_EXEC < <(find packages -type f -perm /0111 ! -path '*/DEBIAN/*' | sort)

if shellcheck -x "${BASH_SCRIPTS[@]}"; then pass "shellcheck: ${#BASH_SCRIPTS[@]} build/test scripts"; else fail "shellcheck: build/test scripts"; fi
if shellcheck -s sh "${MAINT_SCRIPTS[@]}"; then pass "shellcheck: ${#MAINT_SCRIPTS[@]} maintainer scripts"; else fail "shellcheck: maintainer scripts"; fi
if [[ ${#PKG_EXEC[@]} -eq 0 ]] || shellcheck "${PKG_EXEC[@]}"; then pass "shellcheck: ${#PKG_EXEC[@]} packaged executables"; else fail "shellcheck: packaged executables"; fi

begin
# PLAN 4.1: every build/test script starts with a shebang and set -euo pipefail.
for f in "${BASH_SCRIPTS[@]}"; do
    head -n1 "${f}" | grep -q '^#!/usr/bin/env bash$' || fail "${f}: first line must be #!/usr/bin/env bash"
    grep -m1 -E '^set ' "${f}" | grep -qx 'set -euo pipefail' || fail "${f}: first 'set' must be 'set -euo pipefail'"
    [[ -x "${f}" || "${f}" == scripts/lib.sh ]] || fail "${f}: not executable"
done
# Maintainer scripts are POSIX sh (Debian policy): at least set -e.
for f in "${MAINT_SCRIPTS[@]}"; do
    grep -m1 -E '^set ' "${f}" | grep -qE '^set -e' || fail "${f}: must use set -e"
done
done_section "script headers"

# Strip comments so explanations do not trigger the pattern checks below.
code_of() { sed -E 's/^[[:space:]]*#.*$//; s/[[:space:]]+#[[:space:]].*$//' "$1"; }

begin
# PLAN 4.2: deletions. Recursive rm only with --one-file-system and a checked
# variable (${VAR:?}); the only place doing it is safe_rm in lib.sh.
for f in scripts/*.sh tests/*.sh; do
    while IFS= read -r line; do
        if [[ "${line}" =~ (^|[^[:alnum:]_-])rm[[:space:]]+-[a-zA-Z]*[rR] ]]; then
            if [[ "${line}" != *--one-file-system* || "${line}" != *':?}'* ]]; then
                fail "${f}: recursive rm without --one-file-system and \${VAR:?}: ${line}"
            fi
        fi
    done < <(code_of "${f}")
done
done_section "recursive deletions"

begin
# PLAN 4.3: mount/umount/chroot only inside lib.sh (one place, with traps).
for f in scripts/*.sh tests/*.sh; do
    [[ "${f}" == scripts/lib.sh ]] && continue
    if code_of "${f}" | grep -nE '(^|[[:space:];|&(])(u?mount|chroot)[[:space:]]' ; then
        fail "${f}: mount/umount/chroot must go through scripts/lib.sh"
    fi
done
done_section "mount/chroot only in lib.sh"

begin
# PLAN 4.4: apt/dpkg never on the host. In scripts/, any apt*/dpkg command
# (dpkg-deb, which only builds archives, excepted) must be passed to
# in_chroot/chroot_apt or live in a quoted block run by in_chroot.
for f in scripts/*.sh; do
    [[ "${f}" == scripts/lib.sh ]] && continue
    bad="$(code_of "${f}" | awk '
        inblock { if ($0 ~ /^[[:space:]]*'"'"'/) inblock = 0; next }
        /in_chroot[^#]*-c '"'"'[[:space:]]*$/ { inblock = 1; next }
        /(^|[[:space:];|&(])(apt|apt-get|apt-cache|dpkg|dpkg-query|dpkg-divert|dpkg-reconfigure|debconf-set-selections|update-initramfs|locale-gen|update-locale)([[:space:]]|$)/ {
            if ($0 !~ /(in_chroot|chroot_apt)[[:space:]]/) print f ":" NR ": " $0
        }' f="${f}")"
    if [[ -n "${bad}" ]]; then
        fail "package-manager command outside in_chroot:"; printf '%s\n' "${bad}"
    fi
done
done_section "apt/dpkg only via in_chroot"

begin
# PLAN 4.5: policy-rc.d is installed by chroot_mount and removed before squashing.
grep -q 'exit 101' scripts/lib.sh || fail "lib.sh: policy-rc.d returning 101 not found"
grep -q 'remove_policy_rc_d' scripts/40-rootfs.sh || fail "40-rootfs.sh: policy-rc.d is not removed"
done_section "policy-rc.d"

# ------------------------------------------------------------ other files
for py in tests/qmp.py scripts/recommends-report.py; do
    if python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "${py}"; then
        pass "python syntax: ${py}"
    else
        fail "python syntax: ${py}"
    fi
done

if command -v grub-script-check >/dev/null; then
    tmp="$(mktemp)"
    sed 's/@ZACOS_[A-Z_]*@/zacOS/g' iso/grub.cfg.in > "${tmp}"
    if grub-script-check "${tmp}"; then pass "grub-script-check: iso/grub.cfg.in"; else fail "grub-script-check: iso/grub.cfg.in"; fi
    rm -f -- "${tmp}"
else
    printf 'skip  grub-script-check not installed\n'
fi

begin
# Package lists parse for every PROFILE/BROWSER combination.
for profile in full dev; do
    for browser in firefox falkon; do
        if ! out="$(PROFILE="${profile}" BROWSER="${browser}" ZACOS_BUILD_DIR="${REPO}/build" bash -c '
                source scripts/lib.sh; load_config
                read_package_list config/packages/*.list' 2>&1)"; then
            fail "package lists (PROFILE=${profile} BROWSER=${browser}): ${out}"
        fi
    done
done
done_section "package lists"

begin
# zacos-* package sources: control template, matching name, conffiles exist.
for d in packages/zacos-*/; do
    n="$(basename "${d}")"
    c="${d}DEBIAN/control.in"
    [[ -f "${c}" ]] || { fail "${n}: DEBIAN/control.in missing"; continue; }
    grep -qx "Package: ${n}" "${c}" || fail "${n}: Package field mismatch"
    grep -qx 'Version: @ZACOS_PKG_VERSION@' "${c}" || fail "${n}: Version must come from build.conf"
    if [[ -f "${d}DEBIAN/conffiles" ]]; then
        while IFS= read -r cf; do
            [[ -z "${cf}" || -f "${d}${cf#/}" || -f "${d}${cf#/}.in" ]] || fail "${n}: conffile ${cf} missing"
        done < "${d}DEBIAN/conffiles"
    fi
done
done_section "package sources"

begin
# Every tuning value is documented (PLAN M1): each sysctl key and the other
# tuning knobs must be mentioned in docs/TUNING.md.
while IFS='=' read -r key _; do
    key="$(xargs <<<"${key}")"
    grep -qF -- "${key}" docs/TUNING.md || fail "docs/TUNING.md does not explain ${key}"
done < <(grep -hEv '^[[:space:]]*(#|$)' packages/zacos-tuning/usr/lib/sysctl.d/*.conf)
for word in zram-size compression-algorithm swap-priority SystemMaxUse RuntimeMaxUse MaxFileSec \
            mq-deadline bfq preempt=full NetworkManager-wait-online fstrim.timer COMPRESS=zstd \
            power-profiles-daemon thermald systemd-oomd tcp_bbr; do
    grep -qF -- "${word}" docs/TUNING.md || fail "docs/TUNING.md does not explain ${word}"
done
done_section "docs/TUNING.md coverage"

# No Apple names or trademarks in anything we ship or build with.
if grep -rniE '\b(apple|macos|mac ?os ?x|osx|cupertino|icloud|aqua|siri)\b' \
        --exclude=lint.sh packages iso config scripts tests build.conf Makefile docs/TUNING.md; then
    fail "Apple names/trademarks found (see above)"
else
    pass "no Apple names/trademarks"
fi

if [[ ${fails} -gt 0 ]]; then
    echo "lint: ${fails} problem(s)"
    exit 1
fi
echo "lint: all checks passed"
