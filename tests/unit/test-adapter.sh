#!/bin/sh
# Unit tests for the Reinstall Adapter (task 2.2 — stage0-netboot-image).
#
# Exercises the config -> reinstall argv/env mapping plus the proxy-env patch:
#   1. argv mapping for linux/windows/dd categories matches the os-catalog
#   2. unsupported OS selections are rejected (non-zero, no argv)
#   3. credentials/access flags map to --username/--password/--ssh-key/--ssh-port
#      and --web-port/--frpc-config
#   4. the proxy env block matches proxy.sh `proxy_exports` output
#   5. reinstall/patches/proxy-env.patch applies cleanly to the pinned
#      reinstall/reinstall.sh and injects the five proxy exports
#
# Runs under any POSIX sh. Invoke with: sh tests/unit/test-adapter.sh

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)

ADAPTER="$REPO_ROOT/stage0/payload/usr/local/sbin/reinstall-adapter"
ADAPTER_OS_CATALOG="$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json"
ADAPTER_PROXY_LIB="$REPO_ROOT/stage0/payload/usr/local/sbin/lib/proxy.sh"
PATCH_FILE="$REPO_ROOT/reinstall/patches/proxy-env.patch"
PATCH_TARGET="$REPO_ROOT/reinstall/reinstall.sh"

export ADAPTER_OS_CATALOG ADAPTER_PROXY_LIB

# Source the proxy helper and the adapter under test. (RED phase: the adapter
# does not exist yet, so `map_config_to_reinstall` stays undefined.)
. "$ADAPTER_PROXY_LIB"
. "$ADAPTER"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n       %s\n' "$1" "$2"; }

assert_eq() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass "$1"
    else
        fail "$1" "expected [$2] got [$3]"
    fi
}

assert_return_ok() { # name status
    if [ "$2" -eq 0 ]; then pass "$1"; else fail "$1" "expected status 0 got $2"; fi
}

assert_return_fail() { # name status
    if [ "$2" -ne 0 ]; then pass "$1"; else fail "$1" "expected non-zero status got $2"; fi
}

assert_not_contains() { # name needle haystack
    case "$3" in
        *"$2"*) fail "$1" "expected [$3] not to contain [$2]" ;;
        *) pass "$1" ;;
    esac
}

assert_contains() { # name needle haystack
    case "$3" in
        *"$2"*) pass "$1" ;;
        *) fail "$1" "expected [$3] to contain [$2]" ;;
    esac
}

# map_config_to_reinstall <config.json> -> capture (argv_line, env_block)
adapter_argv() { map_config_to_reinstall "$1" | sed -n '1p'; }
adapter_env()  { map_config_to_reinstall "$1" | sed '1d'; }

type map_config_to_reinstall >/dev/null 2>&1
assert_return_ok "adapter defines map_config_to_reinstall" "$?"

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

tmpdir=$(mktemp -d) || exit 1

f_linux_debian="$tmpdir/linux-debian.json"
f_ubuntu_minimal="$tmpdir/ubuntu-minimal.json"
f_arch="$tmpdir/arch.json"
f_windows="$tmpdir/windows.json"
f_dd="$tmpdir/dd.json"
f_unsupported="$tmpdir/unsupported.json"
f_creds="$tmpdir/creds.json"
f_proxy="$tmpdir/proxy.json"

cat > "$f_linux_debian" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"debian","version":"12","extra":{}},"network":{"mode":"dhcp"}}
EOF

cat > "$f_ubuntu_minimal" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"ubuntu","version":"24.04-minimal","extra":{}},"network":{"mode":"dhcp"}}
EOF

cat > "$f_arch" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"arch","version":"latest","extra":{}},"network":{"mode":"dhcp"}}
EOF

cat > "$f_windows" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"windows","distro":"windows","version":"any","extra":{"imageName":"Windows 11 Pro","lang":"en-us"}},"credentials":{"password":"Passw0rd!"},"network":{"mode":"dhcp"}}
EOF

cat > "$f_dd" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"dd","distro":"dd","version":"any","extra":{"img":"https://example.com/alpine.raw"}},"network":{"mode":"dhcp"}}
EOF

