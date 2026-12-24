#!/bin/sh
# E2E (opt-in, slow): the whole deployment chain on BIOS and UEFI, unattended.
#
#   stage0 (seeded, no menu) -> disk-prep (wipe + setup-disk) -> stage1-install
#   -> reboot -> stage1 firstboot -> reinstall.sh -> reboot -> final OS
#
# The target is a "dirty" disk: an old GPT layout (ESP/swap/ext4 signatures)
# with only its first 400 KB zeroed, so the backup GPT and filesystem
# signatures survive — the case that used to break stage0.
#
# It downloads and installs a real OS (Alpine 3.25 via reinstall.sh), so it
# takes 10-60 min per firmware and needs network access. It is SKIPPED (exit 3)
# unless E2E_FULL_CHAIN=1. Needs KVM (TCG is far too slow) and root (run in the
# privileged build container):
#
#   docker run --rm --privileged -v "$PWD":/repo -e E2E_FULL_CHAIN=1 \
#       -e E2E_ALPINE_MIRROR=http://mirror.nju.edu.cn/alpine \
#       --entrypoint sh netinstall-stage0 -c 'cd /repo && sh tests/e2e/test-fullchain.sh'
#
# Settings (env):
#   E2E_FULL_CHAIN=1      enable the test
#   E2E_FIRMWARE          firmware types to run (default "bios uefi")
#   E2E_OS                final OS as "[category] distro version" from
#                         os-catalog.json (default "alpine 3.25"; category
#                         defaults to linux; e.g. "nixos 26.11",
#                         "bsd freebsd 15.1")
#   E2E_FINAL_MARKER      serial-console text that proves the final OS booted
#                         (default "Welcome to <Distro>": Alpine, NixOS, ...)
#   E2E_ALPINE_MIRROR     ALPINE_MIRROR for the test image (default: build default)
#   E2E_BSD_MIRROR        BSD_MIRROR for the test image (bsd catalog images)
#   E2E_PROXY_HTTP/HTTPS/ALL/NO/GITHUB  proxy written into the seed config
#   E2E_REINSTALL_MIRROR  package mirror host written into the seed config
#                         (reinstall.sh --mirror; e.g. a boot-cache host)
#   E2E_TIMEOUT           seconds per firmware run (default 3600)
#   E2E_DISK_IMAGE        start from a copy of this disk image (e.g. a disk with
#                         an installed OS) instead of the dirty-GPT fixture
#   E2E_NIC               QEMU NIC model (default virtio-net-pci; e.g. e1000)
#   E2E_OVMF_CODE + E2E_OVMF_VARS, or E2E_OVMF (combined image)  UEFI firmware
#   E2E_KEEP=1            keep the work dir (logs, disk images) for debugging
#
# The image is built with build.sh SEED_CONFIG (TEST ONLY: it wipes /dev/vda
# unattended) and BUILD_CONFIG=/dev/null so a local build.conf cannot leak in.

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)
E2E_DIR="$SCRIPT_DIR"
. "$E2E_DIR/lib.sh"

PASS=0
FAIL=0
QEMU_PID=
[ "${E2E_FULL_CHAIN:-0}" = 1 ] || { e2e_skip "full-chain test is opt-in: set E2E_FULL_CHAIN=1 (slow, downloads an OS)"; exit 3; }
[ "$(id -u)" = 0 ] || { e2e_skip "needs root (run in the privileged build container)"; exit 3; }
[ -c /dev/kvm ] || { e2e_skip "needs /dev/kvm (TCG is too slow for a full OS install)"; exit 3; }
e2e_require qemu-system-x86_64 "VM runner"
e2e_require sfdisk "dirty-disk fixture"
e2e_skip_unless /boot/vmlinuz-lts "stage0 kernel (linux-lts)"

