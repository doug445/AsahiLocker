#!/bin/bash
#
# AsahiLocker — in-place LUKS2 encryption for Fedora Asahi Remix on Apple Silicon
# https://github.com/doug445/AsahiLocker
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# ============================================================================
# deploy-checks-test.sh — what luks-deploy.sh decides by itself, checked
# WITHOUT root and without a device:
#
#   1. kdf_default_profile: the KDF profile the menu and --defaults offer.
#      moderate on any Mac with 8 GB of RAM (under 12 GiB reported),
#      aggressive on every other Mac and when the memory cannot be read.
#   2. swap_plain_entries: which swaps the encryption would NOT cover. zram,
#      a mapper that crypttab lists and a swap file on the root filesystem
#      are covered; a swap partition, a swap file on /boot and a mapper that
#      crypttab does not list are reported. *.swap units count as well as the
#      fstab, and a commented-out line does not count.
#   3. typed_confirm: every typed gate word is lower case. The word in
#      capitals means Caps Lock is on: it is answered with a warning and the
#      question is asked again (at most five times); any other answer, Enter
#      alone or closed input is a no.
#   4. The USB-C drivers in the initramfs: the 99-luks.conf the deploy writes,
#      read the way dracut reads it, pins dm-crypt and all four (dwc3-apple,
#      reset-apple-cio, thunderbolt_apple, sn201202x); the RAM rescue and
#      post-encryption-setup.sh use the same four. Since kernel 7.2 a USB
#      keyboard on a USB-C port is dead at the passphrase prompt without them.
#   5. The unlock arguments on a kernel command line: the root's are added or
#      put right, a second container's rd.luks arguments stay (up to 4.2.2 a
#      re-run took them off every entry), and a line that is right already is
#      not rewritten. The gate's two questions, "is a word missing" and "was
#      another container's word lost", are asked of the same lines.
#   6. root_name_ok: a configuration-only run stops when the boot entries open
#      the chosen partition under another name than it would write.
#   7. boot_room and room_ok: whether /boot, the root and the directory of the
#      script have room for what is written once the root is encrypted. Up to
#      4.2.2 a /boot that was nearly full only came out after the encryption.
#   8. ensure_unmounted: a mount point with a space in its name, which findmnt
#      writes as \x20, is unmounted all the same.
#   9. grub2-mkconfig is told to leave the boot entries alone, by the deploy and
#      by ram-rescue.sh. Up to 4.2.2 it put the arguments of /etc/default/grub
#      in the place of those in the entries, where grubby writes.
#  10. luks-tune.sh shows a custom amount of memory as it is, not rounded.
#  11. post-encryption-setup.sh adds its snapper configs to those registered
#      already, and takes none off.
#
# The functions are the shipped code, pulled out of bin/luks-deploy.sh.
# Run as an ordinary user:  bash tests/deploy-checks-test.sh
# ============================================================================
# shellcheck disable=SC2034  # many variables here are read by the extracted code
set -uo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)/bin/luks-deploy.sh"
[ -r "$SRC" ] || { echo "cannot read $SRC"; exit 1; }
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/asahilocker-deploy-checks.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# Read by the extracted kdf_default_profile(); assigned outside the function
# body in the script, so it is set here the same way.
eval "$(grep -m1 '^KDF_SMALL_RAM_KIB=' "$SRC")"
eval "$(sed -n '/^kdf_default_profile() {/,/^}$/p' "$SRC")"
eval "$(sed -n '/^swap_plain_entries() {/,/^}$/p' "$SRC")"
eval "$(sed -n '/^typed_confirm() {/,/^}$/p' "$SRC")"
warn() { echo "WARN: $*" >&2; }
for f in luks_words luks_word_ours merge_luks_args bls_merge_luks_args \
         missing_luks_args lost_luks_args boot_luks_names root_name_ok; do
    eval "$(sed -n "/^$f() {/,/^}\$/p" "$SRC")"
done
eval "$(grep '^luks_words() {.*}$' "$SRC")"        # a one-liner
for f in kdf_default_profile swap_plain_entries typed_confirm luks_words luks_word_ours \
         merge_luks_args bls_merge_luks_args missing_luks_args lost_luks_args \
         boot_luks_names root_name_ok; do
    declare -F "$f" >/dev/null || { echo "could not extract $f() from $SRC"; exit 1; }
