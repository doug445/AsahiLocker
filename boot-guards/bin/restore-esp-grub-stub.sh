#!/bin/sh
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
# restore-esp-grub-stub.sh — keep the ESP grub.cfg stub pinned to a known-good copy.
#
# WHY THIS EXISTS (Fedora Asahi specific):
#   /boot/efi/EFI/fedora/grub.cfg on Asahi is a tiny 4-line *stub* that searches
#   for the /boot filesystem by UUID and chainloads the real grub.cfg from
#   /boot/grub2/grub.cfg. A stray `grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg`
#   — which plenty of guides and some packaging hooks still tell you to run —
#   overwrites that stub with a FULL generated config. On an encrypted root the
#   full config in the ESP does not know how to cryptomount, and the box drops to
#   a GRUB rescue prompt on the next boot. Fedora's grub2-mkconfig refuses to
#   write EFI/$ID/grub.cfg, but on Fedora Asahi Remix ID is fedora-asahi-remix
#   and the stub is in EFI/fedora, so that check never fires here.
#
# WHAT IT DOES when the stub is no longer the recorded one, or is gone:
#   - It is a stub, and loads grub.cfg from this system's /boot: somebody moved
#     /boot, or made it anew, and changed the stub to match (from a live USB,
#     perhaps), or a GRUB update rewrote it. It stays, and is recorded; the one
#     recorded before is kept as REF.prev. Up to 4.2.2 the old stub was put
#     back here too, and it could name a filesystem that no longer existed.
#   - Anything else: the recorded one is put back, and the other is kept as
#     grub.cfg.broken.<time>.
#   - Unless the recorded one names a filesystem this Mac does not have. Then
#     putting it back cannot help: the stub is left alone and this fails, so
#     that `systemctl --failed` shows it.
#
# Idempotent. esp-grub-stub-guard.path runs it as soon as a write in the stub's
# directory is closed, and esp-grub-stub-guard.service once more at boot.
#
# The reference copy and its hash are generated PER MACHINE by boot-guards/install.sh
# (the stub embeds your own /boot filesystem UUID, so it cannot be shipped).
#   REF  = /root/grub-esp-stub.cfg.known-good
#   HASH = /root/grub-esp-stub.sha512
#
# To install a stub this would undo (one for a /boot that is not mounted yet):
#     sudo /usr/local/sbin/esp-grub-stub-rebaseline NEW-STUB
set -eu
# Told to stop, which is what a reboot does: one more look, then out. See the end.
stop=0
trap 'stop=1' TERM