WORK=$(mktemp -d) || exit 1
e2e_cleanup() {
    [ -n "$QEMU_PID" ] && kill "$QEMU_PID" 2>/dev/null
    if [ "${E2E_KEEP:-0}" = 1 ]; then
        e2e_info "kept work dir: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap 'e2e_cleanup' EXIT HUP INT TERM

# mkfs tools for the dirty-disk fixture (not in the base container).
command -v mkfs.vfat >/dev/null 2>&1 && command -v mkfs.ext4 >/dev/null 2>&1 \
    || apk add --quiet dosfstools e2fsprogs >/dev/null 2>&1
for t in mkfs.vfat mkfs.ext4 mkswap; do
    e2e_require "$t" "dirty-disk fixture"
done

# --- UEFI firmware ------------------------------------------------------------
# Needs a WRITABLE variable store: reinstall.sh sets BootNext, and the test
# relies on it surviving the reboot. Prefer an explicit code+vars pair, then a
# combined OVMF.fd (copied, used read-write), installing the ovmf package if
# nothing is found.
ovmf_args() { # <vars copy path>  -> prints qemu args, or fails
    _vars_copy=$1
    _code=${E2E_OVMF_CODE:-}; _vars=${E2E_OVMF_VARS:-}; _comb=${E2E_OVMF:-}
    if [ -z "$_code$_comb" ]; then
        for _p in /usr/share/OVMF/OVMF_CODE.fd:/usr/share/OVMF/OVMF_VARS.fd \
                  /usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd \
                  /usr/share/edk2-ovmf/x64/OVMF_CODE.fd:/usr/share/edk2-ovmf/x64/OVMF_VARS.fd; do
            [ -r "${_p%%:*}" ] && [ -r "${_p#*:}" ] && { _code=${_p%%:*}; _vars=${_p#*:}; break; }
        done
    fi
    if [ -z "$_code$_comb" ]; then
        for _p in /usr/share/OVMF/OVMF.fd /usr/share/ovmf/OVMF.fd /usr/share/qemu/OVMF.fd; do
            [ -r "$_p" ] && { _comb=$_p; break; }
        done
    fi
    if [ -n "$_code" ] && [ -r "$_code" ] && [ -r "$_vars" ]; then
        cp "$_vars" "$_vars_copy" || return 1
        printf -- '-drive if=pflash,format=raw,readonly=on,file=%s -drive if=pflash,format=raw,file=%s' "$_code" "$_vars_copy"
        return 0
    fi
    if [ -n "$_comb" ] && [ -r "$_comb" ]; then
        cp "$_comb" "$_vars_copy" || return 1
        printf -- '-drive if=pflash,format=raw,file=%s' "$_vars_copy"
        return 0
    fi
    return 1
}

# --- seed config (built with the menu's own emitter, so it tracks the schema) --
set -- ${E2E_OS:-alpine 3.25}
# "distro version" (category linux) or "category distro version".
if [ "$#" -ge 3 ]; then OS_CAT=$1; shift; else OS_CAT=linux; fi
OS_DISTRO=$1; OS_VERSION=${2:-}
case "$OS_DISTRO" in
    nixos) _pretty=NixOS ;;
    *) _pretty=$(printf '%s' "$OS_DISTRO" | awk '{print toupper(substr($0,1,1)) substr($0,2)}') ;;
esac
FINAL_MARKER=${E2E_FINAL_MARKER:-"Welcome to $_pretty"}
e2e_info "final OS: $OS_DISTRO $OS_VERSION (success marker: \"$FINAL_MARKER\")"
SEED="$WORK/seed.json"
(
    MENU_TEST_MODE=1
    MENU_OS_CATALOG="$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json"
    MENU_CONFIG_SCHEMA="$REPO_ROOT/stage0/payload/etc/netinstall/config.schema.json"
    . "$REPO_ROOT/stage0/payload/usr/local/sbin/menu"
    menu_config_emit /dev/vda "" "" 16G \
        "$OS_CAT" "$OS_DISTRO" "$OS_VERSION" "" "" "" \
        root e2e-test-pass "" 22 \
        dhcp "" "" "" \
        "${E2E_PROXY_HTTP:-}" "${E2E_PROXY_HTTPS:-}" "${E2E_PROXY_ALL:-}" "${E2E_PROXY_NO:-}" "${E2E_PROXY_GITHUB:-}" \
        yes "${E2E_REINSTALL_MIRROR:-}"
) > "$SEED" 2>"$WORK/seed.err" || { e2e_fail "could not emit the seed config: $(cat "$WORK/seed.err")"; exit 1; }
e2e_info "seed config: $(cat "$SEED")"

# --- build the seeded test image ---------------------------------------------
MODLOOP_IMG="$WORK/modloop-lts"
e2e_ensure_modloop "$MODLOOP_IMG"; rc=$?
[ "$rc" = 0 ] || exit "$rc"
OUT="$WORK/dist"
mkdir -p "$OUT"
e2e_info "building the seeded test image (mirror: ${E2E_ALPINE_MIRROR:-default})"
if ! BUILD_CONFIG=/dev/null OUT_DIR="$OUT" MODLOOP="$MODLOOP_IMG" \
        KERNEL_VERSION="$(e2e_kernel_version)" SEED_CONFIG="$SEED" \
        ALPINE_MIRROR="${E2E_ALPINE_MIRROR:-}" BSD_MIRROR="${E2E_BSD_MIRROR:-}" \
        sh "$REPO_ROOT/build/build.sh" > "$WORK/build.log" 2>&1; then
    e2e_fail "build failed (tail of $WORK/build.log):"
    tail -n 20 "$WORK/build.log"
    E2E_KEEP=1
    exit 1
fi
ISO="$OUT/netinstall.iso"

# --- dirty disk fixture -------------------------------------------------------
# <img>: 16G, old GPT (512M ESP + 4G swap + root) with real vfat/swap/ext4
# signatures, then the operator's `dd if=/dev/zero bs=40960 count=10`.
make_dirty_disk() {
    _img=$1
    rm -f "$_img"
    truncate -s 16G "$_img" || return 1
    printf 'label: gpt\n,512M,U\n,4G,S\n,,L\n' | sfdisk --quiet "$_img" || return 1
    _part=$WORK/part.img
    for _n in 1 2 3; do
        _start=$(sfdisk -d "$_img" | awk -v n="$_n" '$1 ~ ("img" n "$") { gsub(",", "", $4); print $4 }')
        rm -f "$_part"; truncate -s 600M "$_part"
        case $_n in
            1) mkfs.vfat "$_part" >/dev/null 2>&1 ;;
            2) mkswap "$_part" >/dev/null 2>&1 ;;
            3) mkfs.ext4 -q -F "$_part" >/dev/null 2>&1 ;;
        esac
        dd if="$_part" of="$_img" bs=512 seek="$_start" count=2048 conv=notrunc 2>/dev/null || return 1
    done
    rm -f "$_part"
    dd if=/dev/zero of="$_img" bs=40960 count=10 conv=notrunc 2>/dev/null
}

