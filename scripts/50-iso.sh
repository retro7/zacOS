#!/usr/bin/env bash
# Assemble the hybrid BIOS+UEFI live ISO from the rootfs stage.
#
# Layout (mirrors the official Ubuntu desktop ISO so the signed chain works):
#   /.disk/info                       found by the signed GRUB's built-in config
#   /boot/grub/grub.cfg               menu (iso/grub.cfg.in)
#   /boot/grub/i386-pc/eltorito.img   BIOS El Torito image (+ modules)
#   /EFI/boot/bootx64.efi             shim (Microsoft-signed), grubx64.efi (Canonical-signed GRUB), mmx64.efi
#   /casper/{vmlinuz,initrd,filesystem.squashfs,...}
#   appended GPT partition 2 = FAT ESP image with the same EFI/BOOT files,
#   MBR = GRUB boot_hybrid.img, so the image also boots when dd'ed to USB.
# All boot loader pieces come from the target release via the tools stage.
# Output: $ZACOS_BUILD_DIR/iso/$ZACOS_ISO_NAME (+ .sha256)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

ROOTFS="${STAGES_DIR}/rootfs"
TOOLS="${STAGES_DIR}/tools"
[[ -f "${STAGES_DIR}/rootfs.stamp" ]] || die "rootfs stage missing; run scripts/40-rootfs.sh first"
[[ -f "${STAGES_DIR}/tools.stamp" ]] || die "tools stage missing; run scripts/15-tools.sh first"

ISO_OUT="${ISO_DIR}/${ZACOS_ISO_NAME}"
WORK="${ZACOS_BUILD_DIR}/iso-work"
KEY="$(hash_inputs "v1" "$(cat "${STAGES_DIR}/rootfs.stamp")" "$(cat "${STAGES_DIR}/tools.stamp")" \
    "${COMPRESS}" "${ZACOS_ISO_LABEL}" "${ZACOS_ISO_NAME}" \
    "${ZACOS_REPO}/scripts/50-iso.sh" "${ZACOS_REPO}/scripts/lib.sh" "${ZACOS_REPO}/iso/grub.cfg.in")"
if [[ -f "${ISO_OUT}" && -f "${ISO_OUT}.stamp" && "$(cat "${ISO_OUT}.stamp")" == "${KEY}" ]]; then
    log "ISO up to date: ${ISO_OUT}"
    exit 0
fi

stage_start "ISO ${ZACOS_ISO_NAME} (COMPRESS=${COMPRESS})"
safe_rm "${ISO_ROOT}"
safe_rm "${WORK}"
mkdir -p -- "${ISO_ROOT}"/{.disk,casper,boot/grub/i386-pc,EFI/boot} "${WORK}" "${ISO_DIR}"

# --- kernel, initrd, metadata
kver="$(basename -- "$(readlink -f "${ROOTFS}/boot/vmlinuz")")"; kver="${kver#vmlinuz-}"
[[ -f "${ROOTFS}/boot/vmlinuz-${kver}" && -f "${ROOTFS}/boot/initrd.img-${kver}" ]] \
    || die "kernel ${kver} or its initrd missing in rootfs"
install -m 0644 "${ROOTFS}/boot/vmlinuz-${kver}" "${ISO_ROOT}/casper/vmlinuz"
install -m 0644 "${ROOTFS}/boot/initrd.img-${kver}" "${ISO_ROOT}/casper/initrd"
cp -- "${STAGES_DIR}/rootfs.manifest" "${ISO_ROOT}/casper/filesystem.manifest"
du -sx --block-size=1 "${ROOTFS}" | cut -f1 > "${ISO_ROOT}/casper/filesystem.size"
printf '%s "%s" - %s amd64 (%s)\n' "${ZACOS_NAME}" "${ZACOS_VERSION}" "${PROFILE}" "$(date -u +%Y%m%d)" > "${ISO_ROOT}/.disk/info"
subst_file "${ZACOS_REPO}/iso/grub.cfg.in" "${ISO_ROOT}/boot/grub/grub.cfg"

case "${COMPRESS}" in
    fast) SQUASH_OPTS=(-comp zstd -Xcompression-level 3) ;;
    max)  SQUASH_OPTS=(-comp zstd -Xcompression-level 19) ;;
esac

