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
# boot-guards-test.sh — boot-guards/install.sh and the ESP stub guard, under a
# real systemd, against a vfat "EFI partition" and two ext4 "/boot"s on loop
# devices.
#
# What it proves:
#   1. installing over a 3.1.0-era guard (the 60-second timer, enabled and
#      running) removes the timer and leaves the path unit watching
#   2. an overwrite of the stub is undone, and the overwritten copy is kept; a
#      stub that is deleted comes back
#   3. a write to another file in the stub's directory changes nothing
#   4. thirty overwrites in a row do not wear the guard out, and one that lands
#      while it is at work is seen. Up to 4.2.2 five writes in ten seconds ended
#      it until the next boot, and the other was never seen. The way
#      grub2-mkconfig does it, grub.cfg.new first and then the stub, is undone
#      within half a second, also when the guard is stopped right after it: that
#      is "grub2-mkconfig -o ... && reboot"
#   5. changing the stub on purpose: esp-grub-stub-rebaseline NEW-STUB puts it
#      in place and it stays; an edit in place stays, and is recorded, when it
#      loads this system's /boot; any other is undone, and rebaseline then says
#      so and how to get it back (it used to record the old stub and call that
#      done); a full grub.cfg and a stub for a filesystem that is not here are
#      refused
#   6. when the recorded stub names a filesystem that is gone, the guard does
#      not put it back, and fails where `systemctl --failed` shows it
#   7. running install.sh again changes nothing that matters and the guard
#      still works: re-running it is how a machine set up by an older release
#      gets the new guards
#   8. --uninstall removes everything, and an overwrite then stays overwritten;
#      the stub on this machine's own EFI partition was never touched
#
# NOT for your Mac: it installs units and scripts into the running system
# and points the stub guard at a throwaway file. It refuses to run unless
# CI=true, as on a CI runner or in a disposable VM:
#     sudo CI=true bash tests/boot-guards-test.sh
# Requires: systemd as PID 1, util-linux (losetup, mount), dosfstools, e2fsprogs.
# ============================================================================
set -uo pipefail

[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }
if [ "${CI:-}" != true ]; then
    echo "Refusing: this test installs the boot guards into the running system and"
    echo "points them at a throwaway file. Run it in CI or a disposable VM, with CI=true."
    exit 1
fi
[ -d /run/systemd/system ] || { echo "needs systemd as PID 1"; exit 1; }
for c in mkfs.vfat mkfs.ext4 losetup; do command -v "$c" >/dev/null || { echo "missing tool: $c"; exit 1; }; done

REPO="$(cd "$(dirname "$0")/.." && pwd)"
UNITS=/etc/systemd/system
REF=/root/grub-esp-stub.cfg.known-good
REBASE=/usr/local/sbin/esp-grub-stub-rebaseline
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/asahilocker-guards-test.XXXXXX")
ESPDIR="$WORK/esp"
STUB="$ESPDIR/EFI/fedora/grub.cfg"
LOOP_A=""; LOOP_B=""
cleanup() {
    set +e
    bash "$REPO/boot-guards/install.sh" --uninstall >/dev/null 2>&1
    umount "$ESPDIR" 2>/dev/null; umount "$WORK/boot" 2>/dev/null
    for l in "$LOOP_A" "$LOOP_B"; do [ -n "$l" ] && losetup -d "$l" 2>/dev/null; done
    rm -rf "$WORK" "$REF" "$REF.prev" /root/grub-esp-stub.sha512
}
trap cleanup EXIT

# ─── A vfat EFI partition laid out like Asahi's, /boot, and a second /boot ───
UUID_A=725fee20-48b3-48c2-ba73-5c165384aa8c        # this system's /boot
UUID_B=0b5e7c1d-5d2a-4c53-9f0e-2f4d6a1c7b90        # another one on this machine
UUID_X=deadbeef-0000-4000-8000-000000000001        # nowhere
for n in A B; do
    truncate -s 16M "$WORK/boot-$n.img"; u=UUID_$n
    mkfs.ext4 -qF -U "${!u}" "$WORK/boot-$n.img"
done
LOOP_A=$(losetup --show -f "$WORK/boot-A.img"); LOOP_B=$(losetup --show -f "$WORK/boot-B.img")
mkdir -p "$ESPDIR" "$WORK/boot"
mount -t ext4 "$LOOP_A" "$WORK/boot"; mkdir -p "$WORK/boot/grub2"; echo "# the real one" > "$WORK/boot/grub2/grub.cfg"
truncate -s 64M "$WORK/esp.img"
mkfs.vfat -F 32 "$WORK/esp.img" >/dev/null
mount -o loop,umask=0077,shortname=winnt "$WORK/esp.img" "$ESPDIR"
mkdir -p "$ESPDIR/EFI/fedora"
udevadm settle 2>/dev/null || true

