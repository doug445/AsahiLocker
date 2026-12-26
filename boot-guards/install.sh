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
# boot-guards/install.sh — install the two Asahi boot guards
# ============================================================================
# Run ON THE INSTALLED SYSTEM (encrypted or not), as root:
#     sudo ./boot-guards/install.sh
#
# Installs:
#   1. esp-grub-stub-guard   — pins /boot/efi/EFI/fedora/grub.cfg to the small
#      chainload stub, so a stray `grub2-mkconfig -o <ESP path>` cannot replace
#      it with a full config that has no idea how to cryptomount an encrypted
#      root. Baseline is generated FROM YOUR OWN CURRENT STUB at install time.
#      A systemd path unit restores the stub the moment a write to it is
#      closed, and the service checks it once more at every boot. A stub that
#      was changed to follow a new /boot is kept and recorded instead. (Up to
#      3.1.0 this was a timer that looked every 60 seconds; installing over
#      such a release replaces the timer.)
#   2. clean-stale-efi-entries — deletes EFI boot entries whose GPT partition is
#      no longer attached. U-Boot on Asahi auto-registers an entry for every
#      shim.efi it finds on removable media, and they linger after you unplug the
#      installer USB, producing "can't find boot XXXX" noise at every boot.
#      Under U-Boot the entries live in ubootefi.var on the ESP, which a runtime
#      efibootmgr delete never reaches; uboot-efivar.py edits that file.
#
# Idempotent — safe to re-run. Uninstall with ./install.sh --uninstall
# All tools called by absolute path (immune to shell aliases like cp='cp -i').
# ============================================================================
set -uo pipefail

CP=/usr/bin/cp; RM=/usr/bin/rm; MKDIR=/usr/bin/mkdir; CHMOD=/usr/bin/chmod
SYSTEMCTL=/usr/bin/systemctl

G='\033[0;32m'; Y='\033[1;33m'; RED='\033[0;31m'; B='\033[1m'; N='\033[0m'
ok(){   echo -e "  ${G}[ok]${N} $*"; }
warn(){ echo -e "  ${Y}[warn]${N} $*"; }
err(){  echo -e "  ${RED}[fail]${N} $*"; }

# Strict arguments: anything unrecognised used to fall through to a full
# install, so "install.sh --help", or a mistyped --uninstall, installed.
case "${1:-}" in
    ""|--uninstall) ;;
    -h|--help)
        /usr/bin/sed -n '/^# boot-guards\/install.sh —/,/^# All tools called by absolute path/p' "${BASH_SOURCE[0]}" | /usr/bin/sed 's/^# \{0,1\}//'
        exit 0 ;;
    *) err "unknown option: $1 (no argument installs; --uninstall removes; --help)"; exit 2 ;;
esac
[ "$#" -le 1 ] || { err "unexpected argument: $2"; exit 2; }

