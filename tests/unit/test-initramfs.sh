#!/bin/sh
# Unit tests for the stage0 initramfs feature (task 3.3 — stage0-netboot-image).
#
# Asserts:
#   1. stage0/features.d/stage0.files bakes the stage0 apkovl
#      (/stage0.apkovl.tar.gz) rather than individual payload/tool paths;
#   2. the build helper's plan stages the payload into the apkovl and emits
#      `chmod +x` for stage0-main/stage0-login/menu/disk-prep/stage1-install/
#      reinstall-adapter/rescue + `tar -czf` for the apkovl;
#   3. the mkinitfs command uses `-F` with the `base` + `stage0` feature;
#   4. DRY_RUN=1 performs no staging/tar and no mkinitfs.
#
# Runs under any POSIX sh. Invoke with: sh tests/unit/test-initramfs.sh

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)
FILES_LIST="$REPO_ROOT/stage0/features.d/stage0.files"
BUILD_HELPER="$REPO_ROOT/stage0/build-initramfs.sh"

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

# Source the build helper. (RED phase: when build-initramfs.sh is absent, the
# functions stay undefined and the plan tests fail explicitly.)
if [ -r "$BUILD_HELPER" ]; then
    . "$BUILD_HELPER"
fi

type build_initramfs_plan >/dev/null 2>&1 \
    && type build_initramfs_run >/dev/null 2>&1
assert_return_ok "build-initramfs defines plan + run helpers" "$?"

# ---------------------------------------------------------------------------
# (1) .files list completeness
# ---------------------------------------------------------------------------

if [ -r "$FILES_LIST" ]; then
    files=$(sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' "$FILES_LIST")
    pass ".files list is present and readable"
else
    files=''
    fail ".files list is present and readable" "missing $FILES_LIST"
fi

required_paths="
/stage0.apkovl.tar.gz
"

for p in $required_paths; do
    assert_contains ".files references $p" "$p" "$files"
done

# ---------------------------------------------------------------------------
# Plan seams + (2) chmod normalization, (3) mkinitfs feature list
# ---------------------------------------------------------------------------

tmpdir=$(mktemp -d) || exit 1
export REPO_ROOT
export TARGET_ROOT="$tmpdir/root"
export MKINITFS_OUT="$tmpdir/initramfs"
export KERNEL_VERSION="6.12.119-0-lts"
export APKOVL_STAGE="$tmpdir/stage"
export APKOVL_OUT="$tmpdir/apkovl.tar.gz"

plan=$(build_initramfs_plan 2>"$tmpdir/plan.err"); st=$?
assert_return_ok "build_initramfs_plan returns 0" "$st"

for exe in menu disk-prep rescue stage0-main stage0-login stage1-install reinstall-adapter; do
    assert_contains "plan chmods +x $exe" \
        "chmod +x $APKOVL_STAGE/usr/local/sbin/$exe" "$plan"
done

assert_contains "plan chmods +x stage1.start" \
    "chmod +x $APKOVL_STAGE/stage1/etc/local.d/stage1.start" "$plan"

assert_contains "plan packages the payload as an apkovl" \
    "tar -czf $APKOVL_OUT -C $APKOVL_STAGE ." "$plan"

assert_contains "plan runs mkinitfs" "mkinitfs " "$plan"
assert_contains "mkinitfs uses -F with base + network + cdrom + disk/fs + stage0" "-F 'base network cdrom ata nvme scsi usb virtio ext4 stage0'" "$plan"
case "$plan" in
    *"base"*"stage0"*) pass "feature list carries base and stage0" ;;
    *) fail "feature list carries base and stage0" "missing base/stage0 in: $plan" ;;
esac

# Autologin: getty runs stage0-login (via `getty -n -l`), which sets up the
# terminal and execs the orchestrator; /etc/inittab is overridden to autologin
# the consoles into the menu instead of a root login prompt.
login_file="$REPO_ROOT/stage0/payload/usr/local/sbin/stage0-login"
if [ -r "$login_file" ]; then
    login=$(cat "$login_file")
    pass "stage0-login file is present"
    assert_contains "login guards against running in stage1" '[ ! -x /usr/local/sbin/stage0-main ]' "$login"
    assert_contains "login defaults TERM to linux" 'export TERM=${TERM:-linux}' "$login"
    assert_contains "login sizes the terminal before dialog" "timeout 5 resize" "$login"
    assert_contains "login falls back to 80 columns when size is unknown" "COLUMNS=80" "$login"
    assert_contains "login execs the orchestrator" "exec /usr/local/sbin/stage0-main" "$login"
else
    fail "stage0-login file is present" "missing $login_file"
fi

