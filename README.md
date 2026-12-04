# netinstall

`netinstall` is a network-boot OS deployment tool. It builds a menu-driven **stage0** mini-Linux image that boots a machine from the network, a USB drive, or an ISO, prepares a target disk, and hands off to [bin456789/reinstall](https://github.com/bin456789/reinstall) to install the final Linux or Windows OS.

The image does not perform the OS install itself. Instead it:

1. boots into a RAM-only stage0 live system,
2. shows a text menu to select the target disk, OS, credentials, and network/proxy settings,
3. partitions the confirmed disk and installs a bootloader,
4. installs a minimal stage1 system on the disk with `reinstall` and the chosen configuration baked in,
5. reboots into stage1, which runs `reinstall` unattended to install the final OS.

## Boot media

One stage0 kernel + initramfs + modloop is packaged three ways:

- **Network boot** (PXE BIOS and UEFI) — an iPXE + dnsmasq tree.
- **Hybrid ISO** — a BIOS + UEFI bootable `.iso` (`grub-mkrescue`).
- **USB image** — a `dd`-able raw copy of the hybrid ISO.

Target machines need Secure Boot disabled (or a signed boot path); see `docs/user-guide.md`.

## Prerequisites

Everything is built inside the container defined by `build/Dockerfile`: an Alpine 3.21 image carrying the full toolchain (mkinitfs, grub + grub-bios + grub-efi, xorriso, mtools, dialog, parted, sfdisk, dropbear, alpine-conf `setup-disk`, busybox + busybox-extras), QEMU for tests, the pinned Linux kernel/modules, and the iPXE chainloaders (`undionly.kpxe`, `ipxe.efi`). You need Docker to build and run it.

## Build

```sh
# 1. Build the build/test container (context is build/, which holds the Dockerfile).
docker build -t netinstall-stage0 build/

# 2. Assemble the three artifacts inside the container.
docker run --rm -v "$PWD":/repo --entrypoint sh netinstall-stage0 \
    -c 'cd /repo && sh build/build.sh'
```

`build/build.sh` builds the stage0 initramfs, then assembles the outputs under `dist/`:

- `dist/netboot/` — netboot tree (`undionly.kpxe`, `ipxe.efi`, `menu.ipxe`, `vmlinuz-lts`, `initramfs-stage0`, `modloop-lts`, and a reference `boot/dnsmasq.conf`).
- `dist/netinstall.iso` — hybrid BIOS + UEFI ISO.
- `dist/netinstall.img` — `dd`-able USB image.

The build is self-contained (no network needed at build time beyond what the Docker image already baked in).

## Test

```sh
# Unit tests (no container needed; POSIX sh + python3).
sh tests/run-unit.sh

# Integration tests (need root + loop devices/mounts; run in the privileged container).
sh tests/integration/run-in-container.sh

# End-to-end tests (QEMU; run in the privileged container).
sh tests/e2e/run-in-container.sh

# Check that dist/netinstall.iso carries the current sources (after a build).
docker run --rm -v "$PWD":/repo:ro --entrypoint sh netinstall-stage0 \
    -c 'cd /repo && sh tests/integration/test-isocontents.sh'

# Full deployment chain on BIOS and UEFI, through to the final OS (opt-in, slow:
# needs KVM and network; builds its own seeded test image).
docker run --rm --privileged -v "$PWD":/repo -e E2E_FULL_CHAIN=1 \
    -e E2E_ALPINE_MIRROR=http://mirror.nju.edu.cn/alpine \
    --entrypoint sh netinstall-stage0 -c 'cd /repo && sh tests/e2e/test-fullchain.sh'
```

`test-fullchain.sh` boots a test image built with `SEED_CONFIG`, which skips the menu and wipes the VM's disk unattended. Never use `SEED_CONFIG` for an image meant for real machines; `test-isocontents.sh` fails on any image that carries a seed.

The two `run-in-container.sh` wrappers mount the repo at `/repo` and run the real suite inside `netinstall-stage0:latest` under `docker run --privileged`.

## Documentation

- **Operator walkthrough** (booting, the menu, the stage sequence, proxy, rescue, troubleshooting): `docs/user-guide.md`
- **Feature specification** (requirements, design, tasks): `.kiro/specs/stage0-netboot-image/`

## Known status

The deployment chain `disk-prep -> stage1 -> reinstall -> final OS` is exercised end to end by `tests/e2e/test-fullchain.sh` on BIOS and UEFI. It boots a seeded stage0 image, wipes a dirty-GPT disk, installs stage1, runs `reinstall.sh` and waits for the final OS on the serial console. Final OSes installed and booted with it so far:

- Linux: Alpine (the default), Rocky Linux, NixOS 26.05
- BSD: FreeBSD 15.1, OPNsense 26.7-nano (BIOS only), and OPNsense 26.7 built from FreeBSD 15.1 (BIOS and UEFI). For OPNsense 26.7 the test stops at the seed's "OPNsense installed; rebooting into it" line. The boot into OPNsense itself was checked by hand in QEMU on UEFI.
- Reinstalling over a disk that already holds an OS (`E2E_DISK_IMAGE`, for example an installed FreeBSD)

What the full-chain test does not cover:

- **The interactive menu.** The seeded image skips it (`SEED_CONFIG`). The menu is covered by unit tests that walk every dialog with a scripted `dialog`, and by manual checks on the console.
- **CI.** The test is opt-in (`E2E_FULL_CHAIN=1`). It needs KVM and network access and takes 10-60 minutes per firmware, so CI runs only the unit suite, the config/catalog check, the image build and the ISO contents check.
- **Static network settings.** The menu records them, but stage1 and `reinstall` do not re-apply them yet; installs use DHCP.

See `docs/user-guide.md` for operator-facing details.
