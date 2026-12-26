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
# man/install.sh — install the man pages
# ============================================================================
# The other installers and post-encryption-setup.sh call this for the pages of
# what they install. Run it yourself to have every page at once, or to take
# them away again:
#
#     sudo ./man/install.sh                      every page
#     sudo ./man/install.sh GROUP...             the pages of these parts only
#     sudo ./man/install.sh --uninstall [GROUP...]
#
# GROUP is one of: commands boot-guards luks-fetch-cache boot-tripwire
# kbd-backlight. "commands" is everything in bin/. Start with: man asahilocker
# Without installing anything, a page can be read with: man ./man/luks-deploy.sh.8
# ============================================================================
set -uo pipefail

INSTALL=/usr/bin/install; RM=/usr/bin/rm
G='\033[0;32m'; RED='\033[0;31m'; N='\033[0m'
ok(){ echo -e "  ${G}[ok]${N} $*"; }; err(){ echo -e "  ${RED}[fail]${N} $*" >&2; }

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# ASAHILOCKER_MANDIR is for tests/man-test.sh, and for a prefix of your own.
DEST=${ASAHILOCKER_MANDIR:-/usr/local/share/man}
GROUPS_ALL="commands boot-guards luks-fetch-cache boot-tripwire kbd-backlight"

pages() {
    case "$1" in
        commands)         echo "asahilocker.8 luks-deploy.sh.8 luks-mount.sh.8 luks-tune.sh.8 ram-rescue.sh.8 post-encryption-setup.sh.8 save-luks-recovery-bundle.sh.8" ;;
        boot-guards)      echo "restore-esp-grub-stub.sh.8 esp-grub-stub-rebaseline.8 clean-stale-efi-entries.sh.8 uboot-efivar.py.8" ;;
        luks-fetch-cache) echo "luks-fetch-cache.1" ;;
        boot-tripwire)    echo "asahilocker-boot-tripwire.8" ;;
        kbd-backlight)    echo "asahi-kbd-backlight.8" ;;
        *) return 1 ;;
    esac
}

UNINSTALL=0; WANT=()
for a in "$@"; do
    case "$a" in
        --uninstall) UNINSTALL=1 ;;
        -h|--help)
            /usr/bin/sed -n '/^# man\/install.sh —/,/^# Without installing/p' "${BASH_SOURCE[0]}" | /usr/bin/sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) pages "$a" >/dev/null || { err "unknown argument: $a (accepted: $GROUPS_ALL, --uninstall, --help)"; exit 2; }
           WANT+=("$a") ;;
    esac
done
[ -n "${ASAHILOCKER_MANDIR:-}" ] || [ "$(id -u)" -eq 0 ] || { err "run as root: sudo $0"; exit 1; }
# shellcheck disable=SC2206 # a list of words
[ "${#WANT[@]}" -gt 0 ] || WANT=($GROUPS_ALL)

rc=0; n=0
for g in "${WANT[@]}"; do
    for p in $(pages "$g"); do
        to="$DEST/man${p##*.}/$p"
        if [ "$UNINSTALL" -eq 1 ]; then
            "$RM" -f "$to" && n=$((n+1)) || { err "could not remove $to"; rc=1; }
        else
            "$INSTALL" -D -m 0644 "$HERE/$p" "$to" && n=$((n+1)) || { err "could not install $to"; rc=1; }
        fi
    done
done
[ "$n" -eq 0 ] || ok "$n man page(s) $([ "$UNINSTALL" -eq 1 ] && echo "removed from" || echo "installed in") $DEST (${WANT[*]})"
exit "$rc"
