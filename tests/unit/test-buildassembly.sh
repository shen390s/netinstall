#!/bin/sh
# Unit tests for the build assembly (task 3.5 — stage0-netboot-image).
#
# Asserts:
#   1. build_assemble_plan emits the ordered steps — build initramfs ->
#      netboot assembly -> grub-mkrescue hybrid ISO -> raw USB image;
#   2. it references the shared artifact names (vmlinuz-lts,
#      initramfs-stage0, modloop-lts) and the boot configs (menu.ipxe,
#      dnsmasq.conf, grub.cfg), and delegates the initramfs build to
#      stage0/build-initramfs.sh;
#   3. grub-mkrescue is invoked for the hybrid ISO with BIOS (i386-pc) and
#      UEFI (x86_64-efi) loaders;
#   4. build_assemble_plan fails closed (non-zero, no stdout) on a missing
#      input (kernel/modloop/initramfs-builder/boot configs/iPXE chainloaders);
#   5. DRY_RUN=1 emits the plan but performs no build/copy/grub-mkrescue;
#   6. the iPXE chainloaders (undionly.kpxe + ipxe.efi) are copied to the TFTP
#      root, and menu.ipxe lands at the TFTP root (not under boot/).
#
# Runs under any POSIX sh. Invoke with: sh tests/unit/test-buildassembly.sh

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)
BUILD_HELPER="$REPO_ROOT/build/build.sh"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n       %s\n' "$1" "$2"; }

assert_eq() { # name expected actual
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected [$2] got [$3]"; fi
}

assert_return_ok() { # name status
    if [ "$2" -eq 0 ]; then pass "$1"; else fail "$1" "expected status 0 got $2"; fi
}

assert_return_fail() { # name status
    if [ "$2" -ne 0 ]; then pass "$1"; else fail "$1" "expected non-zero status got $2"; fi
}

assert_contains() { # name needle haystack
    case "$3" in
        *"$2"*) pass "$1" ;;
        *) fail "$1" "expected output to contain [$2]" ;;
    esac
}

assert_not_contains() { # name needle haystack
    case "$3" in
        *"$2"*) fail "$1" "expected output NOT to contain [$2]" ;;
        *) pass "$1" ;;
    esac
}

line_of() { # needle haystack -> first 1-based line containing needle (0 if none)
    printf '%s\n' "$2" | awk -v n="$1" 'index($0, n) { print NR; found = 1; exit } END { if (!found) print 0 }'
}

# Source the build helper. (RED phase: when build/build.sh is absent the
# functions stay undefined and the plan tests fail explicitly.)
if [ -r "$BUILD_HELPER" ]; then
    . "$BUILD_HELPER"
fi

type build_assemble_plan >/dev/null 2>&1 \
    && type build_assemble_run >/dev/null 2>&1
assert_return_ok "build defines plan + run helpers" "$?"

# ---------------------------------------------------------------------------
# Fixture: overridable input seams pointed at temp files; outputs under a temp
# OUT_DIR so the plan is testable without a running container.
# ---------------------------------------------------------------------------
tmpdir=$(mktemp -d) || exit 1
export REPO_ROOT
export OUT_DIR="$tmpdir/out"
export KERNEL="$tmpdir/vmlinuz-lts"
export MODLOOP="$tmpdir/modloop-lts"
printf 'kernel-placeholder\n' > "$KERNEL"
printf 'modloop-placeholder\n' > "$MODLOOP"
export IPXE_BIOS="$tmpdir/undionly.kpxe"
export IPXE_EFI="$tmpdir/ipxe.efi"
printf 'ipxe-bios-placeholder\n' > "$IPXE_BIOS"
printf 'ipxe-efi-placeholder\n' > "$IPXE_EFI"
unset DRY_RUN

# ---------------------------------------------------------------------------
# (1) ordered plan + (2) artifact names / boot configs + (3) grub-mkrescue
# ---------------------------------------------------------------------------
plan=$(build_assemble_plan 2>"$tmpdir/plan.err"); st=$?
assert_return_ok "build_assemble_plan returns 0" "$st"

li=$(line_of "build stage0 initramfs" "$plan")
ln=$(line_of "assemble netboot tree" "$plan")
lg=$(line_of "build hybrid ISO" "$plan")
lu=$(line_of "produce raw USB image" "$plan")

