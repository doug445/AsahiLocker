#!/usr/bin/env bash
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
# luks-fetch-cache-test.sh — the fastfetch readout never hangs on a drive that
# does not answer.
#
# Some USB sticks and card readers have a fake CD-ROM that lets every read time
# out. Up to 5.0.0 luks-fetch-cache let blkid read it, and the stuck blkid kept
# the lock, so that every later run was stuck as well.
#
# What it proves:
#   1. an optical drive is never handed to blkid, and blkid is never run
#      without a device, which would make it read them all
#   2. blkid does not inherit the lock
#   3. behind a lock that is never released, a line for fastfetch comes from
#      the cache, however old, and a full run goes on by itself, both in less
#      than the 5 seconds fastfetch waits
#   4. "N-" gives every volume from line N on, and the config that asks for it
#      has no limit; one module per line still says how many do not fit
#   5. without root, the cache is served at once, whatever its age
#
# lsblk, blkid and cryptsetup are stand-ins: no root, no device. The same was
# seen once on a real kernel, with a CD-ROM of the scsi_debug module that drops
# every command (docs/TESTED-SYSTEMS.md).
#
# Another version of the script can be given: luks-fetch-cache-test.sh FILE
# ============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT=${1:-$REPO/extras/bin/luks-fetch-cache}
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/asahilocker-fetch-test.XXXXXX")
HOLDER=""
trap '[ -z "$HOLDER" ] || kill "$HOLDER" 2>/dev/null; rm -rf "$WORK"' EXIT

# The lock is in /run, which needs root: a copy of the script with it here.
sed "s|^LOCK=.*|LOCK=$WORK/lock|" "$SCRIPT" > "$WORK/luks-fetch-cache"
grep -qxF "LOCK=$WORK/lock" "$WORK/luks-fetch-cache" || { echo "cannot move the lock of $SCRIPT"; exit 1; }
chmod 755 "$WORK/luks-fetch-cache"