cat > "$f_unsupported" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"nixos","version":"24.05","extra":{}},"network":{"mode":"dhcp"}}
EOF

cat > "$f_creds" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"debian","version":"12","extra":{}},"credentials":{"username":"operator","password":"s3cr3t","sshKey":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample","sshPort":2222},"access":{"webPort":5666,"frpcConfig":"/etc/frpc.ini"},"network":{"mode":"dhcp"}}
EOF

cat > "$f_proxy" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"linux","distro":"debian","version":"12","extra":{}},"network":{"mode":"dhcp"},"proxy":{"http":"http://proxy.example:8080","https":"http://proxy.example:8080","all":"socks5://proxy.example:1080","noProxy":["localhost","127.0.0.1"],"githubProxy":"https://ghproxy.example.com"}}
EOF

# ---------------------------------------------------------------------------
# 1. argv mapping (linux / windows / dd)
# ---------------------------------------------------------------------------

# map_config_to_reinstall must return 0 on the success path even when no proxy
# is configured (proxy_exports' trailing empty `[ -n ... ] && printf` would
# otherwise leak a non-zero status). Assert it directly, not through a pipeline.
map_config_to_reinstall "$f_linux_debian" > "$tmpdir/map.out" 2>/dev/null; st=$?
assert_return_ok "map(debian 12) returns 0" "$st"
argv=$(sed -n '1p' "$tmpdir/map.out")
assert_eq "map(debian 12) argv" "debian 12" "$argv"

argv=$(adapter_argv "$f_ubuntu_minimal")
assert_eq "map(ubuntu 24.04-minimal) argv" "ubuntu 24.04 --minimal" "$argv"

argv=$(adapter_argv "$f_arch")
assert_eq "map(arch) argv" "arch" "$argv"

argv=$(adapter_argv "$f_windows")
assert_eq "map(windows) argv" "windows --image-name 'Windows 11 Pro' --lang en-us --password 'Passw0rd!'" "$argv"

# Credentials fix-ups for configs the menu would not write (hand-edited/older):
#  - windows: ssh key dropped (with a warning); no password -> refused
#  - both password and key: key kept, password dropped (with a warning)
f_win_key="$tmpdir/win-key.json"
sed 's/"credentials":{"password":"Passw0rd!"}/"credentials":{"password":"Passw0rd!","sshKey":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample"}/' "$f_windows" > "$f_win_key"
argv=$(map_config_to_reinstall "$f_win_key" 2>"$tmpdir/win-key.err" | sed -n 1p)
assert_eq "windows: ssh key dropped, password kept" "windows --image-name 'Windows 11 Pro' --lang en-us --password 'Passw0rd!'" "$argv"
assert_contains "windows: ssh key drop is warned" "windows does not support ssh keys" "$(cat "$tmpdir/win-key.err")"
f_win_nopw="$tmpdir/win-nopw.json"
sed 's/,"credentials":{"password":"Passw0rd!"}//' "$f_windows" > "$f_win_nopw"
map_config_to_reinstall "$f_win_nopw" >"$tmpdir/win-nopw.out" 2>"$tmpdir/win-nopw.err"
assert_return_fail "windows without a password refused" "$?"
assert_eq "windows without a password emits nothing" "" "$(cat "$tmpdir/win-nopw.out")"
assert_contains "windows without a password explains why" "windows requires a password" "$(cat "$tmpdir/win-nopw.err")"
map_config_to_reinstall "$f_creds" >/dev/null 2>"$tmpdir/both.err"
assert_contains "both password and key: warning logged" "accepts only one, using sshKey" "$(cat "$tmpdir/both.err")"

argv=$(adapter_argv "$f_dd")
assert_eq "map(dd) argv" "dd --img https://example.com/alpine.raw" "$argv"

