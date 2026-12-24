#!/bin/bash
# Make the bootable ISO out of the live system. Starts from CD and USB, with UEFI (also with
# Secure Boot, through Fedora's signed shim) and with an old BIOS.
#
# usage: 30-medium.sh LIVE_ROOT OUT.iso [IMAGE_LAYOUT FULL.iso]
#   With the folder of a finished system image it also makes a second, large medium that carries the image
#   and so installs without an internet connection.
set -euo pipefail

ctx=$(dirname "$(dirname "$(realpath "$0")")")
live=$(realpath "${1:?usage: 30-medium.sh LIVE_ROOT OUT.iso [IMAGE_LAYOUT FULL.iso]}") out=${2:?}
image=${3:-} full=${4:-}
[[ -z $image || ( -s $image/index.json && -n $full ) ]] || { echo "no image in $image, or no name for the large medium" >&2; exit 1; }
label=HALE
work=$(mktemp -d "$(dirname "$out")/medium.XXXXXX")
trap 'rm -rf "$work"' EXIT
tree=$work/tree
mkdir -p "$tree"/{images,LiveOS,EFI/BOOT,boot/grub2}
kver=$(ls "$live/usr/lib/modules")

cp "$live/usr/lib/modules/$kver/vmlinuz" "$tree/images/vmlinuz"
cp "$live/usr/lib/modules/$kver/initramfs.img" "$tree/images/initrd.img"
chmod 0644 "$tree"/images/*

mksquashfs "$live" "$tree/LiveOS/squashfs.img" -noappend -no-progress -quiet -comp zstd -Xcompression-level 19 -b 1M -wildcards \
    -e 'boot/*' 'dev/*' 'proc/*' 'sys/*' 'run/*' 'tmp/*' 'var/tmp/*' 'usr/lib/modules/*/initramfs.img' 'usr/lib/modules/*/vmlinuz' \
       'usr/lib/modules/*/System.map' 'usr/lib/modules/*/symvers*'

sed "s/@LABEL@/$label/g" "$ctx/grub/grub.cfg" > "$tree/boot/grub2/grub.cfg"
if [[ -d $live/usr/share/grub/themes/hale ]]; then
    mkdir -p "$tree/boot/grub2/themes"; cp -r "$live/usr/share/grub/themes/hale" "$tree/boot/grub2/themes/"
fi

# UEFI: shim, then Fedora's signed GRUB for CDs, which looks for grub.cfg next to itself.
efi=$live/usr/lib/efi
shim=$(find "$efi" "$live/boot" -name shimx64.efi | head -1)
grub=$(find "$efi" "$live/boot" -name gcdx64.efi | head -1)
mok=$(find "$efi" "$live/boot" -name mmx64.efi | head -1)
[[ -n $shim && -n $grub ]] || { echo "shim or GRUB for UEFI is missing" >&2; exit 1; }
cp "$shim" "$tree/EFI/BOOT/BOOTX64.EFI"; cp "$grub" "$tree/EFI/BOOT/grubx64.efi"
[[ -z $mok ]] || cp "$mok" "$tree/EFI/BOOT/mmx64.efi"
printf 'search --no-floppy --set=root -l %s\nset prefix=($root)/boot/grub2\nconfigfile $prefix/grub.cfg\n' "'$label'" > "$tree/EFI/BOOT/grub.cfg"
size=$(du -sk "$tree/EFI" | cut -f1)
truncate -s "$((size + 1024))K" "$work/efi.img"
mkfs.vfat -n HALE-EFI "$work/efi.img" >/dev/null
mcopy -s -i "$work/efi.img" "$tree/EFI" ::/

# BIOS: one GRUB image for CD and, through the hybrid boot sector, for USB sticks.
pc=$live/usr/lib/grub/i386-pc
printf 'search --no-floppy --set=root -l %s\nset prefix=($root)/boot/grub2\nconfigfile $prefix/grub.cfg\n' "'$label'" > "$work/embedded.cfg"
cp "$work/embedded.cfg" "$live/tmp/embedded.cfg"
chroot "$live" grub2-mkimage -O i386-pc-eltorito -d /usr/lib/grub/i386-pc -o /tmp/eltorito.img -p /boot/grub2 -c /tmp/embedded.cfg \
    biosdisk iso9660 part_gpt part_msdos fat normal configfile search search_label linux all_video gfxterm gfxmenu png jpeg \
    font test echo sleep reboot halt true minicmd loadenv
mv "$live/tmp/eltorito.img" "$tree/images/eltorito.img"; rm -f "$live/tmp/embedded.cfg"
mkdir -p "$tree/boot/grub2/i386-pc"

# usage: medium OUT [GRAFT=SOURCE...]
medium() {
    local to=$1; shift
    xorriso -as mkisofs -quiet -o "$to" -R -J -joliet-long -V "$label" \
        --grub2-mbr "$pc/boot_hybrid.img" -partition_offset 16 -appended_part_as_gpt \
        -append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B "$work/efi.img" -iso_mbr_part_type EBD0A0A2-B9E5-4433-87C0-68B6B72699C7 \
        -c boot.cat --boot-catalog-hide -b images/eltorito.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
        -eltorito-alt-boot -e '--interval:appended_partition_2:all::' -no-emul-boot -graft-points "/=$tree" "$@"
    sha256sum "$to" | tee "$to.sha256"
}
medium "$out"
[[ -z $image ]] || medium "$full" "/images/hale=$(realpath "$image")"
du -m "$tree"/images/* "$tree"/LiveOS/* "$out" ${full:+"$full"}
