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
# extras/install.sh — disk-encryption status readout for fastfetch (optional)
# ============================================================================
# Installs luks-fetch-cache: prints an aligned one-line-per-volume summary of
# every LUKS and BitLocker volume attached to the box (KDF, cipher, key size,
# protector types). No key material is ever exposed — only public header
# metadata from `cryptsetup luksDump` / `bitlkDump`.
#
#     sudo ./extras/install.sh              # install, with the udev rule that keeps it current
#     sudo ./extras/install.sh --uninstall
#
# After installing, add this to ~/.config/fastfetch/config.jsonc:
#
#   { "type": "command", "key": "Disk Encryption", "text": "luks-fetch-cache 1" },
#   { "type": "command", "key": " ", "splitLines": true, "text": "luks-fetch-cache 2-" }
#
# The second one shows every volume after the first, however many there are. It
# needs fastfetch 2.56 or later; for an older one, see extras/README.md. The
# script reads this config back for its layout: the key, keyWidth and separator
# set the indent of the continuation lines, so rename the key freely.
# ============================================================================
set -uo pipefail

CP=/usr/bin/cp; RM=/usr/bin/rm; CHMOD=/usr/bin/chmod; MKDIR=/usr/bin/mkdir
SYSTEMCTL=/usr/bin/systemctl; UDEVADM=/usr/bin/udevadm
G='\033[0;32m'; Y='\033[1;33m'; RED='\033[0;31m'; B='\033[1m'; N='\033[0m'
ok(){ echo -e "  ${G}[ok]${N} $*"; }; warn(){ echo -e "  ${Y}[warn]${N} $*"; }; err(){ echo -e "  ${RED}[fail]${N} $*"; }

# Strict arguments: anything unrecognised used to fall through to a full
# install, so "install.sh --help", or a mistyped --uninstall, installed.
case "${1:-}" in
    ""|--uninstall) ;;
    -h|--help)
        /usr/bin/sed -n '/^# extras\/install.sh —/,/^# set the indent/p' "${BASH_SOURCE[0]}" | /usr/bin/sed 's/^# \{0,1\}//'
        exit 0 ;;
    *) err "unknown option: $1 (no argument installs; --uninstall removes; --help)"; exit 2 ;;
esac
[ "$#" -le 1 ] || { err "unexpected argument: $2"; exit 2; }

[ "$(id -u)" -eq 0 ] || { err "run as root: sudo $0"; exit 1; }
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN=/usr/local/bin
UNITS=/etc/systemd/system
RULE=/etc/udev/rules.d/90-luks-fetch-cache.rules
# Up to 5.2.0 a timer renewed the cache every 15 minutes.
drop_timer(){
    [ -e "$UNITS/luks-fetch-cache.timer" ] || return 0
    "$SYSTEMCTL" disable --now luks-fetch-cache.timer >/dev/null 2>&1
    "$RM" -f "$UNITS/luks-fetch-cache.timer"
}

if [ "${1:-}" = "--uninstall" ]; then
    "$RM" -f "$RULE"; "$UDEVADM" control --reload 2>/dev/null
    drop_timer
    "$SYSTEMCTL" disable --now luks-fetch-cache.service >/dev/null 2>&1
    "$RM" -f "$UNITS/luks-fetch-cache.service"
    "$RM" -f "$BIN/luks-fetch-cache" /var/cache/luks-fetch.txt
    [ ! -x "$HERE/../man/install.sh" ] || "$HERE/../man/install.sh" --uninstall luks-fetch-cache
    "$SYSTEMCTL" daemon-reload
    ok "luks-fetch-cache removed"
    exit 0
fi

echo -e "${B}Installing luks-fetch-cache...${N}"
"$MKDIR" -p "$BIN"
"$CP" -f "$HERE/bin/luks-fetch-cache" "$BIN/luks-fetch-cache" && "$CHMOD" 0755 "$BIN/luks-fetch-cache" \
    && ok "installed $BIN/luks-fetch-cache" || { err "install failed"; exit 1; }
if [ ! -x "$HERE/../man/install.sh" ] || ! "$HERE/../man/install.sh" luks-fetch-cache; then
    warn "the man page was not installed"
fi
"$CP" -f "$HERE/systemd/luks-fetch-cache.service" "$UNITS/"
drop_timer
"$SYSTEMCTL" daemon-reload
# An early version was enabled by itself. The rule starts it now, at boot as well.
"$SYSTEMCTL" disable luks-fetch-cache.service >/dev/null 2>&1
if "$CP" -f "$HERE/udev/90-luks-fetch-cache.rules" "$RULE" && "$UDEVADM" control --reload; then
    ok "installed $RULE (renews the readout whenever a drive comes, goes or changes)"
else
    warn "could not install $RULE: the readout will not follow the drives"
fi
"$SYSTEMCTL" start luks-fetch-cache.service || warn "luks-fetch-cache.service failed"

echo
echo -e "${B}Current readout:${N}"
"$BIN/luks-fetch-cache" | /usr/bin/sed 's/^/    /'
