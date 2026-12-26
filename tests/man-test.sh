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
# man-test.sh — the man pages: complete, readable, true to the options the
# commands take, and installed.
#
# What it proves:
#   1. every command has one page, and every page belongs to a command
#   2. groff has nothing to say about a page, whatis can read its NAME line,
#      and the pages it refers to exist
#   3. a page names every long option its command accepts
#   4. man/install.sh puts every page in place and takes it away again, whole
#      or by group, and every installer calls it
#
# No root, no device: it installs into a temporary directory.
# Requires: groff, lexgrog (man-db).
# ============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 1
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }
for c in groff lexgrog; do command -v "$c" >/dev/null || { echo "missing tool: $c (groff, man-db)"; exit 1; }; done
WORK=$(mktemp -d "${TMPDIR:-/tmp}/asahilocker-man-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# page | the script it describes
PAGES=(
  "asahilocker.8|bin/luks-deploy.sh"      # the launcher in the rescue: hands its options on
  "luks-deploy.sh.8|bin/luks-deploy.sh"
  "luks-mount.sh.8|bin/luks-mount.sh"
  "luks-tune.sh.8|bin/luks-tune.sh"
  "ram-rescue.sh.8|bin/ram-rescue.sh"
  "post-encryption-setup.sh.8|bin/post-encryption-setup.sh"
  "save-luks-recovery-bundle.sh.8|bin/save-luks-recovery-bundle.sh"
  "restore-esp-grub-stub.sh.8|boot-guards/bin/restore-esp-grub-stub.sh"
  "esp-grub-stub-rebaseline.8|boot-guards/bin/esp-grub-stub-rebaseline"
  "clean-stale-efi-entries.sh.8|boot-guards/bin/clean-stale-efi-entries.sh"
  "uboot-efivar.py.8|boot-guards/bin/uboot-efivar.py"
  "luks-fetch-cache.1|extras/bin/luks-fetch-cache"
  "asahilocker-boot-tripwire.8|extras/boot-tripwire/asahilocker-boot-tripwire"
  "asahi-kbd-backlight.8|extras/kbd-backlight/install.sh"
)

echo "== 1. one page per command =="
listed=$(printf '%s\n' "${PAGES[@]%%|*}" | sort)
there=$(cd man && ls -- *.[0-9] | sort)
if [ "$listed" = "$there" ]; then pass "the pages are the ones listed here (${#PAGES[@]})"
else fail "man/ and the list in this test differ:"; diff <(echo "$listed") <(echo "$there"); fi
for f in bin/*.sh boot-guards/bin/* extras/bin/* extras/boot-tripwire/asahilocker-boot-tripwire; do
    case "$f" in *.bak|*__pycache__*) continue ;; esac
    if printf '%s\n' "${PAGES[@]#*|}" | grep -qxF "$f"; then pass "$f has a page"; else fail "$f has no page"; fi
done

echo "== 2. and 3. each page =="
for row in "${PAGES[@]}"; do
    p="man/${row%%|*}"; src="${row#*|}"; name="${p#man/}"; sec="${name##*.}"; name="${name%.*}"; bad=""
    out=$(groff -man -ww -Tutf8 -z "$p" 2>&1) || bad+=" [groff failed]"
    [ -z "$out" ] || bad+=" [groff: $out]"
    lexgrog "$p" 2>/dev/null | grep -qF "\"$name - " || bad+=" [whatis cannot read NAME]"
    text=$(sed 's/\\f[BIR]//g; s/\\-/-/g' "$p")
    grep -q "^\.TH ${name^^} $sec " <<< "$text" || bad+=" [.TH is not ${name^^} $sec]"
    while IFS= read -r ref; do        # a page of ours, under the right section
        r="${ref%(*}"; s="${ref##*(}"; s="${s%)}"
        if compgen -G "man/$r.[0-9]" >/dev/null && [ ! -f "man/$r.$s" ]; then bad+=" [refers to $ref]"; fi
    done < <(grep -oE '[a-z][a-z0-9.-]*\([0-9]\)' <<< "$text" | sort -u)
    # The options: case labels in shell, comparisons with argv in Python.
    code=$(grep -vE '^[[:space:]]*#' "$src")
    # (This one also takes apart the arguments of dracut; those are not its own.)
    [ "$src" != extras/kbd-backlight/install.sh ] || code=$(sed -n '/^case "${1:-}" in/,/^esac/p' "$src")
    case "$src" in
        *.py) opts=$(grep -E 'argv\[i\] (==|in) ' <<< "$code" | grep -oE '"--[a-z-]+"' | tr -d '"') ;;
        *)    opts=$(grep -oE '(^[[:space:]]*| in |;; )("")?-?[-a-zA-Z|"]*--[a-z][-a-z|=*]*\)' <<< "$code" | grep -oE -- '--[a-z][a-z-]+') ;;
    esac
    [ "$name" != asahilocker ] || opts=$'--defaults\n--dry-run'
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        grep -qE -- "(^|[^a-z-])$o([^a-z-]|\$)" <<< "$text" || bad+=" [does not mention $o]"
    done < <(sort -u <<< "$opts")
    [ -z "${SHOW_OPTIONS:-}" ] || echo "    $name:" $opts
    if [ -z "$bad" ]; then pass "$p"; else fail "$p:$bad"; fi
done

echo "== 4. installing =="
export ASAHILOCKER_MANDIR="$WORK/man"
out=$(bash man/install.sh 2>&1); rc=$?; bad=""
for p in $there; do cmp -s "man/$p" "$WORK/man/man${p##*.}/$p" || bad+=" $p"; done
if [ "$rc" -eq 0 ] && [ -z "$bad" ]; then pass "man/install.sh installs every page"
else fail "man/install.sh: exit $rc, missing:$bad; $out"; fi
bash man/install.sh --uninstall boot-guards >/dev/null 2>&1
if [ ! -e "$WORK/man/man8/uboot-efivar.py.8" ] && [ -e "$WORK/man/man8/luks-deploy.sh.8" ]; then pass "--uninstall GROUP takes that group only"
else fail "--uninstall boot-guards took the wrong pages"; fi
bash man/install.sh --uninstall >/dev/null 2>&1; left=$(find "$WORK/man" -type f)
if [ -z "$left" ]; then pass "--uninstall leaves nothing"; else fail "left behind: $left"; fi
unset ASAHILOCKER_MANDIR
while read -r f g n; do       # script, group, calls (an install and an uninstall)
    got=$(grep -cE "(man/install\.sh|MAN_INSTALL)\" (--uninstall )?$g( |;|\$)" "$f")
    if [ "$got" -eq "$n" ]; then pass "$f installs the pages of $g"; else fail "$f calls man/install.sh for $g $got times, not $n"; fi
done <<'LIST'
bin/post-encryption-setup.sh commands 1
boot-guards/install.sh boot-guards 2
extras/install.sh luks-fetch-cache 2
extras/boot-tripwire/install.sh boot-tripwire 2
extras/kbd-backlight/install.sh kbd-backlight 2
LIST

echo
echo "man-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
