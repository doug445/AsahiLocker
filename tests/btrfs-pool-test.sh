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
# btrfs-pool-test.sh — a root filesystem on more than one partition
# (`btrfs device add`), and two partitions with the same UUID, against the
# shipped functions of bin/luks-deploy.sh and real filesystems on a loop image.
#
# What it proves:
#   1. a fresh encryption of one partition out of several is refused, whichever
#      of them was chosen, and the message says what to do; what is left after
#      following it (btrfs calls that partition device 2) is accepted, and
#      shrinks by the 32 MiB the LUKS header needs. Up to 4.2.2 the encryption
#      went ahead and the filesystem no longer mounted.
#   2. a configuration-only run names the container that is still locked, with
#      the name the boot entries give it; once it is open, that container's
#      unlock arguments go into the boot configuration too, by the name from
#      the boot entries, the crypttab or the open mapper, in that order; a
#      partition in no container is reported as not encrypted
#   3. every partition of a mounted filesystem counts as in use, not only the
#      one findmnt names
#   4. two partitions with the UUID the fstab wants stop the run, and so does a
#      partition the fstab does not mean, naming the one it does
#   5. save-luks-recovery-bundle.sh finds the container of a filesystem that is
#      on LVM inside it (up to 4.2.2 it did not, and there was no bundle)
#
# No real disk is touched. Run as root:  sudo bash tests/btrfs-pool-test.sh
# Requires: util-linux, gdisk, e2fsprogs, btrfs-progs, cryptsetup.
# ============================================================================
# shellcheck disable=SC2034  # many variables here are read by the extracted code
set -uo pipefail

[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }
for c in losetup sgdisk partprobe lsblk blkid findmnt mkfs.ext4 tune2fs mkfs.btrfs btrfs cryptsetup dmsetup; do
    command -v "$c" >/dev/null || { echo "missing tool: $c"; exit 1; }
