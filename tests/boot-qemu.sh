#!/usr/bin/env bash
# Boot the zacOS ISO in QEMU (TCG, no KVM needed) and check the boot self-test.
#
#   tests/boot-qemu.sh [--mode bios|uefi|uefi-sb] [--mode ...] [--iso FILE]
#                      [--media cdrom|usb] [--timeout SECONDS] [--memory MB]
#
# Default: --mode bios --mode uefi, the ISO of the current PROFILE.
# Modes: bios = SeaBIOS; uefi = OVMF; uefi-sb = OVMF with Secure Boot enforced
# and Microsoft keys enrolled (exercises the signed shim -> GRUB -> kernel chain).
# --media usb attaches the ISO as a USB disk instead of a CD (hybrid MBR/GPT path).
#
# The VM announces itself through its SMBIOS product name ("zacos-selftest");
# only then does the ISO's GRUB add and select the self-test entry (serial
# console + zacos.selftest), so the ISO under test is byte-for-byte the one
# users get. The guest's zacos-selftest.service prints a report on the serial
# console; this script parses it and fails unless every check passes.
#
# Evidence per mode in $ZACOS_BUILD_DIR/test/<iso name>/<mode>[-usb]/: serial.log,
# selftest.txt (the report), checks.txt (verdicts), screenshots *.png.
# Only the QEMU process started here is ever killed (by PID), always.
# shellcheck disable=SC2054,SC2317  # QEMU options contain commas; check() calls helpers indirectly
set -euo pipefail
# shellcheck source=../scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
load_config

MODES=()
ISO=""
MEDIA=cdrom
TIMEOUT=1800
MEMORY=4096
while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode) MODES+=("${2:?--mode needs a value}"); shift 2 ;;
        --iso) ISO="${2:?--iso needs a value}"; shift 2 ;;
        --media) MEDIA="${2:?--media needs a value}"; shift 2 ;;
        --timeout) TIMEOUT="${2:?--timeout needs a value}"; shift 2 ;;
        --memory) MEMORY="${2:?--memory needs a value}"; shift 2 ;;
        -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done