mkdir "$WORK/bin"
cat > "$WORK/bin/lsblk" <<'STUB'
#!/bin/bash
[ -e "$WORK/no-devices" ] || printf 'disk /dev/tst0\npart /dev/tst0p1\nrom /dev/sr0\n'
STUB
cat > "$WORK/bin/blkid" <<'STUB'
#!/bin/bash
echo "$*" >> "$WORK/blkid.log"
for fd in /proc/$$/fd/*; do [ "$(readlink "$fd")" != "$WORK/lock" ] || echo "$*" >> "$WORK/has-lock"; done
case "$*" in
    *value*tst0p1*) echo crypto_LUKS ;;
    *TYPE=crypto_LUKS*) echo /dev/tst0p1 ;;
esac
STUB
cat > "$WORK/bin/cryptsetup" <<'STUB'
#!/bin/bash
[ "$1" = luksDump ] || { echo 00000000-0000-4000-8000-000000000001; exit 0; }
printf 'Version:       \t2\n\tPBKDF:      argon2id\n\tTime cost:  10\n\tMemory:     4194304\n\tThreads:    4\n\tAF hash:    sha512\n'
STUB
cat > "$WORK/bin/id" <<'STUB'
#!/bin/bash
echo "${TEST_UID:-0}"
STUB
chmod 755 "$WORK"/bin/*
export WORK PATH="$WORK/bin:$PATH" LUKS_FETCH_CACHE="$WORK/cache" LUKS_FETCH_CONFIG=/nonexistent
WANT='tst0p1     LUKS2 argon2id, 4 GiB, 4 threads, t=10, sha512'

echo "== 1. what blkid is asked =="
out=$("$WORK/luks-fetch-cache" 2>&1)
if [ "$out" = "$WANT" ]; then pass "the volume is shown"; else fail "wrong output: $out"; fi
if [ -s "$WORK/blkid.log" ] && ! grep -q /dev/sr0 "$WORK/blkid.log"; then pass "the optical drive is not read"; else fail "blkid was given the optical drive"; fi
if ! grep -qv /dev/ "$WORK/blkid.log"; then pass "blkid always gets a device"; else fail "blkid was left to read every device: $(grep -v /dev/ "$WORK/blkid.log" | head -1)"; fi
: > "$WORK/blkid.log"; touch "$WORK/no-devices"
"$WORK/luks-fetch-cache" >/dev/null 2>&1; rm "$WORK/no-devices"
if [ ! -s "$WORK/blkid.log" ]; then pass "without devices, blkid is not run"; else fail "without devices, blkid was run: $(head -1 "$WORK/blkid.log")"; fi

echo "== 2. the lock =="
if [ ! -e "$WORK/has-lock" ]; then pass "blkid does not hold the lock"; else fail "blkid inherited the lock"; fi

echo "== 3. behind a lock that is never released =="
( exec 9>"$WORK/lock"; flock 9; touch "$WORK/held"; exec sleep 60 ) & HOLDER=$!
for _ in $(seq 50); do [ -e "$WORK/held" ] && break; sleep 0.1; done
[ -e "$WORK/held" ] || fail "the test could not take the lock"
echo "old        cached line" > "$WORK/cache"; touch -d '3 hours ago' "$WORK/cache"
run() { local t=$EPOCHREALTIME; out=$(timeout 10 "$WORK/luks-fetch-cache" "$@" 2>&1); rc=$?; ms=$(( (${EPOCHREALTIME/[.,]/} - ${t/[.,]/}) / 1000 )); }
run 1
if [ "$rc" -eq 0 ] && [ "$ms" -lt 5000 ] && [ "$out" = "old        cached line" ]; then pass "line 1 comes from the old cache (${ms} ms)"
else fail "line 1: exit $rc after ${ms} ms, '$out'"; fi
run
if [ "$rc" -eq 0 ] && [ "$ms" -lt 5000 ] && [ "$out" = "$WANT" ]; then pass "a full run goes on without the lock (${ms} ms)"
else fail "full run: exit $rc after ${ms} ms, '$out'"; fi

kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; HOLDER=""

echo "== 4. as many lines as there are volumes =="
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: '$2'"; fi; }
export TEST_UID=1000 LUKS_FETCH_CONFIG="$WORK/config.jsonc"
seq -f 'vol%g' 12 > "$WORK/cache"; touch -d '3 days ago' "$WORK/cache"
cat > "$WORK/config.jsonc" <<'CONF'
{ "modules": [ // two modules, any number of volumes
  { "type": "command", "key": "Disk", "text": "luks-fetch-cache 1" },
  { "type": "command", "key": " ", "splitLines": true, "text": "luks-fetch-cache 2-" }, ] }
CONF
# python3 reads the config. Without it the indent is that of "Disk Encryption: ".
PY=1; PAD=6; command -v python3 >/dev/null 2>&1 || { PY=0; PAD=17; }
IND=$(printf '%*s' "$PAD" '')
check "line 1 is the first volume, without a count" "$("$WORK/luks-fetch-cache" 1)" vol1
check "2- is all the others, indented" "$("$WORK/luks-fetch-cache" 2-)" "$(seq -f "${IND}vol%g" 2 12)"
echo vol1 > "$WORK/cache"
check "2- is nothing with one volume" "$("$WORK/luks-fetch-cache" 2-)" ""
seq -f 'vol%g' 12 > "$WORK/cache"
sed -i 's/, "splitLines": true//; s/2-"/2"/' "$WORK/config.jsonc"
if [ "$PY" -eq 1 ]; then check "one module per line: the last says what is missing" "$("$WORK/luks-fetch-cache" 2)" "${IND}vol2  (+10 more)"
else echo "  SKIP: no python3, so the modules are not counted"; fi
"$WORK/luks-fetch-cache" 2-3 >/dev/null 2>&1; check "an unknown argument is refused" $? 2

echo "== 5. without root =="
: > "$WORK/blkid.log"; run 1
if [ "$out" = vol1 ] && [ "$ms" -lt 1500 ] && [ ! -s "$WORK/blkid.log" ]; then pass "an old cache is served at once, without a scan (${ms} ms)"
else fail "exit $rc after ${ms} ms, '$out'"; fi
RULES=$REPO/extras/udev/90-luks-fetch-cache.rules
if udevadm verify --help >/dev/null 2>&1; then
    if udevadm verify "$RULES" >/dev/null 2>&1; then pass "udev accepts the rule"; else fail "udevadm verify: $(udevadm verify "$RULES" 2>&1 | head -2)"; fi
else echo "  SKIP: no udevadm verify here"; fi
if grep -q 'restart luks-fetch-cache.service' "$RULES" && [ -e "$REPO/extras/systemd/luks-fetch-cache.service" ]; then pass "the rule restarts the service that is installed"; else fail "the rule and the service do not match"; fi

echo
echo "luks-fetch-cache-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