# Package mirror: --mirror <host>, and the host joins no_proxy (it is a LAN
# cache, reached directly). A non-hostname is dropped with a warning.
f_mirror="$tmpdir/mirror.json"
sed 's/}$/,"mirror":"mirror.example.org"}/' "$f_proxy" > "$f_mirror"
assert_eq "map(mirror) argv" "debian 12 --mirror mirror.example.org" "$(adapter_argv "$f_mirror")"
assert_contains "map(mirror) host joins no_proxy" "no_proxy=localhost,127.0.0.1,mirror.example.org" "$(adapter_env "$f_mirror")"
f_mirror_bad="$tmpdir/mirror-bad.json"
sed 's/}$/,"mirror":"http:\/\/m.example.org:8080"}/' "$f_linux_debian" > "$f_mirror_bad"
argv=$(map_config_to_reinstall "$f_mirror_bad" 2>"$tmpdir/mirror-bad.err" | sed -n 1p)
assert_eq "map(bad mirror) dropped" "debian 12" "$argv"
assert_contains "map(bad mirror) warned" "is not a bare hostname" "$(cat "$tmpdir/mirror-bad.err")"

# With a mirror, the BSD images come from it (same layout as BSD_MIRROR).
f_bsd_mirror="$tmpdir/bsd-mirror.json"
printf '%s\n' '{"targetDisk":{"id":"/dev/vda","model":"","serial":"","size":"16G"},"os":{"category":"bsd","distro":"freebsd","version":"15.1-zfs","extra":{}},"credentials":{"sshKey":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample"},"network":{"mode":"dhcp"},"mirror":"mirror.example.org"}' > "$f_bsd_mirror"
assert_eq "map(bsd + mirror) image from the mirror" \
    "dd --img https://mirror.example.org/freebsd/releases/VM-IMAGES/15.1-RELEASE/amd64/Latest/FreeBSD-15.1-RELEASE-amd64-zfs.raw.xz --ssh-key 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample' --mirror mirror.example.org" \
    "$(adapter_argv "$f_bsd_mirror")"
sed 's/"distro":"freebsd","version":"15.1-zfs"/"distro":"openbsd","version":"8.0-installer"/' "$f_bsd_mirror" > "$tmpdir/obsd-mirror.json"
assert_contains "map(openbsd + mirror) image from the mirror" \
    "--img https://mirror.example.org/OpenBSD/8.0/amd64/miniroot80.img" "$(adapter_argv "$tmpdir/obsd-mirror.json")"
sed 's/,"mirror":"mirror.example.org"//' "$f_bsd_mirror" > "$tmpdir/bsd-nomirror.json"
assert_contains "map(bsd, no mirror) keeps the official host" \
    "--img https://download.freebsd.org/" "$(adapter_argv "$tmpdir/bsd-nomirror.json")"

# ---------------------------------------------------------------------------
# 2. unsupported OS
# ---------------------------------------------------------------------------

unsupported_out=$(map_config_to_reinstall "$f_unsupported" 2>"$tmpdir/unsupported.err"); st=$?
assert_return_fail "unsupported OS returns non-zero" "$st"
assert_eq "unsupported OS emits no argv" "" "$unsupported_out"
assert_contains "unsupported OS reports selection" "unsupported" "$(cat "$tmpdir/unsupported.err")"

# ---------------------------------------------------------------------------
# 3. credentials / access flags
# ---------------------------------------------------------------------------

argv=$(adapter_argv "$f_creds")
assert_eq "credentials/access argv" \
    "debian 12 --username operator --ssh-key 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample' --ssh-port 2222 --web-port 5666 --frpc-config /etc/frpc.ini" \
    "$argv"

# ---------------------------------------------------------------------------
# 4. proxy env block
# ---------------------------------------------------------------------------

proxy_env_expected=$(proxy_exports \
    "http://proxy.example:8080" "http://proxy.example:8080" \
    "socks5://proxy.example:1080" "https://ghproxy.example.com" \
    "localhost" "127.0.0.1")

argv=$(adapter_argv "$f_proxy")
assert_eq "map(proxy) argv" "debian 12" "$argv"

proxy_env_actual=$(adapter_env "$f_proxy")
assert_eq "proxy env block matches proxy.sh output" "$proxy_env_expected" "$proxy_env_actual"