done
SRC="$(cd "$(dirname "$0")/.." && pwd)/bin/luks-deploy.sh"
[ -r "$SRC" ] || { echo "cannot read $SRC"; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/asahilocker-pool-test.XXXXXX")
LOOP=""; ROOTMAP="pooltest-root-$$"; DATAMAP="pooltest-data-$$"; LV="pooltest-lv-$$"
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }
cleanup() {
    set +e
    umount "$WORK/m" 2>/dev/null
    dmsetup remove "$LV" 2>/dev/null
    for m in "$ROOTMAP" "$DATAMAP"; do cryptsetup close "$m" 2>/dev/null; done
    [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
    rm -rf "$WORK"
}
trap cleanup EXIT

# ─── The shipped functions ──────────────────────────────────────────────────
RED='' GREEN='' YELLOW='' CYAN='' BOLD='' NC='' SUDO='sudo ' RUN_ME=luks-deploy.sh
log() { echo "$*"; }; warn() { echo "[WARN] $*"; }; err() { echo "[ERROR] $*" >&2; }
fatal() { err "$@"; exit 1; }
for f in block_slaves _add_running_dev is_running_dev typed_confirm btrfs_super pool_read crypt_parent \
         boot_luks_names pool_list pool_ok_to_encrypt locked_luks pool_all_open pool_others \
         fstab_uuid_for twins_of cross_check_part; do
    eval "$(sed -n "/^$f() {/,/^}\$/p" "$SRC")"
    declare -F "$f" >/dev/null || { echo "could not extract $f() from $SRC"; exit 1; }
done
# The menu hints skip loop devices, and here the disk is one.
eval "$(sed -n '/^scan_boot_hints() {/,/^}$/p' "$SRC" | grep -v 'grep -q "\^loop" && continue')"
# Keep the host's own disks out of the lists.
lsblk() {
    if [ "${1:-}" = "-P" ]; then command lsblk "$@" | grep "${LOOP#/dev/}"; else command lsblk "$@"; fi
}
# run <commands>: as the script runs them, with errexit on; output in $OUT.
run() { OUT=$( ( set -euo pipefail; eval "$1" ) 2>&1 ); }
says() { grep -qF -- "$1" <<< "$OUT"; }
uuid_of() { blkid -c /dev/null -s UUID -o value "$1"; }

truncate -s 3G "$WORK/disk.img"
LOOP=$(losetup --show -fP "$WORK/disk.img")
sgdisk -n2:0:+64M -n3:0:+600M -n4:0:+600M -n6:0:+64M "$LOOP" >/dev/null
partprobe "$LOOP"; udevadm settle 2>/dev/null || true
BOOT="${LOOP}p2"; A="${LOOP}p3"; B="${LOOP}p4"; COPY="${LOOP}p6"
mkdir -p "$WORK/m"
mkfs.ext4 -qF "$BOOT"

echo "== 1. fresh encryption: one partition out of two =="
mkfs.btrfs -q -f -d single -m single "$A" "$B"
udevadm settle 2>/dev/null || true
TARGET_ROOT=$A
if run pool_ok_to_encrypt; then fail "the first of two partitions was accepted"
elif says "is on 2 partitions" && says "sudo btrfs device remove $B /"; then pass "the first of two is refused; the message says to remove the other"
else fail "the first of two: $OUT"; fi
TARGET_ROOT=$B
if run pool_ok_to_encrypt; then fail "the second of two partitions was accepted"
elif says "sudo btrfs device remove $A /"; then pass "the second of two is refused as well"
else fail "the second of two: $OUT"; fi
mount -t btrfs "$A" "$WORK/m" && btrfs device remove "$A" "$WORK/m" && umount "$WORK/m"
if run pool_ok_to_encrypt && [ -z "$OUT" ]; then pass "with the other one removed, it is accepted"
else fail "after btrfs device remove: $OUT"; fi
ID=$(btrfs_super "$B" dev_item.devid)
if [ "$ID" = 2 ]; then pass "  ... btrfs still calls it device 2"; else fail "devid is '$ID', wanted 2"; fi
# The very command of the encryption step, and what it did.
RESIZE=$(grep -m1 -oE 'btrfs filesystem resize .*:-32M" /mnt_temp' "$SRC" | sed "s|/mnt_temp|$WORK/m|")
mount -t btrfs "$B" "$WORK/m"
if [ -n "$RESIZE" ] && run "$RESIZE" && umount "$WORK/m" \
   && [ "$(btrfs_super "$B" total_bytes)" -eq $(( 600*1024*1024 - 32*1024*1024 )) ]; then
    pass "  ... and the 32 MiB for the LUKS header come off that device"
else
    fail "shrinking device 2 with '$RESIZE': $OUT, total_bytes $(btrfs_super "$B" total_bytes)"
fi

echo "== 2. configuration only: two containers =="
luks() { printf x | cryptsetup luksFormat -q --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file - "$1"; }
unlock() { printf x | cryptsetup open --key-file - "$1" "$2"; }
umount "$WORK/m" 2>/dev/null
wipefs -qa "$A" "$B"; luks "$A"; luks "$B"; unlock "$A" "$ROOTMAP"; unlock "$B" "$DATAMAP"
mkfs.btrfs -q -f -d single -m single "/dev/mapper/$ROOTMAP" "/dev/mapper/$DATAMAP"
cryptsetup close "$DATAMAP"
UA=$(uuid_of "$A"); UB=$(uuid_of "$B")
TARGET_ROOT=$A; TARGET_BOOT=$BOOT; DISCOVERY_DEV="/dev/mapper/$ROOTMAP"
HINT_LUKS_NAMES=""; HINT_BOOT_ROOTS=""; HINT_STUB_BOOTS=""
if run 'pool_all_open "$DISCOVERY_DEV"'; then fail "a locked member went unnoticed"
elif says "only 1 can be read" && says "sudo cryptsetup open $B crypt_${B#/dev/}"; then
    pass "a locked member stops it; no boot entry names it, so every locked container is listed"
else fail "a locked member: $OUT"; fi
mount -t ext4 "$BOOT" "$WORK/m"; mkdir -p "$WORK/m/loader/entries"
printf 'title t\noptions ro rd.luks.uuid=%s rd.luks.name=%s=fedora_crypt rd.luks.uuid=%s rd.luks.name=%s=data_crypt\n' \
    "$UA" "$UA" "$UB" "$UB" > "$WORK/m/loader/entries/t.conf"
umount "$WORK/m"
scan_boot_hints
if run 'pool_all_open "$DISCOVERY_DEV"'; then fail "a locked member went unnoticed"
elif says "sudo cryptsetup open $B data_crypt"; then pass "with boot entries, it is named as they name it"
else fail "a locked member, with boot entries: $OUT"; fi
unlock "$B" "$DATAMAP"
others() { run 'pool_all_open "$DISCOVERY_DEV"; pool_others "$WORK/crypttab"; echo "luks=[$(tr -d "\n" <<< "$POOL_LUKS")] plain=[$POOL_PLAIN]"'; }
: > "$WORK/crypttab"
if others && says "luks=[$UB data_crypt $B] plain=[]"; then pass "both open: goes on, and keeps the other container under the entries' name"
else fail "both open: $OUT"; fi
HINT_LUKS_NAMES=""; echo "tank UUID=$UB none luks" > "$WORK/crypttab"
if others && says "luks=[$UB tank $B]"; then pass "  ... under the crypttab's, when the entries do not name it"
else fail "name from the crypttab: $OUT"; fi
: > "$WORK/crypttab"
if others && says "luks=[$UB $DATAMAP $B]"; then pass "  ... under the one it is open as, when nothing names it"
else fail "name of the open mapper: $OUT"; fi

echo "== 3. in use =="
mount -t btrfs "/dev/mapper/$ROOTMAP" "$WORK/m"
RUNNING_DEVS=(); _add_running_dev "$(findmnt -no SOURCE "$WORK/m")"
if is_running_dev "$A" && is_running_dev "$B"; then pass "both partitions of a mounted filesystem count as in use"
else fail "in use: ${RUNNING_DEVS[*]}, wanted $A and $B among them"; fi
if is_running_dev "$BOOT" || is_running_dev "$COPY"; then fail "a partition that is not in use counts as in use: ${RUNNING_DEVS[*]}"
else pass "  ... and no other partition does"; fi
btrfs device remove "/dev/mapper/$DATAMAP" "$WORK/m"; cryptsetup close "$DATAMAP"
wipefs -qa "$B"; udevadm settle 2>/dev/null || true
btrfs device add -q -f "$B" "$WORK/m" 2>/dev/null || btrfs device add -f "$B" "$WORK/m" >/dev/null
umount "$WORK/m"; btrfs device scan >/dev/null 2>&1
if others && says "luks=[] plain=[$B]"; then pass "a partition in no container is reported as not encrypted"
else fail "a plain partition: $OUT"; fi
cryptsetup close "$ROOTMAP"

echo "== 4. the fstab cross-check =="
dd if="$BOOT" of="$COPY" bs=1M status=none; udevadm settle 2>/dev/null || true
UBOOT=$(uuid_of "$BOOT"); TARGET_FSTAB="$WORK/fstab"
echo "UUID=$UBOOT /boot ext4 defaults 0 0" > "$TARGET_FSTAB"
check() { run "cross_check_part BOOT /boot $1 $(uuid_of "$1") <<< '$2'"; }
if check "$BOOT" ""; then fail "two partitions with the UUID of /boot: went on without a word"
elif says "$BOOT and $COPY" && says "docs/SECOND-INSTALL.md"; then pass "two partitions with the UUID of /boot: stopped, both named"
else fail "twin UUIDs: $OUT"; fi
if check "$BOOT" mismatch; then pass "  ... and goes on when 'mismatch' is typed"; else fail "typed mismatch: $OUT"; fi
tune2fs -U random "$COPY" >/dev/null 2>&1 || { e2fsck -fy "$COPY" >/dev/null 2>&1; tune2fs -U random "$COPY" >/dev/null 2>&1; }
udevadm settle 2>/dev/null || true
if check "$BOOT" "" && says "cross-check OK"; then pass "the copy has another UUID: the /boot of the fstab is accepted"
else fail "after tune2fs -U random: $OUT"; fi
if check "$COPY" ""; then fail "a /boot the fstab does not mean was accepted"
elif says "UUID=$UBOOT for /boot ($BOOT)"; then pass "the copy itself is refused, and the right partition is named"
else fail "the wrong /boot: $OUT"; fi

echo "== 5. the recovery bundle: a filesystem on LVM inside a container =="
eval "$(sed -n '/^luks_ancestor(){/,/^}$/p' "$(dirname "$SRC")/save-luks-recovery-bundle.sh")"
unlock "$A" "$ROOTMAP"
# What a logical volume is to the kernel: a linear mapping onto the container.
echo "0 204800 linear /dev/mapper/$ROOTMAP 0" | dmsetup create "$LV"; udevadm settle 2>/dev/null || true
if [ "$(luks_ancestor "/dev/mapper/$LV")" = "$ROOTMAP" ] && [ "$(luks_ancestor "/dev/mapper/$ROOTMAP")" = "$ROOTMAP" ]; then
    pass "the container is found below a logical volume, and when the filesystem is directly on it"
else fail "below a logical volume: '$(luks_ancestor "/dev/mapper/$LV")', wanted $ROOTMAP"; fi
dmsetup remove "$LV"; cryptsetup close "$ROOTMAP"

echo
echo "btrfs-pool-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
