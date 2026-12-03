#!/bin/sh
# Unit tests for the Configuration Menu non-interactive core (task 2.1 —
# stage0-netboot-image).
#
# Drives the pure config-assembly/validation/confirmation-gating functions of
# the `menu` script without launching the dialog TUI, and asserts:
#   1. a full set of answers yields a schema-valid DeploymentConfig;
#   2. an unsupported OS selection is rejected;
#   3. a missing/empty target disk is rejected;
#   4. no config is emitted (and a wipe guard is set) when the operator does
#      not confirm the full wipe;
#   5. disk identity fields (model/serial/size) appear in the emitted config;
#   6. dhcp vs static network and proxy fields round-trip correctly.
#
# Run with: sh tests/unit/test-menu.sh

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)
SBIN_DIR="$REPO_ROOT/stage0/payload/usr/local/sbin"
LIB_DIR="$SBIN_DIR/lib"
NETINSTALL_DIR="$REPO_ROOT/stage0/payload/etc/netinstall"

# Point the menu core at the checked-in catalog (test seam).
MENU_OS_CATALOG="$NETINSTALL_DIR/os-catalog.json"
export MENU_OS_CATALOG

# Source the disk helper for identity + by-id path, then the menu core.
. "$LIB_DIR/disk.sh"
MENU_TEST_MODE=1
. "$SBIN_DIR/menu"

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
        *"$2"*) fail "$1" "expected output to NOT contain [$2]" ;;
        *) pass "$1" ;;
    esac
}

assert_balanced_json() { # name json
    _ob=$(printf '%s\n' "$2" | tr -cd '{' | wc -c)
    _cb=$(printf '%s\n' "$2" | tr -cd '}' | wc -c)
    _osq=$(printf '%s\n' "$2" | tr -cd '[' | wc -c)
    _csq=$(printf '%s\n' "$2" | tr -cd ']' | wc -c)
    if [ "$_ob" -eq "$_cb" ] && [ "$_osq" -eq "$_csq" ]; then
        pass "$1"
    else
        fail "$1" "unbalanced JSON: {$_ob vs }$_cb, [$_osq vs ]$_csq"
    fi
}

# ---------------------------------------------------------------------------
# Fixture: disk identity derived from disk.sh (by-id path + model/serial/size).
# ---------------------------------------------------------------------------
DISK_MODEL="Samsung SSD 870 EVO 500GB"
DISK_SERIAL="S6PXNX0R123456"
DISK_SIZE="500107862016"
DISK_ID=$(disk_by_id_path "$DISK_MODEL" "$DISK_SERIAL")

# emit <os_cat> <os_distro> <os_ver> <os_img_name> <os_lang> <os_img> \
#      <user> <pass> <ssh_key> <ssh_port> \
#      <net_mode> <ipv4> <gw> <dns> \
#      <px_http> <px_https> <px_all> <px_no> <px_github> \
#      <wipe>
# Thin wrapper that prepends the constant disk identity and delegates to the
# menu core (20 answers + 4 disk fields = the core's 24-answer signature).
emit() {
    menu_config_emit \
        "$DISK_ID" "$DISK_MODEL" "$DISK_SERIAL" "$DISK_SIZE" \
        "$1" "$2" "$3" "$4" "$5" "$6" \
        "$7" "$8" "$9" "${10}" \
        "${11}" "${12}" "${13}" "${14}" \
        "${15}" "${16}" "${17}" "${18}" "${19}" \
        "${20}"
}

