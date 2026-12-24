#!/bin/bash
# Checks a finished medium without starting it.  usage: tests/iso.sh FILE.iso
set -uo pipefail

iso=$(realpath "${1:?usage: iso.sh FILE.iso}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bad=0
check() { if eval "$2"; then printf '  ok    %s\n' "$1"; else printf '  FAIL  %s\n' "$1"; bad=$((bad + 1)); fi; }
holds() { [[ $(strings -a "$1" | grep -cE "$2") -gt 0 ]]; }

xorriso -indev "$iso" -report_el_torito plain -pvd_info > "$work/boot" 2>/dev/null
xorriso -indev "$iso" -report_system_area plain > "$work/disk" 2>/dev/null
xorriso -indev "$iso" -find / -type f > "$work/files" 2>/dev/null
xorriso -osirrox on -indev "$iso" -extract /EFI/BOOT "$work/efi" -extract /boot/grub2/grub.cfg "$work/grub.cfg" > /dev/null 2>&1

xorriso -osirrox on -indev "$iso" -extract /LiveOS/squashfs.img "$work/live" > /dev/null 2>&1
unsquashfs -l -d "" "$work/live" > "$work/tree" 2>/dev/null

limit=450
if grep -q "/images/hale/index.json" "$work/files"; then  # the large medium carries the image of the system
    limit=2400
    xorriso -osirrox on -indev "$iso" -extract /images/hale/index.json "$work/index.json" > /dev/null 2>&1
    blob() { xorriso -osirrox on -indev "$iso" -extract "/images/hale/blobs/${1/://}" "$work/blob" > /dev/null 2>&1; cat "$work/blob"; rm -f "$work/blob"; }
    check "carries the whole image" 'n=0; for d in $(blob "$(jq -r ".manifests[0].digest" "$work/index.json")" | jq -r ".config.digest, .layers[].digest"); do
        grep -q "/images/hale/blobs/${d/://}" "$work/files" || { echo "missing: $d"; n=1; break; }; done; ((n == 0))'
    check "can hand the image to the installer" 'grep -q "usr/libexec/hale/hale-registry$" "$work/tree" && grep -q "multi-user.target.wants/hale-local-image.service$" "$work/tree"'
fi
check "size is at most $limit MiB" '(( $(stat -c %s "$iso") <= limit * 1048576 ))'
check "is called HALE" 'grep -q "^Volume Id *: HALE$" "$work/boot"'
check "starts with BIOS" 'grep -q "boot img.*BIOS *y" "$work/boot"'
check "starts with UEFI" 'grep -q "boot img.*UEFI *y" "$work/boot"'
# The type of an EFI system partition, as its bytes stand on the disk.
check "starts from a USB stick" 'grep -q "28732ac11ff8d211ba4b00a0c93ec93b" "$work/disk" && grep -q "grub2-mbr" "$work/disk"'
check "holds kernel, initramfs and live system" '[[ $(grep -cE "/images/(vmlinuz|initrd.img)|/LiveOS/squashfs.img" "$work/files") == 3 ]]'
check "shim is signed by Microsoft" 'holds "$work/efi/BOOTX64.EFI" "Microsoft Corporation"'
check "GRUB is signed by Fedora" 'holds "$work/efi/grubx64.efi" "Fedora Secure Boot|Red Hat|fedora"'
check "boot menu has no placeholder left" '[[ -s $work/grub.cfg ]] && ! grep -q "@" "$work/grub.cfg"'
for file in usr/bin/{bootc,skopeo,podman,flatpak,cryptsetup,sfdisk,mkfs.btrfs,mkfs.ext4,mkfs.vfat,efibootmgr,nmcli} \
    usr/lib/ostree/prepare-root.conf usr/libexec/podman/netavark etc/selinux/config etc/selinux/targeted/contexts/files/file_contexts; do
    check "has ${file##*/}" 'grep -qE "^/?(usr/sbin/${file##*/}|$file)$" "$work/tree"'
done
check "knows the key of Hale" 'grep -q "usr/share/pki/containers/hale.pub$" "$work/tree"'
# Signing in to a subscription is a page of the installer. A medium without this part of Memo does all the rest, so
# nobody notices. The program is asked with the libraries that the medium has.
unsquashfs -q -n -d "$work/root" "$work/live" usr/lib/memo usr/lib64 lib64 lib "usr/lib/ld-linux*" > /dev/null 2>&1
chmod -R u+w "$work/root"  # or only root could remove it afterwards
inside() { if ((EUID)); then unshare --map-root-user chroot "$work/root" "$@"; else chroot "$work/root" "$@"; fi; }
check "has the part memo-package-medium" '[[ -s $work/root/usr/lib/memo/setup.json ]] &&
    (cd "$work"/root/usr/lib/memo/binaries/linux/cliproxy* && sha256sum --quiet --check SHA256) 2> /dev/null'
check "can sign in to a subscription" 'said=$(inside /usr/lib/memo/setup 2>&1 < /dev/null); [[ $said == *"setup login --service"* ]] || { echo "it says: ${said:0:200}"; false; }'
check "has no graphics drivers" '! grep -qE "drivers/gpu/drm/(amd|i915|nouveau|xe)/" "$work/tree"'
check "has no package cache" '! grep -q "\.rpm$" "$work/tree"'

echo
if ((bad)); then echo "$bad checks failed"; exit 1; fi
echo "all checks passed"
