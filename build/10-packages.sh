#!/bin/bash
# Fill /live with the packages of the installation medium. Runs in a Fedora system with dnf5.
set -euo pipefail

ctx=$(dirname "$(dirname "$(realpath "$0")")")
live=${1:?usage: 10-packages.sh TARGET}
list() { grep -vE '^[[:space:]]*(#|$)' "$1"; }

mapfile -t packages <<< "$(list "$ctx/packages.txt")"
dnf5 -y --installroot="$live" --use-host-config --releasever=45 \
    --setopt=install_weak_deps=False --setopt=tsflags=nodocs --setopt=keepcache=True install "${packages[@]}"

# Wanted by a dependency but never used here.
mapfile -t prune <<< "$(list "$ctx/prune.txt")"
present=()
for name in "${prune[@]}"; do if rpm --root "$live" -q "$name" >/dev/null 2>&1; then present+=("$name"); fi; done
if ((${#present[@]})); then rpm --root "$live" -e --nodeps --noscripts "${present[@]}"; fi
rpm --root "$live" -qa --qf '%{NAME} %{VERSION}-%{RELEASE}\n' | sort > "$live/usr/share/hale-packages.txt"