# ---------------------------------------------------------------------------
# 5. proxy-env patch
# ---------------------------------------------------------------------------

if [ ! -f "$PATCH_FILE" ]; then
    fail "patch file exists" "missing $PATCH_FILE"
elif [ ! -f "$PATCH_TARGET" ]; then
    fail "patch target exists" "missing $PATCH_TARGET"
else
    patch_tmp=$(mktemp -d)
    mkdir -p "$patch_tmp/reinstall"
    cp "$PATCH_TARGET" "$patch_tmp/reinstall/reinstall.sh"

    # (a) applies cleanly (dry-run) to the pinned reinstall.sh
    patch -d "$patch_tmp" -p1 --dry-run < "$PATCH_FILE" >/dev/null 2>&1
    assert_return_ok "proxy-env.patch applies cleanly (dry-run)" "$?"

    # (b) real apply succeeds
    patch -d "$patch_tmp" -p1 < "$PATCH_FILE" >/dev/null 2>&1
    assert_return_ok "proxy-env.patch applies" "$?"

    # (c) the injected init hook now exports the five proxy vars, after
    #     MAC_ADDRESS=1 and before `return`
    hook=$(awk '/MAC_ADDRESS=1/{f=1} f{print} f && /return/{exit}' \
        "$patch_tmp/reinstall/reinstall.sh")
    for var in http_proxy https_proxy all_proxy no_proxy github_proxy; do
        if printf '%s\n' "$hook" | grep -qF "export $var=\$$var"; then
            pass "init hook exports $var"
        else
            fail "init hook exports $var" "missing export $var in init hook"
        fi
    done
    assert_contains "init hook keeps MAC_ADDRESS=1" "MAC_ADDRESS=1" "$hook"

    # (d) the patch changes exactly its own +/- lines, nothing else
    diff "$PATCH_TARGET" "$patch_tmp/reinstall/reinstall.sh" > "$patch_tmp/patch.diff" 2>&1 || true
    added=$(grep -c '^>' "$patch_tmp/patch.diff" || true)
    removed=$(grep -c '^<' "$patch_tmp/patch.diff" || true)
    expected_added=$(grep -c '^+\([^+]\|$\)' "$PATCH_FILE" || true)
    expected_removed=$(grep -c '^-\([^-]\|$\)' "$PATCH_FILE" || true)
    assert_eq "patch adds exactly its + lines" "$expected_added" "$added"
    assert_eq "patch removes exactly its - lines" "$expected_removed" "$removed"

    # (d2) confhome is pinned to reinstall/VERSION. reinstall.sh downloads
    #     trans.sh, initrd-network.sh and its helper files from $confhome (or
    #     $confhome_cn in China) at run time and aborts when trans.sh lacks its
    #     SCRIPT_VERSION, so an unpinned `main` breaks every built image on the
    #     next upstream change. A reinstall bump must update this pin too.
    _ver=$(tr -d '[:space:]' < "$REPO_ROOT/reinstall/VERSION")
    assert_eq "confhome pinned to reinstall/VERSION" \
        "confhome=https://raw.githubusercontent.com/bin456789/reinstall/$_ver" \
        "$(grep '^confhome=' "$patch_tmp/reinstall/reinstall.sh")"
    assert_eq "confhome_cn pinned to reinstall/VERSION" \
        "confhome_cn=https://cnb.cool/bin456789/reinstall/-/git/raw/$_ver" \
        "$(grep '^confhome_cn=' "$patch_tmp/reinstall/reinstall.sh")"
    assert_contains "Alpine boot files follow --mirror" \
        '[ -n "$mirror_custom" ] && boot_mirror=http://$cn_mirror/alpine/v$releasever' \
        "$(cat "$patch_tmp/reinstall/reinstall.sh")"

    # (e) trans.sh runs as an OpenRC local.d script (clean environment): the
    #     patch saves the proxy to profile.d and sources it in trans.start, and
    #     keeps cache.nixos.org as a fallback after the China nix mirror.
    patched_sh=$(cat "$patch_tmp/reinstall/reinstall.sh")
    assert_contains "proxy saved to profile.d for trans.start" \
        '>\$sysroot/etc/profile.d/netinstall-proxy.sh' "$patched_sh"
    assert_contains "trans.start sources the proxy first" \
        "sed -i -e '1a . /etc/profile.d/netinstall-proxy.sh'" "$patched_sh"
    assert_contains "trans.start installs GNU wget when a proxy is set" \
        "|| apk add -q wget || true" "$patched_sh"
    assert_contains "proxy profile puts /usr/bin before busybox /bin" \
        "'export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'" "$patched_sh"
    assert_contains "nix keeps cache.nixos.org as fallback" \
        'substituters = $mirror/store https://cache.nixos.org' "$patched_sh"
    assert_contains "nix daemon gets the proxy via conf.d" \
        '>>/etc/conf.d/nix-daemon' "$patched_sh"
    # (f) BSD disk images: bzip2 (OPNsense .img.bz2) and MBR EFI partitions
    #     (OpenBSD) are accepted by reinstall.sh's dd mode.
    assert_contains "dd accepts raw.bzip2" "raw.zstd raw.bzip2 raw.tar.gzip" "$patched_sh"
    assert_contains "file_enhanced unpacks bzip2" "xz | gzip | zstd | bzip2)" "$patched_sh"
    assert_contains "trans.sh pipe_extract learns bzip2" \
        "s/^    xz | gzip | zstd)\$/    xz | gzip | zstd | bzip2)/" "$patched_sh"
    assert_contains "EFI check accepts an MBR 0xef partition" "echo \$mbr_types | grep -qw ef" "$patched_sh"

    # (g) dd + --cloud-data: FreeBSD seeds go to the config-drive partition as a
    #     FAT CIDATA filesystem; trans.sh's nocloud step stays the fallback.
    assert_contains "trans.sh seed step is hooked in" \
        's/^\([[:space:]]*\)modify_os_on_disk nocloud$/\1netinstall_seed_or_nocloud/' "$patched_sh"
    assert_contains "seed step finds the config-drive partition" '$2 == "config-drive"' "$patched_sh"
    assert_contains "seed step labels the filesystem CIDATA" "mkfs.vfat -n CIDATA" "$patched_sh"
    assert_contains "seed step moves the backup GPT" "sfdisk --relocate gpt-bak-std" "$patched_sh"

    # Run the injected function against stubs.
    fn_file="$patch_tmp/seedfn.sh"
    awk "/^netinstall_seed_or_nocloud\(\) \{/{f=1} f{print} f && /^\}/{exit}" "$patch_tmp/reinstall/reinstall.sh" > "$fn_file"
    # patch text lives inside a heredoc body; fall back to extracting from it
    if [ ! -s "$fn_file" ]; then
        awk "/^netinstall_seed_or_nocloud\(\) \{/{f=1} f{print} f && /^\}/{exit}" "$PATCH_FILE" | sed 's/^+//' > "$fn_file"
    fi
    assert_return_ok "seed step function extracted" "$([ -s "$fn_file" ]; echo $?)"
    run_seed() { # <lsblk output> -> calls on stdout
        bash -c '
            xda=vda; calls=""
            update_part() { echo update_part; }
            modify_os_on_disk() { echo "modify_os_on_disk $1"; }
            info() { :; }
            lsblk() { printf "%s\n" "$LSBLK_OUT"; }
            apk() { echo "apk $*"; }
            sfdisk() { echo "sfdisk $*"; }
            mkfs.vfat() { echo "mkfs.vfat $*"; }
            mkdir() { :; }
            mount() { echo "mount $*"; }
            umount() { echo "umount $*"; }
            cp() { echo "cp $*"; }
            sync() { :; }
            . "$1"
            netinstall_seed_or_nocloud
        ' bash "$fn_file"
    }
    LSBLK_OUT=$(printf 'vda\nvda1 bootfs\nvda4 config-drive\nvda5 rootfs\n'); export LSBLK_OUT
    calls=$(run_seed)
    assert_contains "seed: formats the config-drive partition" "mkfs.vfat -n CIDATA /dev/vda4" "$calls"
    assert_contains "seed: relocates the backup GPT first" "sfdisk --relocate gpt-bak-std /dev/vda" "$calls"
    assert_contains "seed: copies the cloud-data files" "cp /configs/cloud-data/* /seed/" "$calls"
    assert_not_contains "seed: no nocloud fallback for a config-drive image" "modify_os_on_disk" "$calls"
    LSBLK_OUT=$(printf 'vda\nvda1 \nvda2 root\n'); export LSBLK_OUT
    calls=$(run_seed)
    assert_contains "seed: other images fall back to nocloud" "modify_os_on_disk nocloud" "$calls"
    assert_not_contains "seed: other images are not reformatted" "mkfs.vfat" "$calls"
    unset LSBLK_OUT

    rm -rf "$patch_tmp"