[ "$li" -gt 0 ] && pass "plan has a build-initramfs step" || fail "plan has a build-initramfs step" "marker not found"
[ "$ln" -gt 0 ] && pass "plan has a netboot-assembly step" || fail "plan has a netboot-assembly step" "marker not found"
[ "$lg" -gt 0 ] && pass "plan has an ISO step" || fail "plan has an ISO step" "marker not found"
[ "$lu" -gt 0 ] && pass "plan has a USB-image step" || fail "plan has a USB-image step" "marker not found"

if [ "$li" -gt 0 ] && [ "$li" -lt "$ln" ] && [ "$ln" -lt "$lg" ] && [ "$lg" -lt "$lu" ]; then
    pass "plan orders steps: initramfs -> netboot -> ISO -> USB"
else
    fail "plan orders steps: initramfs -> netboot -> ISO -> USB" "initramfs@$li netboot@$ln ISO@$lg USB@$lu"
fi

# (2) artifact names and boot configs
for a in vmlinuz-lts initramfs-stage0 modloop-lts; do
    assert_contains "plan references $a" "$a" "$plan"
done
assert_contains "plan copies undionly.kpxe to the TFTP root" "netboot/undionly.kpxe" "$plan"
assert_contains "plan copies ipxe.efi to the TFTP root" "netboot/ipxe.efi" "$plan"
assert_contains "plan places menu.ipxe at the TFTP root" "netboot/menu.ipxe" "$plan"
assert_not_contains "plan does not place menu.ipxe under boot/" "netboot/boot/menu.ipxe" "$plan"
assert_contains "plan references boot/dnsmasq.conf" "dnsmasq.conf" "$plan"
assert_contains "plan references boot/grub.cfg" "boot/grub.cfg" "$plan"
assert_contains "plan delegates to build-initramfs.sh" "build-initramfs.sh" "$plan"
assert_contains "plan creates the output root" "mkdir -p '$OUT_DIR'" "$plan"

# (3) grub-mkrescue for the hybrid ISO (BIOS + UEFI)
assert_contains "plan invokes grub-mkrescue" "grub-mkrescue" "$plan"
assert_contains "plan targets BIOS i386-pc" "i386-pc" "$plan"
assert_contains "plan targets UEFI x86_64-efi" "x86_64-efi" "$plan"
assert_contains "plan sorts kernel to low LBA" "--sort-weight 100 vmlinuz-lts" "$plan"
assert_contains "plan sorts initramfs to low LBA" "--sort-weight 90 initramfs-stage0" "$plan"