[[ ${#MODES[@]} -gt 0 ]] || MODES=(bios uefi)
[[ -n "${ISO}" ]] || ISO="${ISO_DIR}/${ZACOS_ISO_NAME}"
[[ -f "${ISO}" ]] || die "ISO not found: ${ISO} (build it with: make iso PROFILE=${PROFILE})"
ISO="$(realpath -- "${ISO}")"
case "${MEDIA}" in cdrom|usb) ;; *) die "--media must be cdrom or usb" ;; esac
[[ "${TIMEOUT}" =~ ^[0-9]+$ ]] || die "--timeout must be a number of seconds"

QEMU=qemu-system-x86_64
command -v "${QEMU}" >/dev/null || die "${QEMU} not found (apt-get install qemu-system-x86)"
command -v python3 >/dev/null || die "python3 not found"
OVMF_DIR=/usr/share/OVMF
QMP_PY="$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/qmp.py"
SYSCTL_SRC=("${ZACOS_REPO}"/packages/zacos-tuning/usr/lib/sysctl.d/90-zacos-*.conf)

QEMU_PID=""
cleanup() {
    local rc=$?
    if [[ -n "${QEMU_PID}" ]] && kill -0 "${QEMU_PID}" 2>/dev/null; then
        kill -TERM "${QEMU_PID}" 2>/dev/null || true
        local i
        for i in $(seq 1 20); do
            kill -0 "${QEMU_PID}" 2>/dev/null || break
            sleep 0.5
        done
        kill -KILL "${QEMU_PID}" 2>/dev/null || true
    fi
    if [[ -n "${QEMU_PID}" ]]; then wait "${QEMU_PID}" 2>/dev/null || true; fi
    QEMU_PID=""
    return "${rc}"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# report_lines SERIAL_LOG — the self-test report as plain lines. The service
# writes to journal+console, so on the console each line carries journald's
# "[  12.345678] zacos-selftest[PID]: " prefix; only lines from that unit
# are kept (kernel or other units' output cannot be mistaken for the report).
# The serial getty shares ttyS0 and may leave escape sequences without a
# newline in front of a report line, hence the unanchored match.
report_lines() {
    tr -d '\r' < "$1" 2>/dev/null \
        | sed -n -E 's/^.*zacos-selftest\[[0-9]+\]: //p'
}

screenshot() {
    # screenshot OUTDIR NAME — best effort; a failed screenshot is reported by the caller.
    timeout 60 python3 "${QMP_PY}" "$1/qmp.sock" screendump "$1/$2.png" 2>>"$1/qmp.log" \
        && [[ -s "$1/$2.png" ]]
}

run_mode() {
    local mode="$1"
    local name="${mode}"; [[ "${MEDIA}" == cdrom ]] || name="${mode}-${MEDIA}"
    local iso_base; iso_base="$(basename -- "${ISO}" .iso)"
    local out="${TEST_DIR}/${iso_base}/${name}"
    safe_rm "${out}"
    mkdir -p -- "${out}"
    log "[${name}] booting $(basename -- "${ISO}") (timeout ${TIMEOUT}s)"

    # Three small blank disks to verify the I/O scheduler udev rules.
    truncate -s 64M "${out}/hdd.img" "${out}/ssd.img" "${out}/nvme.img"

    local machine=q35
    [[ "${mode}" != uefi-sb ]] || machine="q35,smm=on"   # Secure Boot OVMF needs SMM
    local -a args=(
        -name "zacos-test-${name}"
        -machine "${machine}" -accel tcg,thread=multi -cpu max -smp 4 -m "${MEMORY}"
        -smbios type=1,manufacturer=zacOS,product=zacos-selftest
        -nodefaults -display none -vga std
        -serial "file:${out}/serial.log"
        -qmp "unix:${out}/qmp.sock,server=on,wait=off"
        -netdev user,id=net0,restrict=on -device virtio-net-pci,netdev=net0
        -drive "if=none,id=hdd,format=raw,file=${out}/hdd.img"
        -device ide-hd,drive=hdd,bus=ide.0,serial=ZACOS-HDD,rotation_rate=7200
        -drive "if=none,id=ssd,format=raw,file=${out}/ssd.img"
        -device ide-hd,drive=ssd,bus=ide.1,serial=ZACOS-SSD,rotation_rate=1
        -drive "if=none,id=nvm,format=raw,file=${out}/nvme.img"
        -device nvme,drive=nvm,serial=ZACOS-NVME
        -no-reboot
    )
    if [[ "${MEDIA}" == cdrom ]]; then
        args+=(-drive "if=none,id=boot,media=cdrom,readonly=on,file=${ISO}"
               -device ide-cd,drive=boot,bus=ide.2,bootindex=0)
    else
        args+=(-device qemu-xhci,id=xhci
               -drive "if=none,id=boot,format=raw,readonly=on,file=${ISO}"
               -device usb-storage,bus=xhci.0,drive=boot,bootindex=0)
    fi
    case "${mode}" in
        bios) ;;
        uefi)
            cp -- "${OVMF_DIR}/OVMF_VARS_4M.fd" "${out}/OVMF_VARS.fd"
            args+=(-drive "if=pflash,format=raw,unit=0,readonly=on,file=${OVMF_DIR}/OVMF_CODE_4M.fd"
                   -drive "if=pflash,format=raw,unit=1,file=${out}/OVMF_VARS.fd") ;;
        uefi-sb)
            cp -- "${OVMF_DIR}/OVMF_VARS_4M.ms.fd" "${out}/OVMF_VARS.fd"
            args+=(-global driver=cfi.pflash01,property=secure,value=on
                   -drive "if=pflash,format=raw,unit=0,readonly=on,file=${OVMF_DIR}/OVMF_CODE_4M.secboot.fd"
                   -drive "if=pflash,format=raw,unit=1,file=${out}/OVMF_VARS.fd") ;;
        *) die "unknown mode ${mode}" ;;
    esac
    printf '%q ' "${QEMU}" "${args[@]}" > "${out}/qemu-cmdline.txt"

    local t0 now elapsed
    t0=$(date +%s)
    "${QEMU}" "${args[@]}" >"${out}/qemu.log" 2>&1 &
    QEMU_PID=$!
    printf '%s\n' "${QEMU_PID}" > "${out}/qemu.pid"

    local done=0 got_grub=0 next_shot=60 shots_ok=0
    while true; do
        sleep 2
        now=$(date +%s); elapsed=$((now - t0))
        if ! kill -0 "${QEMU_PID}" 2>/dev/null; then
            wait "${QEMU_PID}" 2>/dev/null || true
            QEMU_PID=""
            warn "[${name}] QEMU exited after ${elapsed}s (see ${out}/qemu.log)"
            break
        fi
        if [[ ${got_grub} -eq 0 ]] && grep -aq 'self-test (serial console)' "${out}/serial.log" 2>/dev/null; then
            got_grub=1
            screenshot "${out}" "01-grub" && shots_ok=$((shots_ok + 1))
        fi
        if report_lines "${out}/serial.log" | grep -qx 'ZACOS_SELFTEST_DONE'; then
            done=1
            screenshot "${out}" "99-final" && shots_ok=$((shots_ok + 1))
            log "[${name}] self-test finished after ${elapsed}s"
            break
        fi
        if [[ ${elapsed} -ge ${next_shot} ]]; then
            screenshot "${out}" "$(printf '50-at-%04ds' "${elapsed}")" && shots_ok=$((shots_ok + 1))
            next_shot=$((next_shot + 120))
        fi
        if [[ ${elapsed} -ge ${TIMEOUT} ]]; then
            screenshot "${out}" "98-timeout" && shots_ok=$((shots_ok + 1))
            warn "[${name}] timeout after ${elapsed}s"
            break
        fi
    done
    local boot_secs=$(( $(date +%s) - t0 ))

    # Stop the VM we started.
    if [[ -n "${QEMU_PID}" ]]; then
        timeout 15 python3 "${QMP_PY}" "${out}/qmp.sock" quit 2>>"${out}/qmp.log" || true
        cleanup || true
    fi

    # ---------------------------------------------------------------- verdicts
    tr -d '\r' < "${out}/serial.log" | sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' > "${out}/serial.clean.log" || true
    report_lines "${out}/serial.log" | sed -n '/^ZACOS_SELFTEST_BEGIN$/,/^ZACOS_SELFTEST_DONE$/p' > "${out}/selftest.txt" || true
    local R="${out}/selftest.txt" fails=0
    : > "${out}/checks.txt"
    check() {  # check DESCRIPTION COMMAND...
        local desc="$1"; shift
        if "$@" >/dev/null 2>&1; then
            printf 'PASS  %s\n' "${desc}" >> "${out}/checks.txt"
        else
            printf 'FAIL  %s\n' "${desc}" >> "${out}/checks.txt"
            fails=$((fails + 1))
        fi
    }
    has() { grep -qxF -- "$1" "${R}"; }
    has_re() { grep -qE -- "$1" "${R}"; }

    check "self-test completed (ZACOS_SELFTEST_DONE seen)" test "${done}" -eq 1
    check "report is complete (BEGIN..DONE)" has_re '^ZACOS_SELFTEST_BEGIN$'
    check "os-release NAME=\"zacOS\"" has 'ZACOS_OSREL NAME="zacOS"'
    check "os-release ID=zacos" has 'ZACOS_OSREL ID=zacos'
    check "os-release ID_LIKE=\"ubuntu debian\"" has 'ZACOS_OSREL ID_LIKE="ubuntu debian"'
    check "os-release keeps UBUNTU_CODENAME" has_re '^ZACOS_OSREL UBUNTU_CODENAME=[a-z]+$'
    check "system state is 'running'" has 'ZACOS_STATE running'
    check "no failed units" has 'ZACOS_FAILED_COUNT 0'
    check "self-test entry was used (zacos.selftest on cmdline)" has_re '^ZACOS_CMDLINE .*zacos\.selftest'
    check "kernel cmdline has preempt=full" has_re '^ZACOS_CMDLINE .*preempt=full'
    check "kernel runs full preemption" has_re '^ZACOS_PREEMPT Dynamic Preempt: full'
    check "zram swap active (/dev/zram0 in /proc/swaps)" has_re '^ZACOS_SWAP name=/dev/zram0 type=partition '
    check "zram uses zstd" has_re '^ZACOS_ZRAM dev=zram0 algo=zstd '
    check "snapd absent" has 'ZACOS_SNAPD absent'
    check "NetworkManager-wait-online masked" has_re '^ZACOS_UNIT NetworkManager-wait-online.service enabled=masked '
    check "fstrim.timer enabled" has_re '^ZACOS_UNIT fstrim.timer enabled=enabled '
    check "systemd-oomd active" has_re '^ZACOS_UNIT systemd-oomd.service enabled=enabled active=active$'
    check "I/O scheduler HDD -> bfq" has_re '^ZACOS_DISK name=sd[a-z]+ type=disk rota=1 sched=bfq serial=ZACOS-HDD$'
    check "I/O scheduler SSD -> mq-deadline" has_re '^ZACOS_DISK name=sd[a-z]+ type=disk rota=0 sched=mq-deadline serial=ZACOS-SSD$'
    check "I/O scheduler NVMe -> none" has_re '^ZACOS_DISK name=nvme[0-9]+n[0-9]+ type=disk rota=0 sched=none serial=ZACOS-NVME$'
    # Security baseline.
    check "AppArmor LSM enabled" has_re '^ZACOS_APPARMOR enabled=Y lsm=yes '
    check "apparmor.service enabled" has_re '^ZACOS_UNIT apparmor.service enabled=enabled '
    # Live session: Ubuntu's unit skips loading by design (see zacos-selftest);
    # then the self-test loads the profiles itself and they must all enforce.
    if has_re '^ZACOS_APPARMOR_SERVICE condition=no live=yes$'; then
        check "apparmor.service skipped only by Ubuntu's live-session condition" has_re '^ZACOS_UNIT apparmor.service enabled=enabled active=inactive$'
        check "AppArmor profiles load and enforce (live session: loaded by self-test)" \
            has_re '^ZACOS_APPARMOR_LOADTEST rc=0 profiles=[1-9][0-9]* enforce=[1-9][0-9]*$'
    else
        check "apparmor.service active" has_re '^ZACOS_UNIT apparmor.service enabled=enabled active=active$'
        check "AppArmor profiles loaded at boot, in enforce mode" \
            has_re '^ZACOS_APPARMOR enabled=Y lsm=yes profiles=[1-9][0-9]* enforce=[1-9][0-9]*$'
    fi
    local pk
    for pk in libpam-systemd libnss-systemd polkitd wpasupplicant apparmor unattended-upgrades linux-sysctl-defaults; do
        check "package installed: ${pk}" has "ZACOS_PKGSTATE ${pk} installed"
    done
    check "linux-sysctl-defaults file /usr/lib/sysctl.d/50-default.conf present" \
        has 'ZACOS_FILE /usr/lib/sysctl.d/50-default.conf present'
    check "automatic upgrades on (APT::Periodic::Unattended-Upgrade \"1\")" \
        has 'ZACOS_APTCONF APT::Periodic::Unattended-Upgrade "1";'
    check "unattended-upgrades allows Ubuntu's -security pocket" \
        has_re '^ZACOS_UU Unattended-Upgrade::Allowed-Origins:: "Ubuntu:\$\{distro_codename\}-security";$'
    check "apt-daily-upgrade.timer enabled" has_re '^ZACOS_UNIT apt-daily-upgrade.timer enabled=enabled '
    check "unattended-upgrades.service enabled" has_re '^ZACOS_UNIT unattended-upgrades.service enabled=enabled '
    # Distribution sysctl defaults (linux-sysctl-defaults, procps, systemd):
    # every key we do not set must have its distribution value live, and we
    # may only override the keys listed here (neither is a security setting).
    local allowed_override='^(net\.core\.default_qdisc|vm\.max_map_count)$'
    local nbase bad_base bad_over
    nbase="$(grep -c '^ZACOS_BASESYSCTL ' "${R}" || true)"
    bad_base="$(sed -n 's/^ZACOS_BASESYSCTL //p' "${R}" | awk -F'|' '$4 == "zacos=no" && $2 != $3 {print $1 " expected=" $2 " actual=" $3}')"
    bad_over="$(sed -n 's/^ZACOS_BASESYSCTL //p' "${R}" | awk -F'|' '$4 == "zacos=yes" {print $1}' | grep -Ev "${allowed_override}" || true)"
    check "distribution sysctl defaults reported (${nbase} keys)" test "${nbase}" -ge 10
    check "distribution sysctl defaults intact${bad_base:+ (differ: ${bad_base//$'\n'/; })}" test -z "${bad_base}"
    check "zacOS overrides only ${allowed_override}${bad_over:+ (also: ${bad_over//$'\n'/ })}" test -z "${bad_over}"
    # Every sysctl in the repository's zacos-tuning must be live with the same value.
    local f key value nsys=0
    for f in "${SYSCTL_SRC[@]}"; do
        while IFS='=' read -r key value; do
            key="$(xargs <<<"${key}")"; value="$(xargs <<<"${value}")"
            check "sysctl ${key} = ${value}" has "ZACOS_SYSCTL ${key}|${value}|${value}"
            nsys=$((nsys + 1))
        done < <(grep -Ev '^[[:space:]]*(#|;|$)' "${f}")
    done
    check "sysctl settings found in the repository (${nsys})" test "${nsys}" -gt 0
    check "at least one screenshot saved" test "${shots_ok}" -gt 0

    {
        printf 'mode=%s media=%s iso=%s\n' "${mode}" "${MEDIA}" "${ISO}"
        printf 'wall_seconds_until_report=%s\n' "${boot_secs}"
    } >> "${out}/checks.txt"
    cat "${out}/checks.txt" >&2
    if [[ ${fails} -eq 0 ]]; then
        log "[${name}] PASS (${boot_secs}s) — evidence in ${out}"
        return 0
    fi
    warn "[${name}] FAIL: ${fails} check(s) failed — see ${out}/checks.txt and ${out}/serial.clean.log"
    grep -E '^ZACOS_FAILED' "${R}" >&2 || true
    return 1
}

overall=0
for m in "${MODES[@]}"; do
    run_mode "${m}" || overall=1
done
exit "${overall}"
