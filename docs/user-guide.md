# netinstall — User Guide

This guide walks an operator through deploying Linux or Windows with `netinstall`: booting the stage0 installer, filling in the menu, and watching the unattended handoff to the final OS. It also covers proxy configuration and how to recover a failed deployment.

## Overview of the flow

A deployment runs through four stages, end to end:

```
boot (network / ISO / USB)
  -> stage0 (RAM)   : menu, then disk-prep, then stage1-install
  -> reboot
  -> stage1 (disk)  : firstboot runs reinstall.sh automatically
  -> reboot
  -> final OS
```

- **stage0** is a RAM-only Alpine live image. It shows the menu and, only after the full-wipe confirmation, partitions the target disk, installs a bootloader, and installs a minimal stage1 system.
- **stage1** is the minimal Alpine system now on disk. On its first boot it reads the configuration and runs `reinstall` with no further input.
- **`reinstall`** downloads and installs the selected final OS, then reboots into it.

Nothing is written to any disk until the menu's full-wipe confirmation is accepted.

## Booting the installer

All three media boot the same stage0 image (kernel `vmlinuz-lts`, initramfs `initramfs-stage0`, module bundle `modloop-lts`). Secure Boot must be off (see Troubleshooting).

### Network boot (PXE)

Serve the `dist/netboot/` tree from a DHCP + TFTP server (dnsmasq) and an HTTP server that publishes the same tree at the TFTP root.

1. Copy `dist/netboot/` to a directory (e.g. `/srv/netinstall`).
2. Point a dnsmasq instance at it. `boot/dnsmasq.conf` in the tree is a reference config:
   - `tftp-root=/srv/netinstall`
   - a DHCP range for PXE clients,
   - firmware-based chainloader selection (`dhcp-boot` for BIOS `undionly.kpxe` vs UEFI `ipxe.efi`),
   - the iPXE handoff (`dhcp-boot=tag:ipxe,menu.ipxe`).
3. Serve the same root over HTTP so iPXE can fetch `vmlinuz-lts`, `initramfs-stage0`, and `modloop-lts` from `http://<server>/` (see `menu.ipxe`, which derives the URL from the DHCP next-server).
4. Boot the target machine from its network interface (BIOS or UEFI PXE).

### Hybrid ISO

Boot `dist/netinstall.iso` from a CD/DVD drive, virtual media (IPMI), or any hypervisor CD-ROM. It is a hybrid BIOS + UEFI image; the GRUB menu entry `netinstall stage0 installer` boots either firmware.

### USB image

Write the image to a USB drive and boot from it:

```sh
dd if=dist/netinstall.img of=/dev/sdX bs=4M conv=fsync status=progress
```

Replace `/dev/sdX` with the USB device (its whole contents are overwritten). The image is a byte-for-byte copy of the hybrid ISO, so it boots on both BIOS and UEFI.

## Build-time defaults

You can pre-fill several stage0 menu prompts at build time so operators don't have to retype them on every machine. Copy `build.conf.example` to `build.conf` in the repo root (or point `BUILD_CONFIG=/path/to/file` at a file), and set any of:

| Variable | Prompt it pre-fills | Default when empty |
| --- | --- | --- |
| `DEFAULT_SSH_KEY` | SSH public key (final OS) | empty |
| `DEFAULT_USERNAME` | Username (final OS) | empty |
| `DEFAULT_PASSWORD` | Password (final OS) | empty |
| `DEFAULT_SSH_PORT` | SSH port (final OS) | `22` |
| `DEFAULT_NETWORK_MODE` | Network mode | `dhcp` |
| `DEFAULT_NETWORK_IPV4` | IPv4 address (CIDR), when static | empty |
| `DEFAULT_NETWORK_GATEWAY` | Gateway, when static | empty |
| `DEFAULT_NETWORK_DNS` | DNS server, when static | empty |
| `DEFAULT_PROXY_HTTP` | HTTP proxy | empty |
| `DEFAULT_PROXY_HTTPS` | HTTPS proxy | empty |
| `DEFAULT_PROXY_ALL` | All-protocol proxy | empty |
| `DEFAULT_PROXY_NO` | No-proxy hosts (comma-separated) | empty |
| `DEFAULT_PROXY_GITHUB` | GitHub proxy mirror | empty |
| `DEFAULT_MIRROR` | Package mirror host (`reinstall.sh --mirror`) | empty |