# The menu sources /etc/netinstall/defaults.conf for build-time pre-fills. Every
# DEFAULT_* the menu reads must be defined there (build.sh generates the same
# set when a build.conf is present), so assert the baked file is complete.
_baked_defaults=$(cat "$NETINSTALL_DIR/defaults.conf")
for _var in DEFAULT_SSH_KEY DEFAULT_USERNAME DEFAULT_PASSWORD DEFAULT_SSH_PORT \
            DEFAULT_NETWORK_MODE DEFAULT_NETWORK_IPV4 DEFAULT_NETWORK_GATEWAY DEFAULT_NETWORK_DNS \
            DEFAULT_PROXY_HTTP DEFAULT_PROXY_HTTPS DEFAULT_PROXY_ALL DEFAULT_PROXY_NO DEFAULT_PROXY_GITHUB; do
    assert_contains "baked defaults.conf defines $_var" "$_var=" "$_baked_defaults"
done

tmpout=$(mktemp) || exit 1
trap 'rm -f "$tmpout"' EXIT HUP INT TERM

# ---------------------------------------------------------------------------
# (1) Full answers -> schema-valid config; (5) disk identity; (6) static/proxy.
# ---------------------------------------------------------------------------
MENU_WIPE_GUARD=
emit linux debian 12 "" "" "" \
    ops "" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample" 22 \
    static 192.168.1.100/24 192.168.1.1 1.1.1.1 \
    http://proxy.example:8080 http://proxy.example:8080 http://proxy.example:8080 "localhost,127.0.0.1" https://ghproxy.example.com \
    yes >"$tmpout" 2>/dev/null
RC=$?
OUT=$(cat "$tmpout")
assert_return_ok "full answers emit returns 0" "$RC"
assert_eq "confirmed wipe sets guard" "confirmed" "$MENU_WIPE_GUARD"

menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "full answers validate against critical schema invariants" "$?"
assert_balanced_json "full config JSON is balanced" "$OUT"

assert_contains "config is a JSON object" '"targetDisk"' "$OUT"
assert_contains "disk by-id id appears" "\"id\":\"$DISK_ID\"" "$OUT"
assert_contains "disk model appears" "\"model\":\"Samsung SSD 870 EVO 500GB\"" "$OUT"
assert_contains "disk serial appears" "\"serial\":\"S6PXNX0R123456\"" "$OUT"
assert_contains "disk size appears" "\"size\":\"500107862016\"" "$OUT"
assert_contains "os category linux" "\"category\":\"linux\"" "$OUT"
assert_contains "os distro" "\"distro\":\"debian\"" "$OUT"
assert_contains "os version" "\"version\":\"12\"" "$OUT"
assert_contains "network mode static" "\"mode\":\"static\"" "$OUT"
assert_contains "static ipv4" "\"ipv4\":\"192.168.1.100/24\"" "$OUT"
assert_contains "static gateway" "\"gateway\":\"192.168.1.1\"" "$OUT"
assert_contains "static dns" "\"dns\":\"1.1.1.1\"" "$OUT"
assert_contains "proxy http" "\"http\":\"http://proxy.example:8080\"" "$OUT"
assert_contains "proxy https" "\"https\":\"http://proxy.example:8080\"" "$OUT"
assert_contains "proxy all" "\"all\":\"http://proxy.example:8080\"" "$OUT"
assert_contains "proxy noProxy array" "\"noProxy\":[\"localhost\",\"127.0.0.1\"]" "$OUT"
assert_contains "proxy githubProxy" "\"githubProxy\":\"https://ghproxy.example.com\"" "$OUT"
assert_contains "credentials username" "\"username\":\"ops\"" "$OUT"
assert_contains "credentials sshKey" "\"sshKey\":\"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample\"" "$OUT"
assert_contains "credentials sshPort integer" "\"sshPort\":22" "$OUT"