# The ESP's vendor directory is whichever holds this arch's GRUB or shim — on
# Fedora Asahi Remix that is EFI/fedora, while os-release says
# ID=fedora-asahi-remix. Never take a distro name for it. (POSIX sh: no
# local, no compgen.)
esp_grub_cfg() {
    for _d in /boot/efi/EFI/*/; do
        case "$(basename "$_d")" in [Bb][Oo][Oo][Tt]) continue ;; esac
        for _f in "$_d"grub*.efi "$_d"shim*.efi; do
            [ -f "$_f" ] && { echo "${_d}grub.cfg"; return 0; }
        done
    done
    echo /boot/efi/EFI/fedora/grub.cfg
}
ESP=${ESP_GRUB_CFG:-$(esp_grub_cfg)}
REF=${ESP_GRUB_REF:-/root/grub-esp-stub.cfg.known-good}
HASHFILE=${ESP_GRUB_HASH:-/root/grub-esp-stub.sha512}
BOOT=${ESP_GRUB_BOOT:-/boot}

# The directory, not the file: a stub that was deleted is put back as well.
[ -d "${ESP%/*}" ] || { echo "no directory ${ESP%/*}: is the EFI partition mounted?" >&2; exit 1; }
[ -f "$REF" ]      || { echo "reference file missing: $REF (run boot-guards/install.sh)" >&2; exit 1; }
[ -f "$HASHFILE" ] || { echo "hash file missing: $HASHFILE (run boot-guards/install.sh)" >&2; exit 1; }

# esp-grub-stub-rebaseline holds the same lock while it changes the reference
# and the stub, so this never sees one without the other.
exec 9> /run/esp-grub-stub-guard.lock
flock -w 60 9
KNOWN=$(awk '{print $1; exit}' "$HASHFILE")
[ -n "$KNOWN" ] || { echo "empty hash in $HASHFILE" >&2; exit 1; }

say() { logger -t esp-grub-stub-guard -p "user.$1" "$2"; }      # say PRIORITY MESSAGE
sum() { _s=$(sha512sum "$1" 2>/dev/null) || return 0; echo "${_s%% *}"; }   # nothing if it is gone

# The UUID of the filesystem a stub loads GRUB's configuration from. Nothing
# when the file is not a stub: a full grub.cfg, half a file, no file.
# (esp-grub-stub-rebaseline has the same function.)
stub_target() {
    [ -f "$1" ] && [ "$(wc -l < "$1")" -le 40 ] && grep -q '^[[:space:]]*configfile' "$1" || return 0
    sed -n '/^[[:space:]]*search.*fs-uuid/{p;q;}' "$1" \
        | grep -oE '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}' | head -n 1 | tr 'A-F' 'a-f'
}
# Is this the UUID of this system's /boot: mounted there now, with a grub.cfg
# to load, or on this Mac and mounted there by the fstab at the next boot?
is_boot() {
    [ -n "$1" ] || return 1
    if [ "$1" = "$(findmnt -no UUID -T "$BOOT" 2>/dev/null)" ]; then
        [ -s "$BOOT/grub2/grub.cfg" ]
    else
        awk -v u="UUID=$1" -v b="$BOOT" '$1 == u && $2 == b { f = 1 } END { exit !f }' /etc/fstab 2>/dev/null \
            && blkid -U "$1" >/dev/null 2>&1
    fi
}

record() {
    cp "$REF" "$REF.prev" 2>/dev/null || true
    cp "$ESP" "$REF.new"
    KNOWN=$(sum "$REF.new")
    printf '%s\n' "$KNOWN" > "$HASHFILE.new"
    chmod 0400 "$REF.new" "$HASHFILE.new"
    mv -f "$REF.new" "$REF"; mv -f "$HASHFILE.new" "$HASHFILE"
    sync
    say notice "$ESP was changed, and loads GRUB's configuration from this system's /boot ($now): recorded as the known-good stub (the one before is kept as $REF.prev)"
}

restore() {
    kept="none, it was gone"
    if [ -f "$ESP" ]; then
        kept="$ESP.broken.$(date +%Y%m%d-%H%M%S)"
        # Never a reason not to restore: the partition may be full.
        cp -a "$ESP" "$kept" 2>/dev/null || { rm -f "$kept"; kept="not kept, no room"; }
    fi
    # A new file moved over the stub: a power cut leaves one or the other. In
    # place only if there is no room for a second file.
    if ! { cp "$REF" "$ESP.new" && sync "$ESP.new" && mv -f "$ESP.new" "$ESP"; } 2>/dev/null; then
        rm -f "$ESP.new"
        cp "$REF" "$ESP"
    fi
    # Keep forensics bounded: if something rewrites the stub repeatedly, this
    # fires on every write — prune all but the 5 newest drifted copies so the
    # ESP does not silently fill with .broken files.
    # shellcheck disable=SC2012 # by time; the names are this script's own
    ls -1t "$ESP".broken.* 2>/dev/null | tail -n +6 | while read -r old; do
        rm -f "$old"
    done
    sync
    say notice "restored ESP grub.cfg from $REF (the drifted copy: $kept, sha=${cur:-none})"
    if [ -n "$now" ] && blkid -U "$now" >/dev/null 2>&1; then
        say notice "what was there was a stub for another filesystem on this Mac, $now. If that is your new /boot: esp-grub-stub-rebaseline $kept"
    fi
}

# One look at the stub. Fails when it is wrong and cannot be put right here.
check() {
    cur=$(sum "$ESP")
    now=$(stub_target "$ESP")
    if [ "$cur" = "$KNOWN" ]; then
        # Said at boot only: once is enough.
        if [ -z "${TRIGGER_UNIT:-}" ] && [ -n "$now" ] && ! is_boot "$now"; then
            say warning "$ESP loads GRUB's configuration from $now, which is not this system's /boot: kernel updates go to one, and GRUB reads the other. To change the stub: esp-grub-stub-rebaseline NEW-STUB"
        fi
        return 0
    fi
    if is_boot "$now" && grep -q ')/grub2' "$ESP"; then
        record
        return 0
    fi
    if [ "$(sum "$REF")" != "$KNOWN" ]; then
        say err "$ESP was changed, but the recorded copy $REF does not match its own checksum: nothing done. Check the stub (AsahiLocker, docs/RECOVERY.md), then run esp-grub-stub-rebaseline"
        return 1
    fi
    want=$(stub_target "$REF")
    if [ -n "$want" ] && ! blkid -U "$want" >/dev/null 2>&1; then
        say err "$ESP was changed, but the recorded copy is for $want, a filesystem that is not on this Mac: nothing done. Check the stub (AsahiLocker, docs/RECOVERY.md), then run esp-grub-stub-rebaseline"
        return 1
    fi
    restore
}

check
# A write seldom comes alone: grub2-mkconfig writes grub.cfg.new and then the
# stub, a GRUB and shim update eight files. systemd does not see one that lands
# while this is running. So when a write is what started this (systemd then
# sets TRIGGER_UNIT), keep looking until the stub has been right for a second,
# half a minute at most. "grub2-mkconfig -o ... && reboot" stops this in the
# middle of that second; the last look comes after the stop.
[ -n "${TRIGGER_UNIT:-}" ] || exit 0
quiet=0; n=0; last=0
while [ "$last" -eq 0 ] && [ "$quiet" -lt 20 ] && [ "$n" -lt 600 ]; do
    [ "$stop" -eq 1 ] || sleep 0.05
    last=$stop
    if [ "$(sum "$ESP")" = "$KNOWN" ]; then quiet=$((quiet + 1)); else check; quiet=0; fi
    n=$((n + 1))
done