# ---------------------------------------------------------------------------
# ALPINE_MIRROR: boot configs are rewritten (not copied) to the mirror.
# ---------------------------------------------------------------------------
assert_contains "no mirror: grub.cfg copied verbatim" "cp '$REPO_ROOT/boot/grub.cfg' '$OUT_DIR/iso/boot/grub/grub.cfg'" "$plan"
plan_m=$(ALPINE_MIRROR=http://mirror.example.cn/alpine/ build_assemble_plan 2>/dev/null); st=$?
assert_return_ok "mirror plan returns 0" "$st"
assert_not_contains "mirror plan does not copy grub.cfg verbatim" "cp '$REPO_ROOT/boot/grub.cfg'" "$plan_m"
assert_not_contains "mirror plan does not copy menu.ipxe verbatim" "cp '$REPO_ROOT/boot/menu.ipxe'" "$plan_m"
# Run the generated rewrite lines on the real boot configs.
mkdir -p "$OUT_DIR/iso/boot/grub" "$OUT_DIR/netboot"
printf '%s\n' "$plan_m" | grep "^sed 's#alpine_repo=" | sh
for f in "$OUT_DIR/iso/boot/grub/grub.cfg" "$OUT_DIR/netboot/menu.ipxe"; do
    out=$(cat "$f" 2>/dev/null)
    assert_contains "mirror applied in ${f##*/}" "alpine_repo=http://mirror.example.cn/alpine/v3.21/main " "$out"
    assert_not_contains "no dl-cdn alpine_repo left in ${f##*/}" "alpine_repo=https://dl-cdn" "$out"
done
for bad in 'ftp://x/alpine' 'http://x/a b' 'http://x/#y' "http://x/'y"; do
    out=$(ALPINE_MIRROR=$bad build_assemble_plan 2>/dev/null); st=$?
    assert_return_fail "invalid mirror [$bad] rejected" "$st"
    assert_eq "invalid mirror [$bad] emits no plan" "" "$out"
done

# ---------------------------------------------------------------------------
# SEED_CONFIG (test only) is forwarded to the initramfs builder.
# ---------------------------------------------------------------------------
assert_not_contains "no seed by default" "SEED_FILE=" "$plan"
printf '{}\n' > "$tmpdir/seed.json"
plan_s=$(SEED_CONFIG="$tmpdir/seed.json" build_assemble_plan 2>/dev/null)
assert_contains "seed forwarded to the builder" "SEED_FILE='$tmpdir/seed.json'" "$plan_s"
out=$(SEED_CONFIG="$tmpdir/missing.json" build_assemble_plan 2>/dev/null); st=$?
assert_return_fail "unreadable seed rejected" "$st"

# ---------------------------------------------------------------------------
# BSD_MIRROR: catalog copy with bsd image hosts rewritten, passed to the builder.
# ---------------------------------------------------------------------------
assert_not_contains "no catalog override by default" "CATALOG_FILE=" "$plan"
plan_b=$(BSD_MIRROR=https://mirror.example.cn build_assemble_plan 2>/dev/null)
assert_contains "BSD_MIRROR forwards a catalog override" "CATALOG_FILE='$OUT_DIR/os-catalog.json'" "$plan_b"
BSD_MIRROR=https://mirror.example.cn/ build_write_catalog "$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json" "$tmpdir/cat.json"
cat_out=$(cat "$tmpdir/cat.json")
assert_contains "freebsd rewritten" "https://mirror.example.cn/freebsd/releases/VM-IMAGES/15.1-RELEASE/" "$cat_out"
assert_contains "openbsd rewritten" "https://mirror.example.cn/OpenBSD/8.0/amd64/miniroot80.img" "$cat_out"
assert_contains "opnsense rewritten" "https://mirror.example.cn/opnsense/releases/26.7/OPNsense-26.7-nano-amd64.img.bz2" "$cat_out"
assert_not_contains "no official bsd host left" "download.freebsd.org" "$cat_out"
assert_eq "only the bsd URLs change" "$(grep -vc 'freebsd\|openbsd\|opnsense' "$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json")" \
    "$(grep -vc 'freebsd\|openbsd\|opnsense' "$tmpdir/cat.json")"
out=$(BSD_MIRROR='http://x/a b' build_assemble_plan 2>/dev/null); st=$?
assert_return_fail "invalid BSD_MIRROR rejected" "$st"

# ---------------------------------------------------------------------------
# (4) fail closed on a missing input
# ---------------------------------------------------------------------------
saved_modloop=$MODLOOP
export MODLOOP="$tmpdir/does-not-exist-modloop"
missing_plan=$(build_assemble_plan 2>"$tmpdir/missing.err"); missing_st=$?
export MODLOOP=$saved_modloop
assert_return_fail "build_assemble_plan fails closed on missing modloop" "$missing_st"
if [ -z "$missing_plan" ]; then
    pass "no plan on stdout when an input is missing"
else
    fail "no plan on stdout when an input is missing" "got: $missing_plan"
fi

saved_kernel=$KERNEL
export KERNEL="$tmpdir/does-not-exist-kernel"
missing_plan2=$(build_assemble_plan 2>"$tmpdir/missing2.err"); missing_st2=$?
export KERNEL=$saved_kernel
assert_return_fail "build_assemble_plan fails closed on missing kernel" "$missing_st2"

saved_ipxe_bios=$IPXE_BIOS
export IPXE_BIOS="$tmpdir/does-not-exist-undionly.kpxe"
missing_plan3=$(build_assemble_plan 2>"$tmpdir/missing3.err"); missing_st3=$?
export IPXE_BIOS=$saved_ipxe_bios
assert_return_fail "build_assemble_plan fails closed on missing iPXE BIOS chainloader" "$missing_st3"

saved_ipxe_efi=$IPXE_EFI
export IPXE_EFI="$tmpdir/does-not-exist-ipxe.efi"
missing_plan4=$(build_assemble_plan 2>"$tmpdir/missing4.err"); missing_st4=$?
export IPXE_EFI=$saved_ipxe_efi
assert_return_fail "build_assemble_plan fails closed on missing iPXE EFI chainloader" "$missing_st4"

# ---------------------------------------------------------------------------
# (5) DRY_RUN=1 emits but performs no build/copy/grub-mkrescue
# ---------------------------------------------------------------------------
rm -rf "$OUT_DIR"
export DRY_RUN=1
build_assemble_run > "$tmpdir/dry.out" 2> "$tmpdir/dry.err"; dry_st=$?
unset DRY_RUN
assert_return_ok "DRY_RUN=1 build returns 0" "$dry_st"
assert_contains "DRY_RUN=1 still emits the grub-mkrescue step" "grub-mkrescue" "$(cat "$tmpdir/dry.out")"

for missing_out in "$OUT_DIR/netboot" "$OUT_DIR/iso" "$OUT_DIR/initramfs-stage0" "$OUT_DIR/netinstall.iso" "$OUT_DIR/netinstall.img"; do
    if [ -e "$missing_out" ]; then
        fail "DRY_RUN=1 creates nothing" "unexpected path: $missing_out"
    else
        pass "DRY_RUN=1 creates nothing ($missing_out)"
    fi
done

# ---------------------------------------------------------------------------
# (6) build-time defaults (DEFAULT_SSH_KEY / DEFAULT_*_) -> defaults.conf
# ---------------------------------------------------------------------------
export DEFAULT_SSH_KEY="ssh-ed25519 AAAAtest"
export DEFAULT_PROXY_HTTP="http://proxy.example:8080"
export DEFAULT_USERNAME="ops"
export DEFAULT_PASSWORD="changeme"
export DEFAULT_SSH_PORT="2222"
export DEFAULT_NETWORK_MODE="static"
export DEFAULT_NETWORK_IPV4="192.168.1.10/24"
export DEFAULT_NETWORK_GATEWAY="192.168.1.1"
export DEFAULT_NETWORK_DNS="1.1.1.1"

mkdir -p "$OUT_DIR"   # build_assemble_run normally creates this before writing

dfile=$(build_defaults_file "$OUT_DIR")
assert_contains "build_defaults_file returns a path under OUT_DIR" \
    "$OUT_DIR/defaults.conf" "$dfile"

build_write_defaults "$dfile"; wst=$?
assert_return_ok "build_write_defaults returns 0" "$wst"
dconf=$(cat "$dfile")
assert_contains "defaults file carries the SSH key" \
    "DEFAULT_SSH_KEY='ssh-ed25519 AAAAtest'" "$dconf"
assert_contains "defaults file carries the username" \
    "DEFAULT_USERNAME='ops'" "$dconf"
assert_contains "defaults file carries the password" \
    "DEFAULT_PASSWORD='changeme'" "$dconf"
assert_contains "defaults file carries the SSH port" \
    "DEFAULT_SSH_PORT='2222'" "$dconf"
assert_contains "defaults file carries the network mode" \
    "DEFAULT_NETWORK_MODE='static'" "$dconf"
assert_contains "defaults file carries the static ipv4" \
    "DEFAULT_NETWORK_IPV4='192.168.1.10/24'" "$dconf"
assert_contains "defaults file carries the static gateway" \
    "DEFAULT_NETWORK_GATEWAY='192.168.1.1'" "$dconf"
assert_contains "defaults file carries the static dns" \
    "DEFAULT_NETWORK_DNS='1.1.1.1'" "$dconf"
assert_contains "defaults file carries the HTTP proxy" \
    "DEFAULT_PROXY_HTTP='http://proxy.example:8080'" "$dconf"

plan6=$(build_assemble_plan 2>"$tmpdir/plan6.err"); st6=$?
assert_return_ok "build_assemble_plan with defaults returns 0" "$st6"
assert_contains "plan passes DEFAULTS_FILE to build-initramfs" \
    "DEFAULTS_FILE='$OUT_DIR/defaults.conf'" "$plan6"

unset DEFAULT_SSH_KEY DEFAULT_PROXY_HTTP DEFAULT_USERNAME DEFAULT_PASSWORD \
    DEFAULT_SSH_PORT DEFAULT_NETWORK_MODE DEFAULT_NETWORK_IPV4 \
    DEFAULT_NETWORK_GATEWAY DEFAULT_NETWORK_DNS
dfile2=$(build_defaults_file "$OUT_DIR")
if [ -z "$dfile2" ]; then
    pass "build_defaults_file empty when no defaults are set"
else
    fail "build_defaults_file empty when no defaults are set" "got [$dfile2]"
fi

rm -rf "$tmpdir"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
