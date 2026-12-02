#!/bin/sh
# Integration: the built hybrid ISO carries exactly the current repo sources.
#
# Unpacks <ISO> (default dist/netinstall.iso) -> initramfs-stage0 ->
# stage0.apkovl.tar.gz and asserts:
#   1. the USB image (when present) is a byte copy of the ISO;
#   2. the ISO grub.cfg is boot/grub.cfg (modulo the alpine_repo= mirror base,
#      which ALPINE_MIRROR may rewrite), and loads the FAT codepage modules;
#      the netboot menu.ipxe and initramfs match too (when present);
#   3. the initramfs carries the vfat + NLS kernel modules;
#   4. every payload file in build-initramfs.sh's install map is byte-identical
#      to its repo source, and every command-invoked script is executable;
#   5. defaults.conf is either the repo default or the build-generated one;
#   6. no TEST-ONLY seed.json is baked in (unless ALLOW_SEED=1), and no stale
#      stage0 local.d hook is present.
#
# Catches a stale or partial dist/ (an image built before the last source edit).
# Needs xorriso + cpio + gzip + tar (the build container). Exits 3 (SKIP) when
# the ISO or a tool is missing.
#
#   ISO=path/to/netinstall.iso sh tests/integration/test-isocontents.sh

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)
ISO=${ISO:-"$REPO_ROOT/dist/netinstall.iso"}
DIST=$(dirname "$ISO")

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n       %s\n' "$1" "$2"; }
skip() { printf 'SKIP: %s\n' "$1"; exit 3; }

[ -r "$ISO" ] || skip "no ISO at $ISO (build it first: sh build/build.sh)"
for t in xorriso cpio gzip tar cmp; do
    command -v "$t" >/dev/null 2>&1 || skip "missing tool [$t] (run inside the build container)"
done

W=$(mktemp -d) || exit 1
trap 'rm -rf "$W"' EXIT HUP INT TERM
mkdir -p "$W/iso" "$W/rd" "$W/ovl"

# --- 1. USB image -----------------------------------------------------------
if [ -e "$DIST/netinstall.img" ]; then
    cmp -s "$ISO" "$DIST/netinstall.img" && pass "netinstall.img is a byte copy of the ISO" \
        || fail "netinstall.img is a byte copy of the ISO" "differs from $ISO"
fi