fi


# ---------------------------------------------------------------------------
# 6. First-boot seed (OPNsense on a FreeBSD cloud image)
# ---------------------------------------------------------------------------
ADAPTER_SEED_DIR="$REPO_ROOT/stage0/payload/etc/netinstall/seeds"
ADAPTER_SEED_OUT="$tmpdir/seed"
export ADAPTER_SEED_DIR ADAPTER_SEED_OUT

f_opn="$tmpdir/opnsense.json"
cat > "$f_opn" <<'EOF'
{"targetDisk":{"id":"/dev/disk/by-id/ata-TEST_1","model":"TestDisk","serial":"SN1","size":"1000"},"os":{"category":"bsd","distro":"opnsense","version":"26.7","extra":{}},"credentials":{"password":"pw"},"network":{"mode":"dhcp"},"proxy":{"http":"http://172.16.1.1:8118","https":"http://172.16.1.1:8118","noProxy":[".cn","10.0.0.0/8"]}}
EOF
map_config_to_reinstall "$f_opn" > "$tmpdir/opn.out" 2>"$tmpdir/opn.err"; st=$?
assert_return_ok "map(opnsense 26.7) returns 0" "$st"
argv=$(sed -n '1p' "$tmpdir/opn.out")
assert_contains "opnsense uses the FreeBSD cloud-init image" "BASIC-CLOUDINIT-ufs.raw.xz --cloud-data " "$argv"
seed_dir=$(printf '%s\n' "$argv" | sed -n 's/.*--cloud-data \([^ ]*\).*/\1/p')
assert_contains "seed dir is created under ADAPTER_SEED_OUT" "$tmpdir/seed." "$seed_dir"
assert_eq "seed has user-data and meta-data" "meta-data user-data" "$(ls "$seed_dir" | tr '\n' ' ' | sed 's/ $//')"
# user-data is #cloud-config: it switches off firstboot_pkg_upgrade and
# writes + runs the conversion script, which is embedded base64.
cc=$(cat "$seed_dir/user-data")
seed_script() { sed -n 's/^    content: "\([A-Za-z0-9+/=]*\)"$/\1/p' "$1/user-data" | base64 -d; }
assert_eq "seed user-data is #cloud-config" "#cloud-config" "$(sed -n 1p "$seed_dir/user-data")"
assert_contains "seed turns off the FreeBSD-base first-boot upgrade" \
    'path: /etc/rc.conf.d/firstboot_pkg_upgrade
    content: "firstboot_pkg_upgrade_enable=\"NO\"\n"' "$cc"