# --- one firmware run ---------------------------------------------------------
run_chain() {
    _fw=$1
    _disk="$WORK/disk-$_fw.img"
    _log="$WORK/serial-$_fw.log"
    if [ -n "${E2E_DISK_IMAGE:-}" ]; then
        # Start from a given disk (e.g. a previously installed OS) instead of
        # the generated dirty-GPT fixture. The image itself is never modified.
        cp --sparse=always "$E2E_DISK_IMAGE" "$_disk" 2>/dev/null || cp "$E2E_DISK_IMAGE" "$_disk" || {
            e2e_fail "[$_fw] could not copy E2E_DISK_IMAGE $E2E_DISK_IMAGE"
            return 1
        }
        e2e_info "[$_fw] starting from disk image $E2E_DISK_IMAGE: $(sfdisk -d "$_disk" 2>/dev/null | grep -c 'start=') partitions"
    else
        if ! make_dirty_disk "$_disk"; then
            e2e_fail "[$_fw] could not build the dirty disk"
            return 1
        fi
        _tail_gpt=$(tail -c 1048576 "$_disk" | grep -ac 'EFI PART')
        e2e_assert_contains "[$_fw] fixture keeps a stale backup GPT" "1" "$_tail_gpt"
    fi

    _fwargs=''
    if [ "$_fw" = uefi ]; then
        _fwargs=$(ovmf_args "$WORK/vars-$_fw.fd") || {
            apk add --quiet ovmf >/dev/null 2>&1
            _fwargs=$(ovmf_args "$WORK/vars-$_fw.fd")
        } || {
            e2e_skip "[uefi] no UEFI firmware (set E2E_OVMF or E2E_OVMF_CODE+E2E_OVMF_VARS)"
            UEFI_SKIPPED=1
            return 0
        }
        _fwargs="-machine q35 $_fwargs"
    fi

    # A blank disk falls through to the CD. A disk that already boots an OS
    # (E2E_DISK_IMAGE) is run in two QEMU processes, like an operator booting
    # the ISO once: phase 1 boots the CD with -no-reboot (QEMU exits when stage0
    # reboots), phase 2 boots the disk alone. Both append to the same serial log.
    # (-boot once=d is ignored by OVMF; ejecting the CD in a live VM left the
    # reboot hanging.)
    _cd="-drive file=$ISO,media=cdrom,readonly=on,if=none,id=cd -device ide-cd,drive=cd"
    _hd="-drive file=$_disk,format=raw,if=none,id=hd -device virtio-blk-pci,drive=hd"
    : > "$_log"
    start_vm() { # extra qemu args...
        # shellcheck disable=SC2086
        qemu-system-x86_64 -enable-kvm -cpu host -m 3072 -smp 2 \
            -display none -monitor none \
            -chardev file,id=ser0,path="$_log",append=on -serial chardev:ser0 \
            $_fwargs "$@" \
            -nic user,model="${E2E_NIC:-virtio-net-pci}" >> "$WORK/qemu-$_fw.out" 2>&1 &
        QEMU_PID=$!
    }
    _phase=1
    if [ -n "${E2E_DISK_IMAGE:-}" ]; then
        e2e_info "[$_fw] phase 1: boot the CD (stage0) with -no-reboot; serial log: $_log"
        # shellcheck disable=SC2086
        start_vm -no-reboot $_cd,bootindex=1 $_hd,bootindex=2
    else
        _phase=0
        e2e_info "[$_fw] booting (timeout ${E2E_TIMEOUT:-3600}s, serial log: $_log)"
        # shellcheck disable=SC2086
        start_vm $_cd,bootindex=2 $_hd,bootindex=1
    fi

    _result=timeout
    _i=0
    while [ "$_i" -lt "${E2E_TIMEOUT:-3600}" ]; do
        if ! kill -0 "$QEMU_PID" 2>/dev/null; then
            wait "$QEMU_PID" 2>/dev/null
            if [ "$_phase" = 1 ]; then
                # stage0 rebooted: continue from the disk only.
                _phase=2
                e2e_info "[$_fw] phase 2: stage0 rebooted; booting the disk"
                # shellcheck disable=SC2086
                start_vm $_hd,bootindex=1
                continue
            fi
            _result=qemu-exited; break
        fi
        if grep -aqF "$FINAL_MARKER" "$_log" 2>/dev/null; then _result=final-os; break; fi
        if grep -aqE '=== (disk-prep|stage1-install) exit status [1-9]|reinstall.sh failed|not rebooting|entering rescue' "$_log" 2>/dev/null; then
            _result=failed; break
        fi
        sleep 5
        _i=$((_i + 5))
    done
    sleep 3
    kill "$QEMU_PID" 2>/dev/null
    wait "$QEMU_PID" 2>/dev/null
    QEMU_PID=

    _l=$(tr -d '\r' < "$_log" 2>/dev/null)
    case "$_fw" in
        bios) _layout='firmware=bios -> MBR'; _platform='Installing for i386-pc platform' ;;
        uefi) _layout='firmware=uefi -> GPT'; _platform='Installing for x86_64-efi platform' ;;
    esac
    e2e_assert_contains "[$_fw] disk-prep picks the firmware layout" "$_layout" "$_l"
    e2e_assert_contains "[$_fw] disk-prep wipes the backup GPT tail" "seek=33552384 count=2048" "$_l"
    e2e_assert_contains "[$_fw] setup-disk installs grub for the firmware" "$_platform" "$_l"
    e2e_assert_contains "[$_fw] stage1 firstboot starts automatically" "[stage1] firstboot started" "$_l"
    e2e_assert_contains "[$_fw] stage1 brings up the network" "[stage1] network: eth0" "$_l"
    e2e_assert_contains "[$_fw] reinstall.sh completes in stage1" "[stage1] reinstall.sh finished" "$_l"
    [ "$_fw" = uefi ] && e2e_assert_contains "[uefi] reinstall.sh sets BootNext" "BootNext:" "$_l"
    e2e_assert_not_contains "[$_fw] no rescue fallback" "entering rescue" "$_l"
    if [ "$_result" = final-os ]; then
        PASS=$((PASS + 1)); printf 'PASS: [%s] boots into the final OS\n' "$_fw"
    else
        FAIL=$((FAIL + 1)); printf 'FAIL: [%s] boots into the final OS\n       result: %s; serial log tail:\n' "$_fw" "$_result"
        tr -d '\r' < "$_log" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | grep -av '^ *$' | tail -n 25 | sed 's/^/       | /'
        E2E_KEEP=1
    fi
}

UEFI_SKIPPED=0
for fw in ${E2E_FIRMWARE:-bios uefi}; do
    case "$fw" in
        bios|uefi) run_chain "$fw" ;;
        *) e2e_fail "unknown firmware [$fw] in E2E_FIRMWARE"; FAIL=$((FAIL + 1)) ;;
    esac
done

e2e_summary