# --- everything else runs inside the tools chroot
chroot_mount "${TOOLS}"
[[ -z "$(mounts_below "${ROOTFS}")" ]] || die "rootfs has mounts below it; refusing to squash"
chroot_bind "${TOOLS}" "${ROOTFS}" /work/rootfs ro
chroot_bind "${TOOLS}" "${ISO_ROOT}" /work/iso-root
chroot_bind "${TOOLS}" "${WORK}" /work/out

log "squashfs (${SQUASH_OPTS[*]})"
in_chroot "${TOOLS}" mksquashfs /work/rootfs /work/iso-root/casper/filesystem.squashfs \
    -noappend -quiet -b 1M "${SQUASH_OPTS[@]}"

# shellcheck disable=SC2016  # expanded inside the chroot
in_chroot "${TOOLS}" bash --norc --noprofile -euo pipefail -c '
    B=/opt/zacos-boot/root
    # UEFI: shim -> signed GRUB (CD variant; built-in config finds /.disk/info).
    install -m 0644 "$B/usr/lib/shim/shimx64.efi.signed.latest"           /work/iso-root/EFI/boot/bootx64.efi
    install -m 0644 "$B/usr/lib/shim/mmx64.efi"                           /work/iso-root/EFI/boot/mmx64.efi
    install -m 0644 "$B/usr/lib/grub/x86_64-efi-signed/gcdx64.efi.signed" /work/iso-root/EFI/boot/grubx64.efi

    # ESP image for El Torito / the appended GPT partition.
    mkfs.vfat -C -n ESP /work/out/efi.img 8192 >/dev/null
    mmd -i /work/out/efi.img ::/EFI ::/EFI/BOOT
    mcopy -i /work/out/efi.img /work/iso-root/EFI/boot/bootx64.efi ::/EFI/BOOT/BOOTX64.EFI
    mcopy -i /work/out/efi.img /work/iso-root/EFI/boot/grubx64.efi ::/EFI/BOOT/grubx64.efi
    mcopy -i /work/out/efi.img /work/iso-root/EFI/boot/mmx64.efi   ::/EFI/BOOT/mmx64.efi

    # BIOS: El Torito core image; further modules are loaded from /boot/grub/i386-pc.
    cp /usr/lib/grub/i386-pc/*.mod /usr/lib/grub/i386-pc/*.lst /work/iso-root/boot/grub/i386-pc/
    grub-mkimage -O i386-pc-eltorito -d /usr/lib/grub/i386-pc -p /boot/grub \
        -o /work/iso-root/boot/grub/i386-pc/eltorito.img \
        biosdisk iso9660 part_msdos part_gpt
    cp /usr/lib/grub/i386-pc/boot_hybrid.img /work/out/boot_hybrid.img
    grub-script-check /work/iso-root/boot/grub/grub.cfg
'

# --- checksums for casper-md5check (eltorito.img is patched by xorriso, so excluded)
( cd "${ISO_ROOT}" && find . -type f ! -path ./boot/grub/i386-pc/eltorito.img -print0 \
    | LC_ALL=C sort -z | xargs -0 md5sum ) > "${WORK}/md5sum.txt"
mv -- "${WORK}/md5sum.txt" "${ISO_ROOT}/md5sum.txt"

log "xorriso"
in_chroot "${TOOLS}" xorriso -as mkisofs -r \
    -V "${ZACOS_ISO_LABEL}" \
    -o /work/out/image.iso \
    --grub2-mbr /work/out/boot_hybrid.img \
    -partition_offset 16 --mbr-force-bootable \
    -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b /work/out/efi.img \
    -appended_part_as_gpt \
    -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
    -c /boot.catalog \
    -b /boot/grub/i386-pc/eltorito.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
    -eltorito-alt-boot \
    -e '--interval:appended_partition_2:::' -no-emul-boot \
    /work/iso-root

chroot_umount "${TOOLS}"

rm -f -- "${ISO_OUT}" "${ISO_OUT}.stamp" "${ISO_OUT}.sha256"
mv -f -- "${WORK}/image.iso" "${ISO_OUT}"
( cd "${ISO_DIR}" && sha256sum -- "${ZACOS_ISO_NAME}" > "${ZACOS_ISO_NAME}.sha256" )
printf '%s\n' "${KEY}" > "${ISO_OUT}.stamp"
safe_rm "${WORK}"
log "ISO: ${ISO_OUT} ($(du -h "${ISO_OUT}" | cut -f1))"
stage_done "ISO ${ZACOS_ISO_NAME}"
