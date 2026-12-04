# stage0-netboot-image build container (task 1.1)
#
# Alpine-based build/test environment carrying the full stage0 image toolchain
# plus a VM runner for end-to-end tests. Tool set per design.md "Technology Stack":
#   mkinitfs            initramfs builder
#   grub + grub-bios + grub-efi   bootloader (i386-pc + x86_64-efi) and ISO/USB
#   xorriso             ISO tooling (used by grub-mkrescue)
#   mtools              grub-mkrescue support (EFI boot image)
#   dialog              TUI toolkit (configuration menu)
#   parted, sfdisk      partition utilities
#   dropbear            SSH server (rescue)
#   qemu-system-x86_64  VM runner (end-to-end tests)
#   linux-lts           bundled kernel (lets mkinitfs build a real initramfs and
#                       gives the VM runner a self-contained boot test image)
#   alpine-conf         setup-disk (disk install for stage1)
#   patch               apply proxy-env.patch to reinstall.sh
#   busybox             POSIX shell / scripting
#   busybox-extras      httpd applet (HTTP progress log)
#
# The base image is pinned to an immutable Alpine release tag. apk packages use
# fuzzy pins (`pkg~X.Y.Z`): the upstream version is fixed, but Alpine's package
# rebuilds (-rN) are accepted. The 3.21 branch repositories keep only the newest
# build of each package, so an exact `=X.Y.Z-rN` pin stops resolving after any
# security rebuild (busybox 1.37.0-r14 -> -r15 broke CI). linux-lts is pinned
# to its 6.12 LTS series (`~6.12`) because Alpine ships kernel patch releases
# in place (6.12.119 -> 6.12.120).

FROM alpine:3.21.10

RUN apk add --no-cache \
    mkinitfs~3.11.1 \
    grub~2.12 \
    grub-bios~2.12 \
    grub-efi~2.12 \
    xorriso~1.5.6 \
    mtools~4.0.46 \
    dialog~1.3.20240619 \
    parted~3.6 \
    sfdisk~2.40.4 \
    dropbear~2024.86 \
    qemu-system-x86_64~9.1.2 \
    linux-lts~6.12 \
    alpine-conf~3.19.2 \
    patch~2.7.6 \
    busybox~1.37.0 \
    busybox-extras~1.37.0 \
    squashfs-tools~4.6.1

# Pre-build a minimal initramfs from the bundled linux-lts kernel so the image
# is self-contained and the VM-runner boot test has a known-good artifact.
# mkinitfs must be pointed at the installed kernel version, NOT `uname -r`
# (containers share the host kernel, which here differs from the Alpine kernel).
# `-F base` keeps it to busybox + init (a few MB) instead of the default feature
# set, whose `kms` feature drags in ~100MB of GPU firmware.
RUN KVER="$(ls /lib/modules | head -n1)" \
    && echo "building initramfs (base) for kernel: $KVER" \
    && mkinitfs -F base -o /boot/initramfs-lts "$KVER" \
    && ls -l /boot/

# Pre-build the modloop (squashfs of the bundled kernel modules) so build.sh has
# a ready /boot/modloop-lts. Structure matches the Alpine modloop service
# (mount at /.modloop, symlink /lib/modules -> /.modloop/modules): squashfs root
# contains modules/<kver>/.
RUN KVER="$(ls /lib/modules | head -n1)" \
    && _stage="$(mktemp -d)" \
    && mkdir -p "$_stage/modules/$KVER" \
    && cp -a "/lib/modules/$KVER/." "$_stage/modules/$KVER/" \
    && mksquashfs "$_stage" /boot/modloop-lts -noappend -comp xz -no-progress \
    && rm -rf "$_stage" \
    && ls -l /boot/modloop-lts

# Self-test scripts: assert the toolchain is present/versioned and that the VM
# runner boots a test image.
COPY test-tools.sh /usr/local/bin/test-tools
COPY test-qemu-boot.sh /usr/local/bin/test-qemu-boot
RUN chmod +x /usr/local/bin/test-tools /usr/local/bin/test-qemu-boot

# iPXE chainloaders for PXE netboot. Alpine has no `ipxe` package, so fetch the
# official prebuilt binaries (BIOS undionly.kpxe + x86-64 UEFI ipxe.efi) and
# place them where build.sh's IPXE_BIOS/IPXE_EFI seams default.
RUN mkdir -p /usr/share/ipxe \
    && wget -O /usr/share/ipxe/undionly.kpxe https://boot.ipxe.org/undionly.kpxe \
    && wget -O /usr/share/ipxe/ipxe.efi https://boot.ipxe.org/x86_64-efi/ipxe.efi \
    && ls -l /usr/share/ipxe/

CMD ["sh"]