assert_contains "seed writes the conversion script executable" \
    'path: /root/netinstall-opnsense.sh
    permissions: "0755"
    encoding: b64' "$cc"
assert_contains "seed runs the conversion script via runcmd" 'runcmd:
  - /root/netinstall-opnsense.sh' "$cc"
assert_not_contains "no base64 placeholder is left" "@CONVERT_B64@" "$cc"
seed_script "$seed_dir" > "$tmpdir/convert.sh"
ud=$(cat "$tmpdir/convert.sh")
assert_eq "embedded script starts with a shebang" "#!/bin/sh" "$(sed -n 1p "$tmpdir/convert.sh")"
assert_contains "embedded script adds /usr/local/sbin to PATH (opnsense-update)" "PATH=\$PATH:/usr/local/sbin" "$ud"
assert_contains "seed release substituted" "OPNsense 26.7" "$ud"
assert_contains "seed core URL uses the release" "core/archive/stable/26.7.tar.gz" "$ud"
assert_contains "seed bootstrap runs with the release" "sh /tmp/opnsense-bootstrap.sh -r 26.7 -y" "$ud"
assert_contains "seed package site on the bootstrap make line" "CORE_PACKAGESITE=https://pkg.opnsense.org CORE_ABI=" "$ud"
assert_contains "seed exports the proxy" "export HTTP_PROXY=http://172.16.1.1:8118 http_proxy=http://172.16.1.1:8118 HTTPS_PROXY=http://172.16.1.1:8118 https_proxy=http://172.16.1.1:8118 NO_PROXY=.cn,10.0.0.0/8 no_proxy=.cn,10.0.0.0/8" "$ud"
assert_contains "seed announces the reboot on the serial console" "netinstall-opnsense: OPNsense installed; rebooting into it" "$ud"
assert_not_contains "no placeholder is left in user-data" "@OPNSENSE" "$ud"
assert_not_contains "no package-site placeholder is left" "@PACKAGESITE@" "$ud"
assert_not_contains "no proxy placeholder is left" "@PROXY_ENV@" "$ud"
sh -n "$tmpdir/convert.sh"
assert_return_ok "embedded conversion script is valid sh" "$?"
assert_contains "meta-data names the instance" "instance-id: netinstall-opnsense-26.7" "$(cat "$seed_dir/meta-data")"
assert_contains "the bootstrap hard-fails on a bad core download" "|| exit 1" "$ud"