# --- 2. boot configs ----------------------------------------------------------
xorriso -osirrox on -indev "$ISO" -extract / "$W/iso" >/dev/null 2>&1 \
    || { fail "extract ISO" "xorriso could not read $ISO"; printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"; exit 1; }

# Normalize the mirror base so an ALPINE_MIRROR build compares equal.
norm() { sed 's#alpine_repo=[^ ]*/v\([0-9.]*\)/main#alpine_repo=MIRROR/v\1/main#' "$1"; }
iso_grub="$W/iso/boot/grub/grub.cfg"
if [ -r "$iso_grub" ]; then
    [ "$(norm "$iso_grub")" = "$(norm "$REPO_ROOT/boot/grub.cfg")" ] \
        && pass "ISO grub.cfg == boot/grub.cfg (mirror-normalized)" \
        || fail "ISO grub.cfg == boot/grub.cfg (mirror-normalized)" "stale or edited grub.cfg in the ISO"
    printf 'INFO: image mirror: %s\n' "$(grep -o 'alpine_repo=[^ ]*/main' "$iso_grub" | head -n 1)"
    grep -q 'nls_cp437,nls_iso8859_1,nls_utf8' "$iso_grub" && pass "grub.cfg loads the FAT codepage modules" \
        || fail "grub.cfg loads the FAT codepage modules" "modules= lacks nls_cp437,nls_iso8859_1,nls_utf8"
else
    fail "ISO has boot/grub/grub.cfg" "missing"
fi
[ -f "$W/iso/efi.img" ] || [ -d "$W/iso/efi" ] && pass "ISO has a UEFI boot image" \
    || fail "ISO has a UEFI boot image" "no efi.img / efi/"
[ -d "$W/iso/boot/grub/i386-pc" ] && pass "ISO has BIOS grub (i386-pc)" \
    || fail "ISO has BIOS grub (i386-pc)" "no boot/grub/i386-pc"

if [ -d "$DIST/netboot" ]; then
    [ "$(norm "$DIST/netboot/menu.ipxe")" = "$(norm "$REPO_ROOT/boot/menu.ipxe")" ] \
        && pass "netboot menu.ipxe == boot/menu.ipxe (mirror-normalized)" \
        || fail "netboot menu.ipxe == boot/menu.ipxe (mirror-normalized)" "stale menu.ipxe"
    cmp -s "$DIST/netboot/initramfs-stage0" "$W/iso/initramfs-stage0" \
        && pass "netboot initramfs == ISO initramfs" \
        || fail "netboot initramfs == ISO initramfs" "netboot tree is from another build"
fi

# --- 3. kernel modules ------------------------------------------------------
( cd "$W/rd" && gzip -dc "$W/iso/initramfs-stage0" | cpio -id 2>/dev/null )
for m in vfat nls_cp437 nls_iso8859-1 nls_utf8; do
    find "$W/rd/lib/modules" -name "$m.ko*" 2>/dev/null | grep -q . \
        && pass "initramfs has module $m" || fail "initramfs has module $m" "missing"
done

# --- 4. payload files -------------------------------------------------------
if [ ! -f "$W/rd/stage0.apkovl.tar.gz" ]; then
    fail "initramfs carries stage0.apkovl.tar.gz" "missing"
    printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
    exit 1
fi
tar -xzf "$W/rd/stage0.apkovl.tar.gz" -C "$W/ovl"

# The install map is the authoritative payload list.
. "$REPO_ROOT/stage0/build-initramfs.sh"
map=$(build_initramfs_install_map)
while read -r src dst; do
    [ -n "$src" ] || continue
    case "$dst" in /etc/netinstall/defaults.conf|/etc/netinstall/os-catalog.json) continue ;; esac
    rel=${src#"$REPO_ROOT"/}
    if [ ! -f "$W/ovl$dst" ]; then
        fail "image has $dst" "missing"
    elif cmp -s "$W/ovl$dst" "$src"; then
        pass "$dst == $rel"
    else
        fail "$dst == $rel" "differs (stale image?)"
    fi
done <<EOF
$map
EOF

for exe in usr/local/sbin/stage0-main usr/local/sbin/stage0-login usr/local/sbin/menu \
           usr/local/sbin/disk-prep usr/local/sbin/stage1-install usr/local/sbin/reinstall-adapter \
           usr/local/sbin/rescue stage1/etc/local.d/stage1.start; do
    [ -x "$W/ovl/$exe" ] && pass "+x /$exe" || fail "+x /$exe" "not executable"
done

# --- 5. defaults.conf -------------------------------------------------------
img_def="$W/ovl/etc/netinstall/defaults.conf"
if [ ! -f "$img_def" ]; then
    fail "image has defaults.conf" "missing"
elif cmp -s "$img_def" "$REPO_ROOT/stage0/payload/etc/netinstall/defaults.conf"; then
    pass "defaults.conf is the repo default (no build.conf defaults)"
elif [ -f "$DIST/defaults.conf" ] && cmp -s "$img_def" "$DIST/defaults.conf"; then
    pass "defaults.conf is the build-generated one ($DIST/defaults.conf)"
else
    fail "defaults.conf matches the repo or the build output" "neither stage0 payload nor $DIST/defaults.conf"
fi

# os-catalog.json: the repo catalog, or the BSD_MIRROR-rewritten build copy.
img_cat="$W/ovl/etc/netinstall/os-catalog.json"
if [ ! -f "$img_cat" ]; then
    fail "image has os-catalog.json" "missing"
elif cmp -s "$img_cat" "$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json"; then
    pass "os-catalog.json is the repo catalog"
elif [ -f "$DIST/os-catalog.json" ] && cmp -s "$img_cat" "$DIST/os-catalog.json"; then
    pass "os-catalog.json is the build-generated one (BSD_MIRROR: $(grep -o 'https\?://[^"]*/freebsd/' "$img_cat" | head -n 1))"
else
    fail "os-catalog.json matches the repo or the build output" "neither stage0 payload nor $DIST/os-catalog.json"
fi

# --- 6. safety: no test seed, no stale hook ---------------------------------
if [ -e "$W/ovl/etc/netinstall/seed.json" ]; then
    if [ "${ALLOW_SEED:-0}" = 1 ]; then
        pass "seed.json present (ALLOW_SEED=1: test image)"
    else
        fail "no TEST-ONLY seed.json in the image" "this image wipes its seed disk unattended; rebuild without SEED_CONFIG"
    fi
else
    pass "no TEST-ONLY seed.json in the image"
fi
[ -e "$W/ovl/etc/local.d/stage0.start" ] && fail "no stale stage0.start" "present" \
    || pass "no stale stage0.start"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