# ---------------------------------------------------------------------------
# Password + ssh key together are rejected (reinstall.sh accepts only one).
# ---------------------------------------------------------------------------
OUT=$(emit linux debian 12 "" "" "" \
    ops changeme "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample" 22 \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "password + ssh key rejected" "$RC"
assert_eq "password + ssh key emits no config" "" "$OUT"

# ---------------------------------------------------------------------------
# (6) dhcp config round-trips (and omits static-only fields).
# ---------------------------------------------------------------------------
OUT=$(emit linux alpine 3.21 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes)
RC=$?
assert_return_ok "dhcp answers emit returns 0" "$RC"
assert_contains "dhcp mode" "\"mode\":\"dhcp\"" "$OUT"
assert_not_contains "dhcp omits ipv4" "\"ipv4\"" "$OUT"
assert_not_contains "dhcp omits gateway" "\"gateway\"" "$OUT"
menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "dhcp config validates" "$?"
assert_balanced_json "dhcp config JSON is balanced" "$OUT"

# ---------------------------------------------------------------------------
# (2) Unsupported OS is rejected.
# ---------------------------------------------------------------------------
OUT=$(emit linux mint 21 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "unsupported OS rejected" "$RC"
assert_eq "unsupported OS emits no config" "" "$OUT"

# Also reject a category outside the closed enum.
OUT=$(emit macos macos 15 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "os.category outside enum rejected" "$RC"
assert_eq "bad category emits no config" "" "$OUT"

# ---------------------------------------------------------------------------
# (3) Missing/empty disk is rejected.
# ---------------------------------------------------------------------------
OUT=$(menu_config_emit \
    "" "" "" "" \
    linux debian 12 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "empty disk rejected" "$RC"
assert_eq "empty disk emits no config" "" "$OUT"

# A plain /dev/<name> fallback (disks without a by-id symlink, e.g. a virtual
# disk with no serial) is accepted, with model/serial allowed to be empty.
OUT=$(menu_config_emit \
    /dev/sda "QEMU HARDDISK" "" "134217728" \
    linux debian 12 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_ok "plain /dev/<name> disk with empty serial accepted" "$RC"
assert_contains "fallback disk id emitted" '"id":"/dev/sda"' "$OUT"
assert_contains "empty serial emitted" '"serial":""' "$OUT"
menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "fallback disk config validates" "$?"

# A non-/dev id is still rejected.
OUT=$(menu_config_emit \
    sda "$DISK_MODEL" "$DISK_SERIAL" "$DISK_SIZE" \
    linux debian 12 "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "non-/dev disk id rejected" "$RC"
assert_eq "non-/dev disk id emits no config" "" "$OUT"

# ---------------------------------------------------------------------------
# Windows / dd per-category `extra` fields round-trip and are validated.
# ---------------------------------------------------------------------------
OUT=$(emit windows windows any "Windows 11 Pro" en-us "" \
    "" "Passw0rd!" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes)
RC=$?
assert_return_ok "windows answers emit returns 0" "$RC"
assert_contains "windows category" "\"category\":\"windows\"" "$OUT"
assert_contains "windows imageName" "\"imageName\":\"Windows 11 Pro\"" "$OUT"
assert_contains "windows lang" "\"lang\":\"en-us\"" "$OUT"
menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "windows config validates" "$?"
assert_balanced_json "windows config JSON is balanced" "$OUT"

# Windows: reinstall.sh uses only the password; an SSH key is not supported
# and a missing password would make reinstall.sh prompt (unattended -> abort).
OUT=$(emit windows windows any "Windows 11 Pro" en-us "" \
    "" "" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample" "" \
    dhcp "" "" "" "" "" "" "" "" yes 2>/dev/null)
assert_return_fail "windows with an ssh key (no password) rejected" "$?"
assert_eq "windows ssh key emits no config" "" "$OUT"
OUT=$(emit windows windows any "Windows 11 Pro" en-us "" \
    "" "" "" "" dhcp "" "" "" "" "" "" "" "" yes 2>/dev/null)
assert_return_fail "windows without a password rejected" "$?"
assert_eq "windows without password emits no config" "" "$OUT"

OUT=$(emit windows windows any "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "windows missing imageName/lang rejected" "$RC"
assert_eq "windows missing extra emits no config" "" "$OUT"

OUT=$(emit dd dd any "" "" "https://example.com/img.raw" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes)
RC=$?
assert_return_ok "dd answers emit returns 0" "$RC"
assert_contains "dd category" "\"category\":\"dd\"" "$OUT"
assert_contains "dd img" "\"img\":\"https://example.com/img.raw\"" "$OUT"
menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "dd config validates" "$?"
assert_balanced_json "dd config JSON is balanced" "$OUT"

OUT=$(emit dd dd any "" "" "" \
    "" "" "" "" \
    dhcp "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "dd missing img rejected" "$RC"
assert_eq "dd missing img emits no config" "" "$OUT"

# ---------------------------------------------------------------------------
# Invalid network.mode is rejected.
# ---------------------------------------------------------------------------
OUT=$(emit linux debian 12 "" "" "" \
    "" "" "" "" \
    bogus "" "" "" \
    "" "" "" "" "" \
    yes 2>/dev/null)
RC=$?
assert_return_fail "invalid network.mode rejected" "$RC"
assert_eq "invalid network.mode emits no config" "" "$OUT"

# ---------------------------------------------------------------------------
# (4) Unconfirmed wipe -> no config emitted and a guard is set.
# ---------------------------------------------------------------------------
MENU_WIPE_GUARD=
emit linux debian 12 "" "" "" \
    ops changeme "" 22 \
    dhcp "" "" "" \
    "" "" "" "" "" \
    no >"$tmpout" 2>/dev/null
RC=$?
assert_eq "unconfirmed wipe returns 2" "2" "$RC"
assert_eq "unconfirmed wipe emits no config" "" "$(cat "$tmpout")"
assert_eq "unconfirmed wipe sets guard" "unconfirmed" "$MENU_WIPE_GUARD"

# ---------------------------------------------------------------------------
# Multi-level OS picker: catalog helpers + navigation (dialog stubbed).
# ---------------------------------------------------------------------------
tmpdir_pick=$(mktemp -d) || exit 1
trap 'rm -f "$tmpout"; rm -rf "$tmpdir_pick"' EXIT HUP INT TERM
cats=$(MENU_FIRMWARE=bios menu_catalog_categories | tr '\n' ' ')
assert_eq "catalog categories in catalog order" "linux windows bsd dd " "$cats"

# bsd: fixed-URL dd images; BIOS-only entries hidden on UEFI.
assert_eq "bios: bsd distros" "freebsd openbsd opnsense " "$(MENU_FIRMWARE=bios menu_catalog_distros bsd | tr '\n' ' ')"
assert_eq "uefi: opnsense is still offered (FreeBSD-based entry)" "freebsd openbsd opnsense " "$(MENU_FIRMWARE=uefi menu_catalog_distros bsd | tr '\n' ' ')"
assert_eq "uefi: OPNsense nano (BIOS-only) is hidden" "26.7 " "$(MENU_FIRMWARE=uefi menu_catalog_versions bsd opnsense | tr '\n' ' ')"
assert_eq "bios: both OPNsense entries" "26.7 26.7-nano " "$(MENU_FIRMWARE=bios menu_catalog_versions bsd opnsense | tr '\n' ' ')"
assert_eq "freebsd versions, newest (15.1) last" "14.5 15.1-zfs 15.1 " "$(MENU_FIRMWARE=bios menu_catalog_versions bsd freebsd | tr '\n' ' ')"
assert_contains "bsd category label" "BSD (" "$(menu_category_label bsd)"
OUT=$(emit bsd freebsd 15.1 "" "" "" ops "" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample" 22 dhcp "" "" "" "" "" "" "" "" yes 2>/dev/null)
assert_return_ok "bsd config emits" "$?"
assert_contains "bsd config category" "\"category\":\"bsd\"" "$OUT"
assert_contains "bsd config has empty extra" "\"version\":\"15.1\",\"extra\":{}" "$OUT"
menu_config_validate "$OUT" 2>/dev/null
assert_return_ok "bsd config validates" "$?"
export MENU_FIRMWARE=bios
distros=$(menu_catalog_distros linux)
assert_contains "linux distros include debian" "debian" "$distros"
assert_eq "linux distros are unique" "$(printf '%s\n' "$distros" | sort -u | wc -l)" "$(printf '%s\n' "$distros" | wc -l)"
assert_not_contains "linux distros exclude windows" "windows" "$distros"
assert_eq "windows has one distro" "windows" "$(menu_catalog_distros windows)"
assert_eq "alpine versions oldest first" "3.21 3.22 3.23 3.24 " "$(menu_catalog_versions linux alpine | tr '\n' ' ')"
assert_eq "distro label lists versions" "versions: 3.21, 3.22, 3.23, 3.24" "$(menu_distro_label linux alpine)"
assert_contains "linux category label counts distros" "Linux (" "$(menu_category_label linux)"
# Every picker result must be a real catalog entry.
for t in $(menu_catalog_categories); do
    for d in $(menu_catalog_distros "$t"); do
        for v in $(menu_catalog_versions "$t" "$d"); do
            menu_os_supported "$t" "$d" "$v" || fail "picker entry is in the catalog" "$t|$d|$v"
        done
    done
done
pass "every category/distro/version from the helpers is a catalog entry"

# Stub dialog: replay answers from $PICK_ANSWERS (one per line; BACK = rc 3, CANCEL = rc 1)
# and record each dialog title + default to $PICK_LOG.
PICK_ANSWERS="$tmpdir_pick/answers"; PICK_LOG="$tmpdir_pick/log"
menu_dialog_select() {
    _title=$1; _default=${2:-}
    printf '%s|%s|%s\n' "$_title" "$_default" "${MENU_BACK:-0}" >> "$PICK_LOG"
    _ans=$(sed -n 1p "$PICK_ANSWERS"); sed -i 1d "$PICK_ANSWERS"
    [ "$_ans" = BACK ] && return 3
    [ "$_ans" = CANCEL ] && return 1
    printf '%s\n' "$_ans"
}
pick() { # answers... -> echoes the picker result; status in $PICK_RC
    : > "$PICK_LOG"; printf '%s\n' "$@" > "$PICK_ANSWERS"
    PICK_OUT=$(menu_select_os); PICK_RC=$?
}

pick linux debian 12
assert_eq "picker: linux -> debian -> 12" "linux|debian|12" "$PICK_OUT"
assert_eq "picker: three dialogs shown" "3" "$(wc -l < "$PICK_LOG")"
assert_contains "picker: level 3 pre-selects the newest version" "Select debian version|13|1" "$(cat "$PICK_LOG")"
assert_contains "picker: level 2 has a Back button" "Select linux distribution||1" "$(cat "$PICK_LOG")"

pick windows
assert_eq "picker: windows skips distro + version" "windows|windows|any" "$PICK_OUT"
assert_eq "picker: windows needs one dialog" "1" "$(wc -l < "$PICK_LOG")"

pick linux nixos
assert_eq "picker: single-version distro skips level 3" "linux|nixos|26.05" "$PICK_OUT"

pick linux debian BACK alpine 3.22
assert_eq "picker: Back from versions returns to distros" "linux|alpine|3.22" "$PICK_OUT"
assert_contains "picker: distro list re-shown with the last choice highlighted" "Select linux distribution|debian|1" "$(cat "$PICK_LOG")"

pick linux BACK dd
assert_eq "picker: Back from distros returns to categories" "dd|dd|any" "$PICK_OUT"
assert_contains "picker: category list re-shown with the last choice highlighted" "Select operating system type|linux|0" "$(cat "$PICK_LOG")"

pick linux CANCEL
assert_return_fail "picker: Cancel on the distro list aborts" "$PICK_RC"
pick linux debian CANCEL
assert_return_fail "picker: Cancel on the version list aborts" "$PICK_RC"
pick BACK
assert_return_fail "picker: Back on the category list aborts" "$PICK_RC"
pick CANCEL
assert_return_fail "picker: Cancel on the category list aborts" "$PICK_RC"
assert_eq "picker: abort emits nothing" "" "$PICK_OUT"

# ---------------------------------------------------------------------------
# menu_dialog_form: one dialog --form for several fields (dialog stubbed).
# ---------------------------------------------------------------------------
fakebin_form="$tmpdir_pick/bin"; mkdir -p "$fakebin_form"
cat > "$fakebin_form/dialog" <<'EOF'
#!/bin/sh
# Record argv; echo each field's initial value back (like pressing OK).
printf '%s\n' "$@" > "$FORM_ARGV"
shift 5; shift 0
while [ "$#" -ge 8 ]; do printf '%s\n' "$4" >&2; shift 8; done
EOF
chmod +x "$fakebin_form/dialog"
FORM_ARGV="$tmpdir_pick/argv"; export FORM_ARGV
MENU_TMPDIR="$tmpdir_pick"
exec 3>/dev/null
tricky='a"b $HOME `x` \n'
out=$(PATH="$fakebin_form:$PATH" menu_dialog_form "Title" "User" "root" "Password" "$tricky" "Empty" "" "Port" "22")
assert_return_ok "form returns 0" "$?"
assert_eq "form field 1" "root" "$(menu_form_field "$out" 1)"
assert_eq "form field 2 is literal (quotes, \$, backticks, backslash)" "$tricky" "$(menu_form_field "$out" 2)"
assert_eq "form empty field" "" "$(menu_form_field "$out" 3)"
assert_eq "form field 4" "22" "$(menu_form_field "$out" 4)"
argv=$(cat "$FORM_ARGV")
assert_eq "form uses dialog --form" "--form" "$(sed -n 1p "$FORM_ARGV")"
assert_eq "form height/width/rows" "11 77 4" "$(sed -n '3p;4p;5p' "$FORM_ARGV" | tr '\n' ' ' | sed 's/ $//')"
assert_contains "form labels are passed" "Password" "$argv"
cat > "$fakebin_form/dialog" <<'EOF'
#!/bin/sh
exit 1
EOF
PATH="$fakebin_form:$PATH" menu_dialog_form "Title" "User" "root" >/dev/null
assert_return_fail "form Cancel returns non-zero" "$?"

# menu_dialog_radiolist: default tag starts "on", others "off"; echoes the tag.
cat > "$fakebin_form/dialog" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$FORM_ARGV"
# Answer with the tag that is "on" (like pressing OK without moving).
shift 5
while [ "$#" -ge 3 ]; do [ "$3" = on ] && printf '%s\n' "$1" >&2; shift 3; done
EOF
chmod +x "$fakebin_form/dialog"
out=$(PATH="$fakebin_form:$PATH" menu_dialog_radiolist "Login" password key "SSH public key" password "Pass word")
assert_eq "radiolist returns the default tag" "password" "$out"
assert_eq "radiolist marks only the default on" "key SSH public key off password Pass word on " \
    "$(sed -n '6,$p' "$FORM_ARGV" | tr '\n' ' ')"
assert_eq "radiolist uses dialog --radiolist" "--radiolist" "$(sed -n 1p "$FORM_ARGV")"
out=$(PATH="$fakebin_form:$PATH" menu_dialog_radiolist "Disk" "" /dev/sda "a | 1 | 1G" /dev/sdb "b | 2 | 2G")
assert_eq "radiolist defaults to the first tag" "/dev/sda" "$out"
printf '#!/bin/sh\nexit 1\n' > "$fakebin_form/dialog"
PATH="$fakebin_form:$PATH" menu_dialog_radiolist "Disk" "" a b >/dev/null
assert_return_fail "radiolist Cancel returns non-zero" "$?"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