# Mirror (BSD_MIRROR rewrites the token) and no proxy.
f_opn2="$tmpdir/opnsense2.json"
sed 's/,"proxy":{[^}]*}//' "$f_opn" > "$f_opn2"
ADAPTER_OS_CATALOG="$tmpdir/mirror-catalog.json"
sed 's#https://pkg.opnsense.org/#https://mirror.example.cn/opnsense/#g' "$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json" > "$ADAPTER_OS_CATALOG"
export ADAPTER_OS_CATALOG
argv=$(adapter_argv "$f_opn2")
seed_dir=$(printf '%s\n' "$argv" | sed -n 's/.*--cloud-data \([^ ]*\).*/\1/p')
ud=$(seed_script "$seed_dir")
assert_contains "mirror package site reaches the bootstrap" "CORE_PACKAGESITE=https://mirror.example.cn/opnsense CORE_ABI=" "$ud"
assert_contains "no proxy configured leaves a no-op line" ": no proxy configured" "$ud"
ADAPTER_OS_CATALOG="$REPO_ROOT/stage0/payload/etc/netinstall/os-catalog.json"
export ADAPTER_OS_CATALOG

# The menu's mirror does the same at run time, image and package site both.
f_opn3="$tmpdir/opnsense3.json"
sed 's/}$/,"mirror":"mirror.example.org"}/' "$f_opn2" > "$f_opn3"
argv=$(adapter_argv "$f_opn3")
assert_contains "config mirror serves the opnsense base image" \
    "--img https://mirror.example.org/freebsd/releases/VM-IMAGES/" "$argv"
seed_dir=$(printf '%s\n' "$argv" | sed -n 's/.*--cloud-data \([^ ]*\).*/\1/p')
ud=$(seed_script "$seed_dir")
assert_contains "config mirror package site reaches the bootstrap" "CORE_PACKAGESITE=https://mirror.example.org/opnsense CORE_ABI=" "$ud"

# A missing template fails the mapping (no argv).
out=$(ADAPTER_SEED_DIR="$tmpdir/none" map_config_to_reinstall "$f_opn" 2>/dev/null); st=$?
assert_return_fail "missing seed template fails" "$st"
rm -rf "$tmpdir"/seed.*


rm -rf "$tmpdir"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