# shellcheck disable=SC2016
stub() { printf 'search --no-floppy --root-dev-only --fs-uuid --set=dev %s\nset prefix=($dev)/grub2\nexport $prefix\nconfigfile $prefix/grub.cfg\n' "$1"; }
stub "$UUID_A" > "$STUB"; stub "$UUID_B" > "$WORK/stub-B"; stub "$UUID_X" > "$WORK/stub-X"
# What grub2-mkconfig would leave there.
{ echo "# DO NOT EDIT THIS FILE"; for n in $(seq 1 120); do echo "menuentry 'Fedora $n' { linux /vmlinuz-$n }"; done; } > "$WORK/full.cfg"
export ESP_GRUB_CFG="$STUB" ESP_GRUB_BOOT="$WORK/boot"
# For the service too, and from the start: 3.1.0's timer can start it while
# install.sh is at work. Without this it would compare the machine's own stub
# with this test's baseline, and overwrite it.
mkdir -p "$UNITS/esp-grub-stub-guard.service.d"
printf '[Service]\nEnvironment="ESP_GRUB_CFG=%s" "ESP_GRUB_BOOT=%s"\n' "$STUB" "$WORK/boot" \
    > "$UNITS/esp-grub-stub-guard.service.d/test.conf"
own_stub() { sha512sum /boot/efi/EFI/*/grub.cfg 2>/dev/null; ls /boot/efi/EFI/*/grub.cfg.* 2>/dev/null; }
OWN=$(own_stub)

# The stub is this file's content within 5 s / still is after 2 s.
becomes() { for _ in $(seq 1 50); do cmp -s "$STUB" "$1" && return 0; sleep 0.1; done; return 1; }
stays() { sleep 2; cmp -s "$STUB" "$1"; }
# Overwrite the stub, then wait for the guard to put the known-good one back.
overwrite_and_wait() { cat "$WORK/full.cfg" > "$STUB"; becomes "$REF"; }
# What "grub2-mkconfig -o STUB" does: the new file beside it, which starts the
# guard, and its content into the stub once it has been checked.
mkconfig() { cat "$WORK/full.cfg" > "$STUB.new"; sleep 0.2; cat "$STUB.new" > "$STUB"; rm -f "$STUB.new"; }
broken_count() { find "$ESPDIR/EFI/fedora" -name 'grub.cfg.broken.*' | wc -l; }
quiet() { for _ in $(seq 1 50); do systemctl is-active -q esp-grub-stub-guard.service || [ "$(systemctl show -p ActiveState --value esp-grub-stub-guard.service)" = activating ] || return 0; sleep 0.1; done; }

echo "== 1. installing over a 3.1.0-era guard =="
# The two units 3.1.0 installed, as it installed them.
cat > "$UNITS/esp-grub-stub-guard.service" <<'EOF'
[Unit]
Description=Restore ESP grub.cfg stub if altered
ConditionPathExists=/boot/efi/EFI/fedora/grub.cfg

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/restore-esp-grub-stub.sh
EOF
cat > "$UNITS/esp-grub-stub-guard.timer" <<'EOF'
[Unit]
Description=Periodically check ESP grub.cfg integrity (guards against stray grub2-mkconfig)

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
AccuracySec=5s
Unit=esp-grub-stub-guard.service

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now esp-grub-stub-guard.timer >/dev/null 2>&1
if systemctl is-active -q esp-grub-stub-guard.timer; then pass "3.1.0 timer active before the upgrade"
else fail "could not start the 3.1.0 timer"; fi