[ "$(id -u)" -eq 0 ] || { err "run as root: sudo $0"; exit 1; }

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SBIN=/usr/local/sbin
UNITS=/etc/systemd/system
# The ESP's vendor directory is whichever holds this arch's GRUB or shim — on
# Fedora Asahi Remix that is EFI/fedora, while os-release says
# ID=fedora-asahi-remix. Never take a distro name for it.
esp_grub_cfg() {
    local d
    for d in /boot/efi/EFI/*/; do
        case "$(basename "$d")" in [Bb][Oo][Oo][Tt]) continue ;; esac
        if compgen -G "${d}grub*.efi" >/dev/null 2>&1 || compgen -G "${d}shim*.efi" >/dev/null 2>&1; then
            echo "${d}grub.cfg"; return 0
        fi
    done
    echo /boot/efi/EFI/fedora/grub.cfg
}
ESP=${ESP_GRUB_CFG:-$(esp_grub_cfg)}
REF=/root/grub-esp-stub.cfg.known-good

# ─── Uninstall ──────────────────────────────────────────────────────────────
if [ "${1:-}" = "--uninstall" ]; then
    echo -e "${B}Removing Asahi boot guards...${N}"
    # .timer: what releases up to 3.1.0 installed in place of the .path unit.
    for u in esp-grub-stub-guard.path esp-grub-stub-guard.timer esp-grub-stub-guard.service clean-stale-efi-entries.service; do
        "$SYSTEMCTL" disable --now "$u" >/dev/null 2>&1
        "$RM" -f "$UNITS/$u"
    done
    "$RM" -rf "$UNITS/esp-grub-stub-guard.service.d" "$UNITS/esp-grub-stub-guard.path.d"
    "$RM" -f "$SBIN/restore-esp-grub-stub.sh" "$SBIN/clean-stale-efi-entries.sh" "$SBIN/esp-grub-stub-rebaseline" "$SBIN/uboot-efivar.py"
    [ ! -x "$HERE/../man/install.sh" ] || "$HERE/../man/install.sh" --uninstall boot-guards
    "$SYSTEMCTL" daemon-reload
    ok "boot guards removed (baseline files in /root left in place)"
    exit 0
fi

echo -e "${B}Installing Asahi boot guards...${N}"

# ─── Sanity: is this actually an EFI/Asahi-shaped system? ───────────────────
[ -d /sys/firmware/efi ] || warn "no /sys/firmware/efi — EFI-entry cleanup will no-op"

# ─── 1. Scripts ─────────────────────────────────────────────────────────────
"$MKDIR" -p "$SBIN"
for s in restore-esp-grub-stub.sh clean-stale-efi-entries.sh esp-grub-stub-rebaseline uboot-efivar.py; do
    "$CP" -f "$HERE/bin/$s" "$SBIN/$s" && "$CHMOD" 0755 "$SBIN/$s" \
        && ok "installed $SBIN/$s" || { err "could not install $s"; exit 1; }
done

# The pages are a convenience: without them the guards work all the same.
if [ ! -x "$HERE/../man/install.sh" ] || ! "$HERE/../man/install.sh" boot-guards; then
    warn "the man pages were not installed"
fi

# ─── 2. Baseline the ESP stub FROM THIS MACHINE ─────────────────────────────
# The stub embeds this box's own /boot filesystem UUID, so it is recorded here
# rather than shipped. The tool refuses a full generated config, and a stub for
# a filesystem this Mac does not have; what it says on a re-run about a change
# the guard has undone is worth reading too.
SKIP_STUB=1; RC=0
if [ -f "$ESP" ]; then
    if ESP_GRUB_CFG="$ESP" "$SBIN/esp-grub-stub-rebaseline" 2>&1 | /usr/bin/sed 's/^/       /'; then
        ok "baselined ESP stub -> $REF"
        SKIP_STUB=0
    elif /usr/bin/cmp -s "$ESP" "$REF"; then
        warn "the stub is the one recorded before, and stays that; read what is said about it above"
        SKIP_STUB=0
    else
        err "The stub in the ESP is not one to keep (above): this Mac may not boot. Put a"
        err "  good one there (docs/RECOVERY.md, 'the ESP stub was overwritten'), then re-run"
        err "  this installer. Skipping esp-grub-stub-guard; continuing with the EFI-entry cleaner."
        RC=1
    fi
else
    warn "$ESP not found — skipping esp-grub-stub-guard (not a Fedora EFI layout?)"
fi

# ─── 3. Units ───────────────────────────────────────────────────────────────
"$CP" -f "$HERE/systemd/clean-stale-efi-entries.service" "$UNITS/" && ok "installed clean-stale-efi-entries.service"
if [ "$SKIP_STUB" -eq 0 ]; then
    # Up to 3.1.0 the guard was a timer that looked every 60 seconds. The path
    # unit below replaces it; a timer left enabled would only add the polling
    # back.
    if [ -e "$UNITS/esp-grub-stub-guard.timer" ]; then
        "$SYSTEMCTL" disable --now esp-grub-stub-guard.timer >/dev/null 2>&1
        "$RM" -f "$UNITS/esp-grub-stub-guard.timer"
        ok "removed esp-grub-stub-guard.timer (the 60-second check of 3.1.0 and earlier)"
    fi
    "$CP" -f "$HERE/systemd/esp-grub-stub-guard.service" "$UNITS/"
    "$CP" -f "$HERE/systemd/esp-grub-stub-guard.path"    "$UNITS/"
    # The shipped units name Fedora's EFI/fedora. This box's stub was found
    # above and may live elsewhere; point both units at it, or the path unit
    # watches a directory that never changes and the guard is installed,
    # enabled and inert. The path unit watches the stub's DIRECTORY: SELinux
    # refuses systemd a watch on the file itself (see the .path unit).
    # The service is also told the file outright, so the guard compares and
    # restores the very file that was baselined here rather than looking for
    # it again at run time.
    "$MKDIR" -p "$UNITS/esp-grub-stub-guard.service.d" "$UNITS/esp-grub-stub-guard.path.d"
    printf '[Unit]\nConditionPathIsDirectory=\nConditionPathIsDirectory=%s\n\n[Service]\nEnvironment="ESP_GRUB_CFG=%s"\n' "${ESP%/*}" "$ESP" \
        > "$UNITS/esp-grub-stub-guard.service.d/esp-path.conf"
    printf '[Path]\nPathChanged=\nPathChanged=%s\n' "${ESP%/*}" \
        > "$UNITS/esp-grub-stub-guard.path.d/esp-path.conf"
    ok "installed esp-grub-stub-guard.path + .service (watching $ESP)"
fi
"$SYSTEMCTL" daemon-reload

# ─── 4. Enable ──────────────────────────────────────────────────────────────
"$SYSTEMCTL" enable --now clean-stale-efi-entries.service >/dev/null 2>&1 \
    && ok "enabled clean-stale-efi-entries.service" \
    || warn "could not enable clean-stale-efi-entries.service"
if [ "$SKIP_STUB" -eq 0 ]; then
    # restart, not enable --now: on a re-install the path unit is already
    # running, and it must pick up the directory written into its drop-in.
    "$SYSTEMCTL" enable esp-grub-stub-guard.path >/dev/null 2>&1 \
        && "$SYSTEMCTL" restart esp-grub-stub-guard.path >/dev/null 2>&1 \
        && ok "enabled esp-grub-stub-guard.path (restores the stub as soon as it is written)" \
        || warn "could not enable esp-grub-stub-guard.path"
    "$SYSTEMCTL" enable esp-grub-stub-guard.service >/dev/null 2>&1 \
        && ok "enabled esp-grub-stub-guard.service (one more check at every boot)" \
        || warn "could not enable esp-grub-stub-guard.service"
fi

echo
echo -e "${B}Done.${N} Check with:"
echo "    systemctl status clean-stale-efi-entries.service"
echo "    systemctl status esp-grub-stub-guard.path"
echo "    journalctl -t esp-grub-stub-guard -t clean-stale-efi"
echo
echo "If you ever change the ESP stub on purpose, give the new one to this, as a file:"
echo "    sudo $SBIN/esp-grub-stub-rebaseline NEW-STUB"
[ "$RC" -eq 0 ] || err "The stub guard is NOT installed; see above."
exit "$RC"