done

echo "== 1. the default KDF profile =="
meminfo() { printf 'MemTotal:       %s kB\nMemFree:        1000 kB\n' "$1" > "$WORK/meminfo"; }
expect_profile() {      # expect_profile <want> <what this is>
    local got
    got=$(kdf_default_profile "$WORK/meminfo")
    if [ "$got" = "$1" ]; then pass "$2: $got"; else fail "$2: got '$got', want '$1'"; fi
}
# MemTotal as an 8 GB Asahi Mac reports it (some RAM is reserved), then 16 GB.
meminfo 7863296;   expect_profile moderate   "8 GB (any chip: M1, M2, M3 base models)"
meminfo 12582911;  expect_profile moderate   "just under 12 GiB"
meminfo 12582912;  expect_profile aggressive "12 GiB"
meminfo 16039936;  expect_profile aggressive "16 GB"
meminfo 33554432;  expect_profile aggressive "32 GB"
printf 'garbage\n' > "$WORK/meminfo"; expect_profile aggressive "unreadable meminfo"
got=$(kdf_default_profile "$WORK/no-such-meminfo")
if [ "$got" = aggressive ]; then pass "no meminfo at all: aggressive"
else fail "no meminfo at all: got '$got', want aggressive"; fi

echo "== 2. swap the encryption would not cover =="
ROOT_UUID=89cb3d63-1111-4222-8333-444455556666
BOOT_UUID=725fee20-48b3-48c2-ba73-5c165384aa8c
UNITS="$WORK/units"; mkdir -p "$UNITS"
# The fstab of a stock Fedora Asahi Remix install, plus whatever a case adds.
fstab() {
    {
        echo "UUID=$ROOT_UUID / btrfs subvol=root,compress=zstd:1 0 0"
        echo "UUID=$BOOT_UUID /boot ext4 defaults 0 0"
        echo "UUID=2FA7-65AB /boot/efi vfat defaults,umask=0077,shortname=winnt 0 0"
        echo "UUID=$ROOT_UUID /home btrfs subvol=home,compress=zstd:1 0 0"
        printf '%s\n' "$@"
    } > "$WORK/fstab"
}
crypttab() { printf '%s\n' "$@" > "$WORK/crypttab"; }
check_swap() {          # check_swap clean|<text the report must contain> <what>
    local out
    out=$(swap_plain_entries "$WORK/fstab" "$WORK/crypttab" "$ROOT_UUID" "$UNITS")
    if [ "$1" = clean ]; then
        if [ -z "$out" ]; then pass "$2: nothing reported"; else fail "$2: reported '$out'"; fi
    elif grep -qF -- "$1" <<< "$out"; then
        pass "$2: reported"
    else
        fail "$2: wanted '$1' in the report, got '${out:-nothing}'"
    fi
}
crypttab "# no entries"
fstab;                                                          check_swap clean "stock install, no swap line"
fstab "/dev/zram0 none swap defaults 0 0";                      check_swap clean "zram in the fstab"
fstab "#UUID=0ff1ce00-aaaa-4bbb-8ccc-ddddeeeeffff none swap defaults 0 0"
check_swap clean "a commented-out swap partition"
fstab "UUID=0ff1ce00-aaaa-4bbb-8ccc-ddddeeeeffff none swap defaults 0 0"
check_swap "a swap partition" "swap partition by UUID"
fstab "PARTUUID=0ff1ce00-aaaa-4bbb-8ccc-ddddeeeeffff none swap sw 0 0"
check_swap "a swap partition" "swap partition by PARTUUID"
fstab "/dev/nvme0n1p7 none swap defaults 0 0";                  check_swap "a swap partition" "swap partition by device name"
fstab "/var/swap/swapfile none swap defaults 0 0";              check_swap clean "swap file on the root filesystem"
fstab "/home/swapfile none swap defaults 0 0";                  check_swap clean "swap file in /home (same btrfs)"
fstab "/boot/swapfile none swap defaults 0 0";                  check_swap "on UUID=$BOOT_UUID" "swap file on /boot (plain ext4)"
fstab "/bootx/swapfile none swap defaults 0 0";                 check_swap clean "swap file in /bootx is on root, not /boot"
fstab "/dev/mapper/cryptswap none swap defaults 0 0"
check_swap "crypttab does not list" "mapper that crypttab does not list"
crypttab "cryptswap PARTUUID=0ff1ce00-aaaa-4bbb-8ccc-ddddeeeeffff /dev/urandom swap,cipher=aes-xts-plain64,size=512"
check_swap clean "random-key encrypted swap listed in crypttab"
# A config-only re-run: the fstab already names the mapper for root.
crypttab "fedora_crypt UUID=11111111-2222-4333-8444-555566667777 none luks,discard"
printf '%s\n' "/dev/mapper/fedora_crypt / btrfs subvol=root 0 0" "/swapfile none swap defaults 0 0" > "$WORK/fstab"
check_swap clean "swap file on an already-encrypted root"
crypttab "# no entries"
fstab
printf '[Swap]\nWhat=/dev/disk/by-partuuid/0ff1ce00-aaaa-4bbb-8ccc-ddddeeeeffff\n' > "$UNITS/dev-disk-by\\x2dpartuuid-0ff1ce00.swap"
check_swap "a swap partition" "swap partition in a systemd .swap unit"
rm -f "$UNITS"/*.swap
got=$(swap_plain_entries "$WORK/no-such-fstab" "$WORK/no-such-crypttab" "$ROOT_UUID")
if [ -z "$got" ]; then pass "no fstab at all: nothing reported, no error"
else fail "no fstab at all: reported '$got'"; fi

echo "== 3. typed confirmations are lower case =="
confirm() {             # confirm <want: 0|1> <what> <input, printf-style>
    local rc warned
    warned=$(printf "$3" | typed_confirm encrypt "" 2>&1 >/dev/null); rc=$?
    if [ "$rc" -eq "$1" ]; then pass "$2 (exit $rc)"; else fail "$2: exit $rc, wanted $1"; fi
    LAST_WARNING=$warned
}
confirm 0 "encrypt"                                   'encrypt\n'
confirm 0 "ENCRYPT, then encrypt: asked again"        'ENCRYPT\nencrypt\n'
if grep -q "Caps Lock is on" <<< "$LAST_WARNING"; then pass "capitals are answered with the Caps Lock warning"
else fail "no Caps Lock warning for capitals: '$LAST_WARNING'"; fi
confirm 1 "ENCRYPT, then the input ends"              'ENCRYPT\n'
confirm 1 "a different word"                          'yes\n'
confirm 1 "Enter alone"                               '\n'
confirm 1 "input already closed"                      ''
confirm 1 "capitals for ever stop after five"         'ENCRYPT\nENCRYPT\nENCRYPT\nENCRYPT\nENCRYPT\nENCRYPT\nencrypt\n'

echo "== 4. the USB-C drivers reach the initramfs (USB keyboard at the prompt) =="
USBC="dwc3_apple reset_apple_cio thunderbolt_apple sn201202x"
BIN=$(dirname "$SRC")
# The heredoc the deploy writes to /etc/dracut.conf.d/99-luks.conf, sourced as
# dracut sources it.
sed -n "/^cat > \/mnt\/etc\/dracut.conf.d\/99-luks.conf <<'DRACUT_CONF'/,/^DRACUT_CONF\$/p" "$SRC" \
    | sed '1d;$d' > "$WORK/99-luks.conf"
if [ -s "$WORK/99-luks.conf" ]; then
    drv=$(add_drivers=''; . "$WORK/99-luks.conf"; echo "$add_drivers" | tr '-' '_')
    for m in dm_crypt $USBC; do
        if grep -qw -- "$m" <<< "$drv"; then pass "99-luks.conf pins $m"
        else fail "99-luks.conf does not pin $m (add_drivers='$drv')"; fi
    done
else
    fail "could not extract the 99-luks.conf heredoc from $SRC"
fi
for f in ram-rescue.sh post-encryption-setup.sh; do
    if grep -qx "USBC_DRIVERS=\"$USBC\"" "$BIN/$f"; then
        pass "$f uses the same four USB-C drivers"
    else
        fail "$f: USBC_DRIVERS is not \"$USBC\""
    fi
done
if grep -qF -- '--add-drivers "$usbc"' "$BIN/ram-rescue.sh" \
   && grep -qF 'mods+=("$m")' "$BIN/ram-rescue.sh"; then
    pass "the RAM rescue builds them in and checks the image for them"
else
    fail "the RAM rescue no longer builds in or checks for the USB-C drivers"
fi

echo "== 5. the unlock arguments on a kernel command line =="
R=b6aa6395-1111-4222-8333-444455556666          # the root's container
D=0019e797-1111-4222-8333-444455556666          # another one, opened at boot
ROOT_ARGS="rd.luks.uuid=$R rd.luks.name=$R=fedora_crypt"
DATA_ARGS="rd.luks.uuid=$D rd.luks.name=$D=data_crypt"
LUKS_BOOT_ARGS="$ROOT_ARGS"                     # read by the extracted functions
same() {                # same <what> <want> <got>
    if [ "$3" = "$2" ]; then pass "$1"; else fail "$1: got '$3', wanted '$2'"; fi
}
same "a line without any: added at the end" \
    "root=UUID=x ro rootflags=subvol=root $ROOT_ARGS" "$(merge_luks_args 'root=UUID=x ro rootflags=subvol=root')"
same "another container's arguments stay where they are" \
    "root=UUID=x $DATA_ARGS ro $ROOT_ARGS" "$(merge_luks_args "root=UUID=x $DATA_ARGS ro")"
same "an old mapper name for the root is replaced" \
    "ro $DATA_ARGS $ROOT_ARGS" "$(merge_luks_args "ro rd.luks.uuid=$R rd.luks.name=$R=old_name $DATA_ARGS")"
same "rd.luks.uuid=luks-<uuid>, another spelling of the root's, is replaced" \
    "ro $ROOT_ARGS" "$(merge_luks_args "rd.luks.uuid=luks-$R ro")"
same "a line that is right already is untouched, spacing and all" \
    "ro  $ROOT_ARGS   $DATA_ARGS" "$(merge_luks_args "ro  $ROOT_ARGS   $DATA_ARGS")"
LUKS_BOOT_ARGS="$ROOT_ARGS $DATA_ARGS"
same "a root in two containers gets the arguments of both" \
    "ro $ROOT_ARGS $DATA_ARGS" "$(merge_luks_args "ro $ROOT_ARGS")"
same "missing_luks_args names what a line lacks" "$(printf '%s\n' $DATA_ARGS)" "$(missing_luks_args "ro $ROOT_ARGS")"
same "missing_luks_args is silent when all are there, quotes around them or not" "" \
    "$(missing_luks_args "GRUB_CMDLINE_LINUX_DEFAULT=\"$ROOT_ARGS $DATA_ARGS\"")"
LUKS_BOOT_ARGS="$ROOT_ARGS"
same "lost_luks_args names another container's words that are gone" "$(printf '%s\n' $DATA_ARGS | sort)" \
    "$(lost_luks_args "ro $ROOT_ARGS $DATA_ARGS" "ro $ROOT_ARGS")"
same "lost_luks_args says nothing about the root's own" "" \
    "$(lost_luks_args "rd.luks.uuid=$R rd.luks.name=$R=old_name" "ro $ROOT_ARGS")"

bls() { printf 'title test\nversion 7.3.4\nlinux /vmlinuz-7.3.4\n%sgrub_class fedora\n' "$1" > "$WORK/test.conf"; }
bls "options root=UUID=x ro $DATA_ARGS"$'\n'; chmod 0600 "$WORK/test.conf"
bls_merge_luks_args "$WORK/test.conf"; rc=$?
same "a boot entry: only its options line changes" \
    "title test|version 7.3.4|linux /vmlinuz-7.3.4|options root=UUID=x ro $DATA_ARGS $ROOT_ARGS|grub_class fedora|" \
    "$(tr '\n' '|' < "$WORK/test.conf")"
same "  ... it keeps its mode, and no temporary file is left" "0 600 1" \
    "$rc $(stat -c %a "$WORK/test.conf") $(find "$WORK" -name 'test.conf*' | wc -l)"
before=$(stat -c %i "$WORK/test.conf"); bls_merge_luks_args "$WORK/test.conf"
same "  ... a second pass does not touch it" "$before" "$(stat -c %i "$WORK/test.conf")"
bls ""
if bls_merge_luks_args "$WORK/test.conf"; then fail "an entry without an options line was accepted"
else pass "an entry without an options line is reported"; fi

echo "== 6. the boot entries' name for the chosen root =="
# What the real ones would read from the disk.
blkid() {
    case "$*" in
        "-s UUID -o value /dev/root-part") echo "$R" ;;
        "-s UUID -o value /dev/data-part") echo "$D" ;;
        "-U $R") echo /dev/root-part ;;
        "-U $D") echo /dev/data-part ;;
        *) return 2 ;;
    esac
}
err() { echo "$*" >&2; }
# The script's own lines for the commands its messages give to type, run with
# nothing but the program named here on the PATH, and with or without the file
# that marks an initrd.
typed_as() {            # typed_as <the one program there is> <marker: file or not>
    local d; d=$(mktemp -d -p "$WORK"); install -m 0755 /dev/null "$d/$1"
    [ "$2" = no ] || : > "$d/initrd-release"
    PATH="$d"
    eval "${SELF_LINES//\/etc\/initrd-release/$d/initrd-release}"
    echo "${SUDO}something, $RUN_ME"
}
SELF_LINES=$(sed -n '/^SUDO="sudo "/,/RUN_ME=asahilocker/p' "$SRC")
if [ "$(typed_as sudo no)" = "sudo something, $0" ] && [ "$(typed_as asahilocker initrd)" = "something, asahilocker" ] \
   && [ "$(typed_as asahilocker no)" = "something, $0" ]; then
    pass "commands to type: with sudo; in the RAM rescue, which has none, without it, and by its launcher's name"
else
    fail "commands to type: '$(typed_as sudo no)'; in the RAM rescue: '$(typed_as asahilocker initrd)'; 'asahilocker' elsewhere: '$(typed_as asahilocker no)'"
fi
SUDO="sudo "; RUN_ME="$0"
TARGET_BOOT=/dev/null; LUKS_NAME=fedora_crypt
HINT_LUKS_NAMES="/dev/null $R fedora_crypt"$'\n'"/dev/null $D data_crypt"
named() {               # named <partition> <want: 0|1> <text of the message, or ""> <what>
    local out rc
    TARGET_ROOT=$1
    out=$(root_name_ok "--defaults" 2>&1); rc=$?
    if [ "$rc" -eq "$2" ] && grep -qF -- "$3" <<< "$out"; then pass "$4"
    else fail "$4: exit $rc, said '$out'"; fi
}
named /dev/root-part 0 "" "the root, under the name the entries use: go on"
named /dev/data-part 1 "choose /dev/root-part as ROOT" "another partition the entries open: stopped, and the root is named"
HINT_LUKS_NAMES="/dev/null $R cryptroot"
named /dev/root-part 1 "sudo LUKS_MAPPER_NAME=cryptroot $0 --defaults" "an install with its own mapper name: stopped, with the command to use"
HINT_LUKS_NAMES=""
named /dev/root-part 0 "" "entries that name no container yet: go on"
HINT_LUKS_NAMES="/dev/zero $R cryptroot"
named /dev/root-part 0 "" "another /boot's entries do not count"
unset -f blkid

echo
echo "--- room for what is written once the root is encrypted ---"
for fn in free_mb boot_room room_ok; do eval "$(sed -n "/^$fn() {/,/^}\$/p" "$SRC")"; done
eval "$(grep -m1 '^ROOT_NEED_MB=' "$SRC")"; eval "$(grep -m1 '^STATE_NEED_MB=' "$SRC")"
warn() { echo "WARN $*"; }
# blocks, free, available, block size, type: 976 MiB, 200 of them free, 151 to a user
B="$WORK/boot"; mkdir "$B"; STATFS="249856 51200 38656 4096 ext2/ext3"
stat() { if [ "$1" = -f ]; then echo "$STATFS"; else command stat "$@"; fi; }
image() { truncate -s "$2M" "$B/$1"; }
room() {                # room <want: "FREE NEED"> <what>
    local got; got=$(boot_room "$B")
    if [ "$got" = "$1" ]; then pass "$2"; else fail "$2: '$got', want '$1'"; fi
}
image initramfs-7.2.12.img 56; image initramfs-7.3.4.img 61
room "200 93" "two kernels: the header, the larger image, and growth for both"
image initramfs-0-rescue-0123.img 88; image initramfs-asahilocker-rescue.img 54
room "200 93" "rescue images are not built again: not counted"
image luks-header-backup.img 16
room "216 93" "an earlier header backup is replaced: its 16 MiB count as free"
rm -f "$B"/*; STATFS="249856 7680 0 4096 ext2/ext3"
room "30 24" "no image yet: the header alone"
STATFS="392192 30208 5406 16384 btrfs"
if [ "$(free_mb "$B")" = 84 ]; then pass "btrfs: what can be written counts, not its free metadata (472 MiB against 84)"
else fail "btrfs with 84 MiB available: '$(free_mb "$B")'"; fi
STATFS="0 0 0 16384 rootfs"
if [ -z "$(free_mb "$B")" ]; then pass "a filesystem without a limit (the RAM rescue's own) is not taken for a full one"
else fail "a filesystem that reports no blocks: '$(free_mb "$B")'"; fi
unset -f stat
STATE_DIR=/usb/pre-luks-state
judge() {               # judge <boot free> <boot need> <root free> <state free, or ""> <want: 0|1> <lines that say "has"> <what>
    local out rc
    BOOT_FREE_MB=$1 BOOT_NEED_MB=$2 FS_AVAIL_MB=$3 STATE_FREE_MB=$4
    out=$(room_ok); rc=$?
    if [ "$rc" -eq "$5" ] && [ "$(grep -c ' has .* MiB free' <<< "$out")" -eq "$6" ]; then pass "$7"
    else fail "$7: exit $rc, said '$out'"; fi
}
judge 93 93 256 "" 0 0 "just enough everywhere: nothing is said"
judge 50 93 4403 "" 1 1 "/boot with 50 MiB left: refused (4.2.2 encrypted, then could not build an image)"
judge 200 93 255 900 1 1 "too little on the root: refused"
judge 200 93 4403 31 1 1 "no room for the header beside the script: refused"
judge 50 93 100 5 1 3 "short everywhere: all three are named"

echo
echo "--- a filesystem that cannot be made smaller ---"
SHRINK=$(sed -n '/^    if \[ "\$SKIP_SHRINK" != "1" \]; then$/,/^    fi$/p' "$SRC")
got=$(  SKIP_SHRINK=0 RECOVERY_HINTS=1 TARGET_ROOT=/dev/x; fatal() { echo "FATAL $* (recovery page: $RECOVERY_HINTS)"; exit 1; }
        btrfs_super() { echo 3; }; btrfs() { echo "btrfs $*"; return 1; }; sync() { echo "went on"; }
        eval "$SHRINK" 2>/dev/null )
if [ "$got" = "btrfs filesystem resize 3:-32M /mnt_temp
FATAL The root filesystem could not be made smaller. Nothing was encrypted. (recovery page: 0)" ]; then
    pass "stops and says so, without the page on interrupted encryptions"
else fail "said: $got"; fi

echo
echo "--- a target that is mounted ---"
eval "$(sed -n '/^ensure_unmounted() {/,/^}$/p' "$SRC")"
log() { :; }; fatal() { echo "FATAL $*"; exit 1; }; DRY_RUN=0
findmnt() { printf '%s\n' '/run/media/me/My\x20Disk' '/run/media/me/My\x20Disk/home'; }
umount() { echo "umount [$*]" >> "$WORK/umounts"; }
: > "$WORK/umounts"; (ensure_unmounted /dev/null) > "$WORK/out" 2>&1 <<< yes
if [ "$(tr '\n' ' ' < "$WORK/umounts")" = "umount [/run/media/me/My Disk/home] umount [/run/media/me/My Disk] " ]; then
    pass "a mount point with a space in its name is unmounted, the inner one first"
else fail "asked for: $(tr '\n' ' ' < "$WORK/umounts") and said: $(cat "$WORK/out")"; fi
unset -f findmnt umount

echo
echo "--- grub2-mkconfig and the boot entries ---"
eval "$(sed -n '/^grub_mkconfig() {/,/^}$/p' "$SRC")"
eval "$(sed -n '/^regen_grub() {/,/^}$/p' "$(dirname "$SRC")/ram-rescue.sh")"
mkdir -p "$WORK/bin"; GRUB_CFG="$WORK/grub.cfg"; : > "$GRUB_CFG"
cat > "$WORK/bin/grub2-mkconfig" <<'TOOL'
#!/bin/bash
case "$1" in --help) cat "${0%/*}/help" ;; *) echo "$*" > "${0%/*}/asked" ;; esac
TOOL
chmod +x "$WORK/bin/grub2-mkconfig"
asked() {               # asked <help text> <want> <what> <command...>
    local want="$2" what="$3"; echo "$1" > "$WORK/bin/help"; rm -f "$WORK/bin/asked"; shift 3
    PATH="$WORK/bin:$PATH" "$@" > /dev/null
    if [ "$(cat "$WORK/bin/asked" 2>/dev/null)" = "$want" ]; then pass "$what"; else fail "$what: $(cat "$WORK/bin/asked" 2>/dev/null)"; fi
}
HAS="  --no-grubenv-update  do not update variables in the grubenv file"
asked "$HAS" "--no-grubenv-update -o $GRUB_CFG" "the deploy: the entries stay as they are" grub_mkconfig grub2-mkconfig "$GRUB_CFG"
asked "  -o FILE" "-o $GRUB_CFG" "the deploy, with a grub2-mkconfig that has no such option" grub_mkconfig grub2-mkconfig "$GRUB_CFG"
asked "$HAS" "--no-grubenv-update -o $GRUB_CFG" "ram-rescue.sh: the entries stay as they are" regen_grub

echo
echo "--- LUKS_PROFILE in a configuration-only run ---"
eval "$(sed -n '/^apply_kdf_profile() {/,/^}$/p' "$SRC")"
eval "$(grep -E '^KDF_PROFILE_(AGGRESSIVE|MODERATE|FAST)_MEM=' "$SRC")"
KDF_BLOCK=$(sed -n '/^# ─── KDF Profile Selection/,/^elif /p' "$SRC" | sed '$d'; echo "fi")
profile() {             # profile <LUKS_PROFILE> <pinned: 0|1>: the memory of a new recovery key's slot
    ( DEPLOY_MODE=config-only; KDF_PINNED_BY_ENV=$2; KDF_DEFAULT_PARALLEL=4; LUKS_PBKDF_MEMORY=77; LUKS_PBKDF_ITER=7
      LUKS_PROFILE=$1; eval "$KDF_BLOCK"; echo "$LUKS_PBKDF_MEMORY" ) 2>&1
}
got="$(profile fast 0) $(profile "" 0) $(profile fast 1)"
if [ "$got" = "1048576 77 77" ]; then pass "a recovery key's slot gets the profile that was asked for (up to 4.2.2 it was not read)"
else fail "LUKS_PROFILE=fast, none, and pinned figures gave: $got"; fi
case "$(profile fsat 0)" in "FATAL Unknown LUKS_PROFILE 'fsat'"*) pass "a misspelt profile stops the run" ;; *) fail "LUKS_PROFILE=fsat: $(profile fsat 0)" ;; esac

echo
echo "--- memory figures (luks-tune.sh) ---"
eval "$(sed -n '/^human_mem() {/,/^}$/p' "$(dirname "$SRC")/luks-tune.sh")"
shown=$(for k in 4194304 1572864 1048576 524288; do human_mem "$k"; printf ';'; done)
if [ "$shown" = "4 GiB;1.5 GiB;1 GiB;512 MiB;" ]; then pass "a custom 1.5 GiB is shown as that (up to 4.2.2 as 2 GiB)"; else fail "shown as: $shown"; fi

echo
echo "--- snapper configs (post-encryption-setup.sh) ---"
eval "$(sed -n '/^register_snapper_configs() {/,/^}$/p' "$(dirname "$SRC")/post-encryption-setup.sh")"
GREP=grep SED=sed
registered() {          # registered <the line before, or ""> <want> <what>
    if [ -n "$1" ]; then printf '## snapper\n%s\n' "$1" > "$WORK/snapper"; else rm -f "$WORK/snapper"; fi
    register_snapper_configs "$WORK/snapper" "root home"
    if [ "$(grep '^SNAPPER_CONFIGS=' "$WORK/snapper")" = "SNAPPER_CONFIGS=\"$2\"" ]; then pass "$3"
    else fail "$3: $(cat "$WORK/snapper")"; fi
}
registered 'SNAPPER_CONFIGS="home data root"' "home data root" "a config of your own stays registered (up to 4.2.2 it was dropped)"
registered 'SNAPPER_CONFIGS="data"' "data root home" "what is missing is added"
registered 'SNAPPER_CONFIGS=""' "root home" "an empty list"
registered "" "root home" "no file yet"

echo
echo "deploy-checks-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
