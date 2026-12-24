#!/bin/bash
# Fill /live with the packages of the installation medium. Runs in a Fedora system with dnf5.
set -euo pipefail

ctx=$(dirname "$(dirname "$(realpath "$0")")")
live=${1:?usage: 10-packages.sh TARGET}
list() { grep -vE '^[[:space:]]*(#|$)' "$1"; }

add() { # FLAGS PACKAGE...
    dnf5 -y --installroot="$live" --use-host-config --releasever=45 --setopt=install_weak_deps=False \
        --setopt=keepcache=True --setopt=tsflags="$1" install "${@:2}"
}

mapfile -t packages <<< "$(list "$ctx/packages.txt")"
add nodocs "${packages[@]}"

# Wanted by a dependency but never used here.
mapfile -t prune <<< "$(list "$ctx/prune.txt")"
present=()
for name in "${prune[@]}"; do if rpm --root "$live" -q "$name" >/dev/null 2>&1; then present+=("$name"); fi; done
if ((${#present[@]})); then rpm --root "$live" -e --nodeps --noscripts "${present[@]}"; fi

# The rules for the labels that bootc and the installer write; the live system itself runs without SELinux.
# They come last and without scripts: with them in place systemd's tools fail on a kernel without SELinux.
# Of the packages that come along, tools for changing rules and the Python they need, nothing is used.
names() { rpm --root "$live" -qa --qf '%{NAME}\n' | sort; }
before=$(names)
add nodocs,noscripts,notriggers selinux-policy-targeted
mapfile -t extra <<< "$(names | grep -vxF "$before" | grep -vx selinux-policy-targeted)"
rpm --root "$live" -e --nodeps --noscripts "${extra[@]}"

rpm --root "$live" -qa --qf '%{NAME} %{VERSION}-%{RELEASE}\n' | sort > "$live/usr/share/hale-packages.txt"