`build.sh` bakes these into the stage0 image as `/etc/netinstall/defaults.conf`, and the menu sources that file to pre-fill the prompts. Any field left empty still has to be filled in (or skipped) by the operator. `DEFAULT_PASSWORD` and the proxy values are stored in plaintext inside the image, so treat `build.conf` as a secret.

### Package mirror

`ALPINE_MIRROR` (in `build.conf`, or as an environment variable to `build.sh`) sets the Alpine mirror the image installs packages from, for example `ALPINE_MIRROR=http://mirror.nju.edu.cn/alpine`. It replaces the `https://dl-cdn.alpinelinux.org/alpine` base of the `alpine_repo=` boot argument in both the ISO's `grub.cfg` and the netboot `menu.ipxe`. Stage0 writes its `/etc/apk/repositories` from that argument and `setup-disk` copies it into stage1, so the same mirror serves both stage0's boot-time packages and stage1's install. Empty keeps the default CDN. Use it when the CDN is slow from your network: `setup-disk` downloads the stage1 kernel and packages, and a slow mirror is the most common reason stage0 appears to hang at "Installing system".

`BSD_MIRROR` does the same for the BSD disk images. Give it a mirror base with the standard layout (`<base>/freebsd/`, `<base>/OpenBSD/`, `<base>/opnsense/`), for example `BSD_MIRROR=https://mirror.nju.edu.cn`. The image's `os-catalog.json` then points the FreeBSD, OpenBSD and OPNsense URLs at it; the repo catalog keeps the official URLs. From mainland China the official servers can be 20-80x slower (tens to a few hundred KB/s for a 636 MB FreeBSD image).

The **Package mirror host** field in the menu's proxy form (pre-filled from `DEFAULT_MIRROR`) is the install's package mirror. It takes a bare hostname with the `mirror.nju.edu.cn` path layout, in practice a LAN pull-through cache in front of nju (for example `mirror.shenrs.eu`), and it is the one setting that sends the whole install through that host:

- **stage1's Alpine packages.** After the menu, stage0 rewrites the `.../alpine/` base in its `/etc/apk/repositories` to `http://<host>/alpine/`. `setup-disk` installs stage1 from it and copies the file into stage1, so stage1-install's and reinstall's own `apk` calls use the mirror too. If `apk update` fails against the mirror, the boot repositories are restored and the install goes on from them.
- **reinstall.** It is passed to `reinstall.sh` as `--mirror <host>`: the Alpine install environment (kernel, initramfs, modloop), the distro installers, packages and cloud images all come from that host, and the host is added to `no_proxy`.
- **BSD images.** The FreeBSD, OpenBSD and OPNsense image URLs (and the OPNsense seed's package site) are rewritten to `https://<host>/freebsd/`, `/OpenBSD/`, `/opnsense/`, the layout `BSD_MIRROR` uses. A `BSD_MIRROR` set at build time takes precedence.

The menu fetches `http://<host>/alpine/latest-stable/main/x86_64/APKINDEX.tar.gz` before the wipe confirmation and refuses to go on if it fails, because `reinstall.sh` would otherwise stop in stage1 after the disk is already wiped. The installed OS keeps the mirror in its package sources, so leave the field empty for a machine that will leave the LAN.

Only stage0's own boot packages cannot follow the menu: they are installed before the menu runs, from `alpine_repo=` on the boot command line. `ALPINE_MIRROR` is the setting for those, and since it is baked into the image, an image built with a LAN-only `ALPINE_MIRROR` cannot boot where that host does not resolve.

## The stage0 menu

Once the stage0 image finishes loading, it presents a `dialog` text menu over the console/serial. All choices are collected before anything is written, and nothing is written until the final confirmation.

### 1. Target disk

With several disks, you pick the target from a radio list, each shown as `model | serial | size` (fields a disk lacks, such as a virtio disk's model and serial, are left out). With a single disk it is selected automatically. The menu records the disk's stable `/dev/disk/by-id/...` identifier plus its model, serial, and size. A final confirmation re-displays that identity (ID, model, serial, size) and requires you to accept that **all data on the disk will be erased**. If you decline, nothing is written.

### 2. Operating system

You pick an OS from the catalog (`os-catalog.json`) in up to three steps:

1. **Type**: Linux, Windows, or Disk image (dd). Any new category added to the catalog appears here.
2. **Distribution** (Linux only): one line per distribution with its available versions, for example `debian  versions: 9, 10, 11, 12, 13`.
3. **Version**: the newest one is pre-selected.

A step with a single choice is skipped: Windows and dd go straight to their details prompt, and a distribution with one version (for example NixOS 26.11) skips the version list. Every dialog has **OK**, **Back** and **Cancel** buttons, except the first one shown (the disk list when there are several disks, otherwise the OS type list), which has no Back. This covers the OS levels, the Windows and dd details, credentials, network, proxy and the wipe confirmation (**Yes** / **Back** / **No**). Back returns to the previous dialog with your earlier answers kept. Cancel (or Esc, or No at the wipe confirmation) aborts the menu.

- **Windows**: one form then asks for the image name (default `Windows 11 Pro`) and language (default `en-us`).
- **BSD**: ready-made disk images written with `reinstall`'s `dd` mode, at the most recent releases when this catalog was last updated:
  - **FreeBSD** 15.1 (UFS, pre-selected), 15.1-zfs, 14.5: the official VM images (`*.raw.xz`). They boot on BIOS and UEFI and grow the root filesystem to the whole disk on first boot. Their console is the VGA screen, not the serial port.
  - **OpenBSD** 8.0-installer: `miniroot80.img`. OpenBSD publishes no preinstalled images, so this boots the **interactive OpenBSD installer** on the console; fetch the sets over HTTP and install onto the same disk.
  - **OPNsense** 26.7 (works on BIOS and UEFI): OPNsense publishes no UEFI-bootable preinstalled image, so this writes the FreeBSD 15.1 cloud-init image and a small first-boot seed. On the first boot FreeBSD downloads and runs OPNsense's official `opnsense-bootstrap`, then reboots into OPNsense. Expect about 15-25 minutes of extra work on that first boot, on the VGA console and on the serial port as `netinstall-opnsense:` lines. The seed turns off the FreeBSD image's own first-boot base upgrade (about 600 MiB, fetched without the proxy), because OPNsense replaces the FreeBSD base anyway. Requirements:
    - The first boot must reach **github.com** (the bootstrap downloads the OPNsense core sources from it). Behind a firewall, set an HTTP proxy in the menu's proxy form; it is passed to the first boot. If GitHub cannot be reached after 5 tries, the seed stops and leaves FreeBSD unchanged.
    - At least 2 GB of RAM and 8 GB of disk.
    - With `BSD_MIRROR`, packages come from `<base>/opnsense/`.
    - The installed OPNsense uses its own defaults, not the credentials you entered: log in as `root` with password `opnsense`, and change it at once. The LAN is `vtnet0` at 192.168.1.1/24 when the NIC is virtio.
  - **OPNsense** 26.7-nano: the preinstalled nano image (`*.img.bz2`). It has no EFI boot path, so it is only offered on BIOS machines (hidden from the menu on UEFI).
- **dd**: a raw disk image; you are prompted for the image URL.

BSD images come from the projects' own servers unless the image is built with `BSD_MIRROR` (see [Package mirror](#package-mirror)). The credentials you enter only apply to `reinstall`'s temporary installer, not to the BSD system, which keeps its own defaults (for example, FreeBSD's VM images let `root` log in on the console with no password; set one right away).

Selecting something `reinstall` cannot install is rejected at the menu, before any write.

### 3. Credentials

Login credentials for the **final installed OS** (they map to `reinstall` flags `--username`, `--password`, `--ssh-key`, `--ssh-port`).

`reinstall` accepts a password **or** an SSH key, never both, so you first choose the **login method** in a radio list (SSH key is pre-selected when the build has a default key, otherwise password). A single form then asks for the **username**, the **SSH public key** or the **password** (only the one you chose), and the **SSH port** (default `22`), pre-filled from the build defaults.

For **Windows**, there is no method choice: the form asks for username, password and SSH port, and the password is required, because `reinstall` sets the Windows account password and does not support SSH keys. The form is shown again until a password is entered.

For **dd** and **BSD** images, the credentials only give access to `reinstall`'s temporary installer (for example over SSH while the image is written).

The SSH key here is for the final OS. The stage0 **rescue** SSH shell uses a separate key (see Rescue and observability).

### 4. Network

- **DHCP** (default), or
- **Static** — one form asks for the IPv4 address (CIDR), gateway, and an optional DNS server.

This choice is recorded in the deployment configuration. Note: stage1 and `reinstall` do not currently re-apply the operator-configured static IP (DHCP is the effective path during the install) — this is a known implementation gap. Stage0 itself brings up its boot interface before the menu appears (DHCP on `eth0` by default).

### 5. Proxy

Optional egress proxy for restricted networks. One form holds all five settings, pre-filled from the build defaults; leave a field empty to skip it:

- **HTTP proxy**
- **HTTPS proxy**
- **All-protocol proxy** (e.g. `socks5://host:1080`)
- **No-proxy hosts** (comma-separated hosts that bypass the proxy)
- **GitHub proxy mirror** (prefix used to rewrite `raw.githubusercontent.com` fetches)

See Proxy support below for how these propagate.

### 6. Full-wipe confirmation

A yes/no dialog re-displays the disk identity and warns that the operation is irreversible. Confirming is the only path to disk writes.

## What you see during the deployment

1. **Boot / menu** — the stage0 menu; no disk activity.
2. **Disk prep** — on confirmation, stage0 runs the Alpine `setup-disk -m sys` (with `BOOTLOADER=grub` and `BOOT_TIMEOUT=0`, plus a firmware-pinned `grub-install` target: `i386-pc` for BIOS, `x86_64-efi` for UEFI) to partition the disk and install a bootloader, then installs the minimal base system. `BOOT_TIMEOUT=0` makes stage1's grub boot immediately (no "Alpine Linux" menu stall), and `KERNELOPTS` pins stage1's console to the same VGA text + 115200n8 serial console as stage0 (`console=...` + `nomodeset`), so stage1/reinstall output stays readable.
3. **Stage1 install** — stage0 chroot-injects the `reinstall` bundle, the configuration (`/etc/netinstall/config.json`), the proxy profile, and the firstboot hook into the disk-installed system, and enables the OpenRC `local` service.
4. **Reboot** — stage0 reboots into the disk.
5. **Stage1 firstboot** — the `local.d` firstboot script reads `config.json`, maps it to a `reinstall.sh` command line, applies the proxy environment, and launches `reinstall` unattended.
6. **Final OS** — `reinstall` downloads and installs the selected OS, then reboots into it.

Progress is written to the serial console. An HTTP progress log and a dropbear SSH rescue are baked into the stage0 image as capabilities (see below) but are not automatically started.

## Proxy support and propagation

A configured proxy is applied to every download stage:

- The menu writes the proxy into `/etc/netinstall/config.json`.
- The stage1 proxy profile (`/etc/profile.d/99-proxy.sh`) exports `http_proxy`, `https_proxy`, `all_proxy`, `no_proxy`, and `github_proxy` into stage1 shells.
- The firstboot script also evaluates the same proxy environment before launching `reinstall`.
- The pinned `reinstall.sh` is patched (see `reinstall/patches/proxy-env.patch`) so those same five variables are forwarded into `reinstall`'s internal install environment, where the actual OS download runs:
  - exported in its installer initramfs (for the boot-time package fetch);
  - saved to `/etc/profile.d/netinstall-proxy.sh` in the installer system and sourced first by `trans.sh`. OpenRC starts `trans.sh` as a `local.d` script with a clean environment, so without this step `apk`, `curl` and `nix` ran without the proxy. Login shells there (for example a manual `/trans.sh` retry) get it too;
  - when a proxy is set, GNU `wget` is installed before `trans.sh` runs, and the profile puts `/usr/bin` ahead of busybox's `/bin`. Busybox `wget` sends a plain `GET https://…` to an HTTP proxy instead of opening a `CONNECT` tunnel, and proxies such as Privoxy reject that with `400 Bad Request`;
  - appended to `/etc/conf.d/nix-daemon` when nix runs as a daemon.

When the machine is detected as being in China, `trans.sh` points nix at the `mirror.nju.edu.cn` binary cache. The mirror can lag behind a new NixOS release; nix then rebuilds missing packages from source, which fails behind a firewall. The patch keeps `https://cache.nixos.org` as a second substituter, both while installing and in the installed system's `nix.settings.substituters`.

The five variables are:

- `http_proxy`, `https_proxy` — HTTP(S) egress.
- `all_proxy` — used by tools that speak a generic proxy (use `socks5://` or `socks5h://` for SOCKS).
- `no_proxy` — comma-separated hosts that bypass the proxy.
- `github_proxy` — a mirror prefix that `reinstall` uses to rewrite GitHub raw URLs.

## Rescue and observability

- **Serial console** — stage0 writes `stage0:`-prefixed progress lines and stage1 writes `[stage1] ...` lines to the serial console. The serial console runs at **115200 8N1** (`console=ttyS0,115200n8`), and the interactive menu is presented there too (via a getty autologin), so set your IPMI/virtual serial terminal to 115200.
- **HTTP progress log** — a `busybox httpd` server can serve the log directory (`/var/log/netinstall`) on port 8080. The binary and generator helpers are baked into the image but not started automatically; start it from the rescue shell if needed.
- **Dropbear SSH rescue** — a key-based (no password) dropbear SSH server, plus host-key and `authorized_keys` generators, is baked into the image but not started automatically; start it from the rescue shell if needed.

If a step fails, the orchestrator drops to an interactive rescue shell (`exec sh`) and never proceeds to a later destructive step, leaving the machine bootable/reachable so you can diagnose and retry.

## Troubleshooting

- **Secure Boot must be off.** The Alpine kernel and the GRUB/iPXE boot chain are unsigned. Disable Secure Boot (or provide a signed boot path) or the machine will refuse to boot stage0/stage1. With Secure Boot on, UEFI firmware rejects GRUB before it prints anything, so the boot fails silently while the same image boots fine under BIOS.
  - **Proxmox VE:** a VM with OVMF (UEFI) gets an EFI disk with "Pre-Enroll keys" ticked by default, which enrolls the Microsoft keys and turns Secure Boot on. Either recreate the EFI disk with "Pre-Enroll keys" unticked, or press Esc at the VM's boot splash and set Device Manager → Secure Boot Configuration → Attempt Secure Boot to off, then save and reset. SeaBIOS VMs are not affected.
- **Network reachability for downloads.** A full boot to the interactive menu requires a reachable Alpine apk repository at boot (so `initramfs-init` can install `alpine-base` before `switch_root`). Stage1's `reinstall` also needs to reach the Alpine repositories / distro mirrors / GitHub to download the final OS. Confirm the machine has working DNS and egress, or a correctly configured proxy.
- **Confirm the disk identity.** Always double-check the model/serial/size shown in the confirmation dialog — the wipe is irreversible and targets the disk pinned by `/dev/disk/by-id`.
- **Static IP must include CIDR and gateway.** If you choose Static, provide the IPv4 address in CIDR form (e.g. `192.168.1.10/24`) and a gateway, or stage0 network bring-up fails and drops to rescue.
- **Proxy unreachable.** A configured but unreachable proxy is reported with a clear error; fix the proxy address/port (or the `no_proxy` list) and retry.
- **Unsupported OS.** A selection not in `os-catalog.json` is rejected before any write; choose a supported OS/version.
