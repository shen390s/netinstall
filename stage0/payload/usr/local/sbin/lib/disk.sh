#!/bin/sh
# disk.sh — disk enumeration, identity, and stable-id helpers (stage0-netboot-image).
#
# Operates on real tool output rather than hardcoded values:
#   - identity (model/serial/size) is parsed from `lsblk -P -d -o NAME,MODEL,SERIAL,SIZE`
#     (KEY="value" pairs). The plain `-o` form separates columns with single spaces and
#     is not reliably parseable when MODEL contains spaces, so the parser consumes the
#     `-P` pair form, which is unambiguous and shell-safe (no eval).
#   - stable ids are resolved from /dev/disk/by-id symlinks (or a test fixture dir).
#
# All functions are POSIX sh (busybox ash compatible); no bashisms.

# disk_parse <line>
# Parse one `lsblk -P -d -o NAME,MODEL,SERIAL,SIZE` line (KEY="value" pairs) and set
# the shell variables name, model, serial, size. Returns 0 on success, 1 on failure.
disk_parse() {
    _line=${1:-}
    [ -n "$_line" ] || return 1
    name=$(printf '%s\n' "$_line" | sed -n 's/^NAME="\([^"]*\)".*/\1/p')
    model=$(printf '%s\n' "$_line" | sed -n 's/.*MODEL="\([^"]*\)".*/\1/p')
    serial=$(printf '%s\n' "$_line" | sed -n 's/.*SERIAL="\([^"]*\)".*/\1/p')
    size=$(printf '%s\n' "$_line" | sed -n 's/.*SIZE="\([^"]*\)".*/\1/p')
    type=$(printf '%s\n' "$_line" | sed -n 's/.*TYPE="\([^"]*\)".*/\1/p')
    [ -n "$name" ] || return 1
    return 0
}

# disk_enumerate [file]
# Read `lsblk -P -d -o NAME,MODEL,SERIAL,SIZE` output from <file> (or stdin) and emit
# one `name|model|serial|size` line per device. Purely transforms its input.
disk_enumerate() {
    while IFS= read -r _line; do
        case "$_line" in
            '') continue ;;
        esac
        if disk_parse "$_line"; then
            case "$type" in
                rom|loop) continue ;;
            esac
            printf '%s|%s|%s|%s\n' "$name" "$model" "$serial" "$size"
        fi
    done < "${1:-/proc/self/fd/0}"
}

# disk_serial_from_sysfs <name> [root]
# Print a block device's serial straight from sysfs, or nothing + non-zero.
# SCSI disks expose it as the VPD page 0x80 unit serial number; ATA/NVMe disks
# expose it as the "serial" attribute. lsblk's SERIAL column can be empty in a
# system without udev (it prefers ID_SERIAL), so read the kernel's own value.
#
# vpd_pg80 is the raw VPD page: a 4-byte header (peripheral byte, page code
# 0x80, 2-byte length) and then the serial, space-padded. The header must be
# skipped: its 0x80 is invalid UTF-8 (musl sed then matches nothing on the
# config line) and its length byte is a control character (invalid JSON). Only
# printable ASCII is kept, and surrounding blanks are trimmed.
disk_serial_from_sysfs() {
    _name=${1:-}
    _root=${2:-/sys/block}
    [ -n "$_name" ] || return 1
    for _f in "$_root/$_name/device/vpd_pg80" "$_root/$_name/device/serial"; do
        [ -r "$_f" ] || continue
        case "$_f" in
            */vpd_pg80) _s=$(tail -c +5 "$_f" 2>/dev/null | LC_ALL=C tr -cd ' -~') ;;
            *)          _s=$(LC_ALL=C tr -cd ' -~' < "$_f" 2>/dev/null) ;;
        esac
        _s=$(printf '%s' "$_s" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        [ -n "$_s" ] && { printf '%s\n' "$_s"; return 0; }
    done
    return 1
}

# disk_fill_serial <name|model|serial|size lines> [root]
# For each identity line whose serial is empty, fill it from sysfs. Purely
# transforms its input (with a side-effecting sysfs read per empty serial).
disk_fill_serial() {
    _lines=${1:-}
    _root=${2:-/sys/block}
    while IFS='|' read -r _n _m _s _z; do
        [ -n "$_n" ] || continue
        if [ -z "$_s" ]; then
            _s=$(disk_serial_from_sysfs "$_n" "$_root")
        fi
        printf '%s|%s|%s|%s\n' "$_n" "$_m" "$_s" "$_z"
    done <<EOF
$_lines
EOF
}

# disk_list
# Enumerate all block devices with identity. This is the single side-effecting
# entry point (runs lsblk); the parsing logic above is the testable pure core.
# Writes lsblk output to a temp file (not a pipe) so disk_enumerate reads a
# plain file regardless of the surrounding fd/stdin context.
disk_list() {
    _tmp=${TMPDIR:-/tmp}/disk-list.$$
    lsblk -P -d -o NAME,MODEL,SERIAL,SIZE,TYPE > "$_tmp" 2>"$_tmp.err"
    _out=$(disk_enumerate "$_tmp")
    if [ -z "$_out" ]; then
        echo "disk.sh: no disks parsed; lsblk stdout:" >&2
        cat "$_tmp" >&2
        echo "disk.sh: lsblk stderr:" >&2
        cat "$_tmp.err" >&2
    else
        _out=$(disk_fill_serial "$_out")
    fi
    printf '%s\n' "$_out"
    rm -f "$_tmp" "$_tmp.err"
}

# disk_by_id_path <model> <serial>
# Form the udev ata-style stable by-id path for a SATA disk from its model and
# serial: /dev/disk/by-id/ata-<MODEL with spaces->underscores>_<SERIAL>.
# (For disks that expose a WWN/EUI/NVMe id, prefer disk_resolve_by_id below.)
disk_by_id_path() {
    _model=${1:-}
    _serial=${2:-}
    if [ -z "$_model" ] || [ -z "$_serial" ]; then
        return 1
    fi
    _id_model=$(printf '%s' "$_model" | tr ' ' '_')
    printf '/dev/disk/by-id/ata-%s_%s\n' "$_id_model" "$_serial"
}

# disk_resolve_by_id <device_name> [by_id_dir]
# Print the first stable by-id symlink path that resolves to <device_name>.
# Scans /dev/disk/by-id by default, or <by_id_dir> when supplied (testable).
# Returns 0 if found, 1 if no by-id link resolves to the device.
disk_resolve_by_id() {
    _dev=${1:-}
    _dir=${2:-/dev/disk/by-id}
    [ -n "$_dev" ] || return 1
    [ -d "$_dir" ] || return 1
    for _link in "$_dir"/*; do
        [ -L "$_link" ] || continue
        _target=$(readlink "$_link") || continue
        case "$_target" in
            *"/$_dev") printf '%s\n' "$_link"; return 0 ;;
        esac
    done
    return 1
}
