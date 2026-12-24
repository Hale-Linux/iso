#!/bin/bash
# Turn the unpacked packages into the live system. Runs inside it.
set -euo pipefail

ctx=$(dirname "$(dirname "$(realpath "$0")")")
cp -a --no-preserve=ownership "$ctx/rootfs/." /
kernels=(/usr/lib/modules/*)
[[ ${#kernels[@]} == 1 ]] || { echo "expected exactly one kernel" >&2; exit 1; }
kver=$(basename "${kernels[0]}")
drivers=/usr/lib/modules/$kver/kernel

# Graphics drivers would take the screen away from the firmware picture and then fail without
# their firmware. The other folders are hardware nobody installs an operating system from.
rm -rf "$drivers"/drivers/gpu/drm/{amd,ast,gma500,i915,mgag200,nouveau,radeon,xe,qxl,vmwgfx,virtio,vboxvideo,hyperv,xen} \
    "$drivers"/{sound,drivers/{media,infiniband,isdn,staging,comedi,iio,accel,rapidio,w1,bluetooth}} \
    "$drivers"/drivers/net/ethernet/{mellanox,chelsio,netronome,qlogic,cavium,cisco,emulex,brocade,fungible,pensando,sfc,huawei,microsoft} \
    "$drivers"/net/{sctp,bluetooth,openvswitch,ceph,sunrpc,batman-adv,mac802154,nfc,tipc,vmw_vsock} \
    "$drivers"/fs/{ceph,nfs,nfsd,smb,gfs2,ocfs2,afs,dlm,lockd}
depmod "$kver"

# Wi-Fi cards of routers and phones, and Bluetooth.
firmware=/usr/lib/firmware
rm -rf "$firmware"/mediatek/{mt7986,mt7988,mt7996,mt8*,sof*} "$firmware"/{qca,ath10k/{WCN3990,QCA4019,QCA9888,QCA9984,QCA99X0}} \
    "$firmware"/ath11k/{IPQ*,QCN9074,WCN6750} "$firmware"/ath12k/{QCN9274,IPQ*}
# Intel ships every version it ever released. The driver takes the newest one it knows, so the two
# newest of each card that are not too new for this kernel are enough.
newest=$(modinfo -k "$kver" -F firmware iwlmld iwlmvm iwlwifi 2>/dev/null | sed -nE 's/.*-c([0-9]+)\.ucode$/\1/p' | sort -n | tail -1)
[[ $newest =~ ^[0-9]+$ ]] || { echo "cannot tell which Wi-Fi firmware this kernel takes" >&2; exit 1; }
for card in $(find "$firmware" -name 'iwlwifi-*.ucode.xz' -printf '%f\n' | sed -E 's/-c?[0-9]+\.ucode\.xz$//' | sort -u); do
    kept=0
    for version in $(find "$firmware" -name "$card-*.ucode.xz" -printf '%f\n' | sed -nE "s/^$card-c?([0-9]+)\.ucode\.xz\$/\1/p" | sort -rnu); do
        if ((version <= newest && kept < 2)); then kept=$((kept + 1)); continue; fi
        find "$firmware" \( -name "$card-$version.ucode.xz" -o -name "$card-c$version.ucode.xz" \) -delete
    done
done
find "$firmware" -xtype l -delete

find /usr/share/locale -mindepth 1 -maxdepth 1 ! -name 'tr*' ! -name 'en*' ! -name locale.alias -exec rm -rf {} +
rm -rf /usr/share/{doc,man,info,gtk-doc,licenses/*/COPYING.LESSER} /usr/share/hwdata/{oui.txt,iab.txt} /usr/share/misc/magic \
    /usr/lib64/python3.*/{test,ensurepip,idlelib,turtledemo} /var/cache/* /var/log/* /var/lib/dnf

# Of SELinux only the finished rules are read here, not the parts they were made from.
rm -rf /etc/selinux/targeted/active /var/lib/selinux /usr/share/selinux
printf 'SELINUX=enforcing\nSELINUXTYPE=targeted\n' > /etc/selinux/config
[[ -n $(ls /etc/selinux/targeted/policy) ]]

# The live system starts the same way everywhere and asks nothing.
ln -sfn ../usr/lib/os-release /etc/os-release
ln -sfn ../usr/share/zoneinfo/UTC /etc/localtime
ln -sfn ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
echo hale > /etc/hostname
: > /etc/machine-id
passwd -l root >/dev/null 2>&1 || usermod -L root || true
systemctl preset-all >/dev/null 2>&1 || systemctl preset-all
ln -sfn /usr/lib/systemd/system/multi-user.target /etc/systemd/system/default.target
systemctl mask systemd-firstboot.service getty@tty1.service systemd-update-done.service ldconfig.service >/dev/null 2>&1

# It ignores 1024x768, which is all a BIOS offers, until DeviceTimeout is over: black, also while it asks for a password.
splash=text
if [[ -f /usr/share/plymouth/themes/hale/hale.plymouth ]]; then splash=hale; fi
printf '[Daemon]\nTheme=%s\nShowDelay=0\nDeviceTimeout=1\nDeviceScale=1\nUseSimpledrm=1\n' "$splash" > /usr/share/plymouth/plymouthd.defaults

export DRACUT_NO_XATTR=1
mkdir -p /var/roothome /root
dracut --force --no-hostonly --kver "$kver" --reproducible --zstd "/usr/lib/modules/$kver/initramfs.img" "$kver"

# A program without its library only fails in front of the person, with a black screen.
# (ldd fails for every script it is handed, which says nothing.)
lost=$({ find /usr/bin /usr/libexec /usr/lib/systemd -xdev -type f -perm /111 -exec ldd {} + 2>/dev/null || true; } |
    sed -n '/^\//h; /not found/{G; s/^[[:space:]]*\([^ ]*\).*\n\(.*\):$/\2 \1/p}' | sort -u)
[[ -z $lost ]] || { printf 'programs without their libraries:\n%s\n' "$lost" >&2; exit 1; }
