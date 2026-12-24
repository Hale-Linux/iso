# Hale installation medium

A small live system that starts the Hale installer. The operating system itself is not on it: the
installer downloads the newest image while it installs. A second, large medium can be made that carries
the image and installs without an internet connection; everything else on it is the same.

| path | what it is |
|---|---|
| `packages.txt`, `prune.txt` | what the live system consists of |
| `rootfs/` | its settings |
| `grub/` | the boot menu, for UEFI, Secure Boot and BIOS |
| `build/10-packages.sh` | fills an empty folder with the packages |
| `build/20-system.sh` | turns it into the live system; removes every driver an installer does not need |
| `build/30-medium.sh` | makes the ISO |
| `tests/iso.sh` | checks a finished ISO |

The installer draws on the picture the firmware sets up, so the medium carries no graphics drivers
and works on every graphics card.

`build-iso.sh` in [tooling](https://github.com/Hale-Linux/tooling) runs all steps on a build machine.

## Licence

GPL-3.0-or-later, see `LICENSE`.