out=$(bash "$REPO/boot-guards/install.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then pass "install.sh exit 0"; else fail "install.sh exit $rc: $out"; fi
if [ ! -e "$UNITS/esp-grub-stub-guard.timer" ] && ! systemctl is-active -q esp-grub-stub-guard.timer; then
    pass "the timer is gone"
else
    fail "the timer survived the upgrade"
fi
if systemctl is-active -q esp-grub-stub-guard.path; then pass "path unit active"
else fail "path unit not active"; fi
if systemctl is-enabled -q esp-grub-stub-guard.path && systemctl is-enabled -q esp-grub-stub-guard.service \
   && [ -L "$UNITS/system-update.target.wants/esp-grub-stub-guard.path" ]; then
    pass "path unit enabled, for the boot that installs offline updates too, and the boot-time service"
else
    fail "path unit or service not enabled"
fi
if grep -qx "PathChanged=${STUB%/*}" "$UNITS/esp-grub-stub-guard.path.d/esp-path.conf" 2>/dev/null; then
    pass "path unit watches the stub's directory"
else
    fail "path drop-in: $(cat "$UNITS/esp-grub-stub-guard.path.d/esp-path.conf" 2>&1)"
fi
if cmp -s "$REF" "$STUB" && [ "$(cat /root/grub-esp-stub.sha512)" = "$(sha512sum "$STUB" | cut -d' ' -f1)" ]; then pass "baseline = the stub"
else fail "baseline does not match the stub"; fi

echo "== 2. an overwrite is undone =="
if overwrite_and_wait; then pass "stub restored after an overwrite"; else fail "stub NOT restored within 5 s"; fi
if [ "$(broken_count)" -eq 1 ] && cmp -s "$ESPDIR"/EFI/fedora/grub.cfg.broken.* "$WORK/full.cfg"; then pass "overwritten copy kept as grub.cfg.broken.*"
else fail "$(broken_count) .broken copies, wanted 1, the full config"; fi
rm -f "$STUB"
if becomes "$REF"; then pass "a deleted stub comes back"; else fail "a deleted stub did not come back"; fi

echo "== 3. another file in the directory =="
quiet; before=$(broken_count)
head -c 4096 /dev/urandom > "$ESPDIR/EFI/fedora/shimaa64.efi"
if stays "$REF" && [ "$(broken_count)" -eq "$before" ]; then
    pass "a write to shimaa64.efi changed nothing"
else
    fail "a write to another file disturbed the stub or its copies"
fi
if [ "$(systemctl show -p Result --value esp-grub-stub-guard.service)" = success ]; then
    pass "guard service result: success"
else
    fail "guard service result: $(systemctl show -p Result --value esp-grub-stub-guard.service)"
fi

echo "== 4. many writes, and one while the guard is at work =="
for _ in $(seq 1 30); do cat "$WORK/full.cfg" > "$STUB"; sleep 0.05; done
if becomes "$REF"; then pass "after thirty overwrites in a row the stub is back"; else fail "thirty overwrites: the stub was not restored"; fi
quiet
if systemctl is-active -q esp-grub-stub-guard.path && overwrite_and_wait; then pass "  ... and the guard is still watching"
else fail "the guard stopped watching: path unit $(systemctl show -p ActiveState,Result --value esp-grub-stub-guard.path | tr '\n' ' ')"; fi
missed=""
for ms in 0 5 10 20 40 80 200; do
    quiet
    head -c 512 /dev/urandom > "$ESPDIR/EFI/fedora/shimaa64.efi"      # this starts the guard
    sleep "$(printf '0.%03d' "$ms")"
    overwrite_and_wait || missed+=" ${ms}ms"
done
if [ -z "$missed" ]; then pass "an overwrite 0 to 200 ms after another write is undone too"
else fail "an overwrite was missed, this long after another write:$missed"; fi
quiet; mkconfig
for _ in $(seq 1 40); do cmp -s "$STUB" "$REF" && break; sleep 0.01; done
if cmp -s "$STUB" "$REF"; then pass "an overwrite the way grub2-mkconfig does it is undone within half a second"
else fail "half a second after an overwrite the way grub2-mkconfig does it, it was still there"; fi
quiet; mkconfig; systemctl stop esp-grub-stub-guard.path esp-grub-stub-guard.service
if cmp -s "$STUB" "$REF"; then pass "  ... and before the guard stops, when a reboot follows at once"
else fail "stopped right after an overwrite, the guard left it there"; fi
systemctl start esp-grub-stub-guard.path

echo "== 5. changing the stub on purpose =="
quiet
out=$("$REBASE" "$WORK/stub-B" 2>&1); rc=$?
if [ "$rc" -eq 0 ] && stays "$WORK/stub-B" && cmp -s "$REF" "$WORK/stub-B"; then pass "rebaseline NEW-STUB: in place, recorded, and it stays"
else fail "rebaseline NEW-STUB: exit $rc, $out"; fi
if grep -q "not the filesystem mounted at $WORK/boot" <<< "$out"; then pass "  ... and it says that this is not the /boot in use"
else fail "no note about /boot: $out"; fi
stub "$UUID_A" > "$WORK/stub-A"
cat "$WORK/stub-A" > "$STUB"
if stays "$WORK/stub-A" && cmp -s "$REF" "$WORK/stub-A" && cmp -s "$REF.prev" "$WORK/stub-B"; then
    pass "an edit in place that loads this system's /boot stays, and is recorded"
else fail "an edit in place for this system's /boot was not kept"; fi
quiet; cat "$WORK/stub-B" > "$STUB"
if becomes "$WORK/stub-A"; then pass "an edit in place for another filesystem is undone"; else fail "an edit for another filesystem was kept"; fi
quiet; out=$("$REBASE" 2>&1); rc=$?
undone=$(grep -o "$STUB.broken[^ ]*" <<< "$out" | head -1)
if [ "$rc" -ne 0 ] && [ -n "$undone" ] && cmp -s "$undone" "$WORK/stub-B"; then pass "rebaseline alone then fails, and names the copy of what was undone"
else fail "rebaseline after an undone edit: exit $rc, $out"; fi
if [ -n "$undone" ] && "$REBASE" "$undone" >/dev/null 2>&1 && stays "$WORK/stub-B"; then pass "  ... and with that file it stays"
else fail "rebaseline with the copy did not keep it"; fi
refused=""
for f in full.cfg stub-X; do
    if "$REBASE" "$WORK/$f" >/dev/null 2>&1 || ! cmp -s "$REF" "$WORK/stub-B" || ! cmp -s "$STUB" "$WORK/stub-B"; then refused+=" $f"; fi
done
if [ -z "$refused" ]; then pass "a full grub.cfg and a stub for a filesystem that is not here are refused"
else fail "not refused, or something changed:$refused"; fi

echo "== 6. the recorded stub's filesystem is gone =="
quiet; losetup -d "$LOOP_B"; LOOP_B=""; udevadm settle 2>/dev/null || true
cat "$WORK/full.cfg" > "$STUB"
if stays "$WORK/full.cfg" && systemctl is-failed -q esp-grub-stub-guard.service; then pass "it is not put back, and the guard's service has failed"
else fail "with the filesystem gone: service $(systemctl show -p ActiveState --value esp-grub-stub-guard.service), stub: $(head -1 "$STUB")"; fi
out=$("$REBASE" "$WORK/stub-A" 2>&1); rc=$?
if [ "$rc" -eq 0 ] && stays "$WORK/stub-A" && overwrite_and_wait; then pass "after rebaseline with a good stub the guard works again"
else fail "rebaseline after the failure: exit $rc, $out"; fi

echo "== 7. running install.sh again =="
quiet; out=$(bash "$REPO/boot-guards/install.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then pass "second install.sh exit 0"; else fail "second install.sh exit $rc: $out"; fi
if systemctl is-active -q esp-grub-stub-guard.path && [ ! -e "$UNITS/esp-grub-stub-guard.timer" ] && cmp -s "$REF" "$WORK/stub-A"; then
    pass "same state after the re-run"
else
    fail "state changed after the re-run"
fi
if overwrite_and_wait; then pass "guard still restores after the re-run"; else fail "guard dead after the re-run"; fi

echo "== 8. --uninstall =="
if [ -f /usr/local/share/man/man8/restore-esp-grub-stub.sh.8 ]; then pass "the man pages came with the guards"; else fail "no man page installed"; fi
quiet; out=$(bash "$REPO/boot-guards/install.sh" --uninstall 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then pass "--uninstall exit 0"; else fail "--uninstall exit $rc: $out"; fi
left=$(ls -d "$UNITS"/esp-grub-stub-guard* "$UNITS"/clean-stale-efi-entries.service \
          /usr/local/sbin/restore-esp-grub-stub.sh /usr/local/sbin/uboot-efivar.py \
          /usr/local/share/man/man8/{restore-esp-grub-stub.sh,uboot-efivar.py}.8 2>/dev/null)
if [ -z "$left" ]; then pass "nothing left installed"; else fail "left behind: $left"; fi
cat "$WORK/full.cfg" > "$STUB"
if stays "$WORK/full.cfg"; then pass "after --uninstall, nothing restores the stub"
else fail "something still restored the stub after --uninstall"; fi
out=$(bash "$REPO/boot-guards/install.sh" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ ! -e "$UNITS/esp-grub-stub-guard.path" ] && cmp -s "$STUB" "$WORK/full.cfg"; then
    pass "installing with a full grub.cfg in the stub's place: no stub guard, and exit 1"
else fail "install.sh over a full grub.cfg: exit $rc, $out"; fi
if [ "$(own_stub)" = "$OWN" ]; then pass "this machine's own EFI partition: untouched"
else fail "the stub on this machine's own EFI partition CHANGED: $(own_stub)"; fi

echo
echo "boot-guards-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