inittab_file="$REPO_ROOT/stage0/payload/etc/inittab"
if [ -r "$inittab_file" ]; then
    inittab=$(cat "$inittab_file")
    pass "inittab override file is present"
    assert_contains "inittab keeps openrc sysinit" "::sysinit:/sbin/openrc sysinit" "$inittab"
    assert_contains "inittab keeps openrc default" "::wait:/sbin/openrc default" "$inittab"
    assert_contains "inittab autologins tty1 into the menu" "tty1::respawn:/sbin/getty -n -l /usr/local/sbin/stage0-login" "$inittab"
    assert_contains "inittab autologins the serial console" "ttyS0::respawn:/sbin/getty -L -n -l /usr/local/sbin/stage0-login" "$inittab"
else
    fail "inittab override file is present" "missing $inittab_file"
fi
stage1_inittab_file="$REPO_ROOT/stage1/etc/inittab"
if [ -r "$stage1_inittab_file" ]; then
    stage1_inittab=$(cat "$stage1_inittab_file")
    pass "stage1 inittab file is present"
    assert_contains "stage1 inittab uses a plain getty (no autologin)" "tty1::respawn:/sbin/getty 38400 tty1" "$stage1_inittab"
else
    fail "stage1 inittab file is present" "missing $stage1_inittab_file"
fi
assert_contains "plan stages the login replacement" "/usr/local/sbin/stage0-login" "$plan"
assert_contains "plan stages the inittab override" "/etc/inittab" "$plan"
assert_contains "plan stages the stage1 inittab" "/stage1/etc/inittab" "$plan"
assert_contains "plan stages the defaults file" "/etc/netinstall/defaults.conf" "$plan"

# DEFAULTS_FILE override: when set, the plan copies it over the baked defaults.
defaults_file="$tmpdir/custom-defaults.conf"
printf "DEFAULT_SSH_KEY='custom'\n" > "$defaults_file"
export DEFAULTS_FILE="$defaults_file"
plan_def=$(build_initramfs_plan 2>"$tmpdir/plan-def.err"); st_def=$?
assert_return_ok "build_initramfs_plan with DEFAULTS_FILE returns 0" "$st_def"
assert_contains "plan copies the custom defaults file" \
    "cp $defaults_file $APKOVL_STAGE/etc/netinstall/defaults.conf" "$plan_def"
unset DEFAULTS_FILE

# SEED_FILE (test only): baked in as seed.json; absent by default.
assert_not_contains "no seed.json in a normal build" "seed.json" "$plan_def"
seed_file="$tmpdir/seed.json"
printf '{}\n' > "$seed_file"
plan_seed=$(SEED_FILE="$seed_file" build_initramfs_plan 2>/dev/null); st_seed=$?
assert_return_ok "build_initramfs_plan with SEED_FILE returns 0" "$st_seed"
assert_contains "plan bakes the seed config" \
    "cp $seed_file $APKOVL_STAGE/etc/netinstall/seed.json" "$plan_seed"
plan_seed=$(SEED_FILE="$tmpdir/missing-seed.json" build_initramfs_plan 2>/dev/null); st_seed=$?
assert_return_fail "unreadable SEED_FILE rejected" "$st_seed"
assert_eq "unreadable SEED_FILE emits no plan" "" "$plan_seed"

# CATALOG_FILE (build.sh BSD_MIRROR): copied over the baked catalog.
cat_file="$tmpdir/cat.json"
printf '{}\n' > "$cat_file"
plan_cat=$(CATALOG_FILE="$cat_file" build_initramfs_plan 2>/dev/null)
assert_contains "plan copies the catalog override" \
    "cp $cat_file $APKOVL_STAGE/etc/netinstall/os-catalog.json" "$plan_cat"
plan_cat=$(CATALOG_FILE="$tmpdir/missing-cat.json" build_initramfs_plan 2>/dev/null); st_cat=$?
assert_return_fail "unreadable CATALOG_FILE rejected" "$st_cat"

# ---------------------------------------------------------------------------
# (4) DRY_RUN=1 performs no install / no mkinitfs
# ---------------------------------------------------------------------------

rm -rf "$TARGET_ROOT" "$MKINITFS_OUT" "$APKOVL_STAGE" "$APKOVL_OUT"
export DRY_RUN=1
build_initramfs_run > "$tmpdir/dry.out" 2> "$tmpdir/dry.err"; st=$?
unset DRY_RUN
assert_return_ok "dry-run build returns 0" "$st"

if [ -e "$TARGET_ROOT" ]; then
    fail "DRY_RUN=1 installs nothing" "unexpected target root: $TARGET_ROOT"
else
    pass "DRY_RUN=1 installs nothing"
fi

if [ -e "$APKOVL_OUT" ]; then
    fail "DRY_RUN=1 creates no apkovl" "unexpected apkovl: $APKOVL_OUT"
else
    pass "DRY_RUN=1 creates no apkovl"
fi

if [ -e "$MKINITFS_OUT" ]; then
    fail "DRY_RUN=1 runs no mkinitfs" "unexpected output: $MKINITFS_OUT"
else
    pass "DRY_RUN=1 runs no mkinitfs"
fi

assert_contains "dry-run still emits the chmod plan" \
    "chmod +x $APKOVL_STAGE/usr/local/sbin/menu" "$(cat "$tmpdir/dry.out")"

rm -rf "$tmpdir"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
