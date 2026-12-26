# Boot guards

Two small guards that keep an encrypted Fedora Asahi box booting. Install on the
running system (encrypted or not):

```bash
sudo ./AsahiLocker/boot-guards/install.sh
sudo ./AsahiLocker/boot-guards/install.sh --uninstall
```

It installs a man page for each of the four commands too: `man restore-esp-grub-stub.sh`,
`esp-grub-stub-rebaseline`, `clean-stale-efi-entries.sh` and `uboot-efivar.py`.

## esp-grub-stub-guard

`/boot/efi/EFI/fedora/grub.cfg` on Asahi is a three- or four-line **stub** that finds
`/boot` by UUID and chainloads the real `grub.cfg` from there:

```
search --no-floppy --root-dev-only --fs-uuid --set=dev <BOOT_UUID>
set prefix=($dev)/grub2
export $prefix
configfile $prefix/grub.cfg
```

Plenty of guides — and the muscle memory of anyone who has used GRUB on a PC —
say to run `grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg`. On Asahi that
replaces the stub with a **full generated config**, which on an encrypted root
does not know how to reach `/boot`, and you land at a `rescue>` prompt.
Fedora's `grub2-mkconfig` does refuse to overwrite the stub, but it looks for
it at `EFI/$ID/grub.cfg`, where `$ID` comes from `/etc/os-release`. On Fedora
Asahi Remix `ID` is `fedora-asahi-remix` and the stub lives in `EFI/fedora`,
so that check never fires.

Fedora's own package can do it too. On the official Fedora Asahi Remix 45
image, `/usr/lib/efi/grub2/<version>/EFI/fedora/grub.cfg` is a stub written
when the image was built: it names the build machine's `/boot` UUID and a
prefix inside its build directory. The `grub2-efi-aa64` scriptlet copies that
file over the ESP stub, so `dnf reinstall grub2-efi-aa64`, a common first step
when GRUB misbehaves, leaves a stub that points at a filesystem the Mac does
not have. Seen in the test VM on 2026-11-27: the guard put the right stub
back and kept the image's as `grub.cfg.broken.*`. A grub2
version update rewrites that file from the running system, which is why an
install that has had one (like the M2 Max this was checked on) is not affected.

The guard puts the stub back **as soon as anything overwrites it**. A systemd
path unit watches the stub's directory and starts the guard when a write there
is closed; the guard compares the stub's sha512 with the one it recorded, and
logs what it does (`journalctl -t esp-grub-stub-guard`). It also runs once at
every boot, for anything written while this system was not running. When the
stub is not the recorded one any more:

| What the stub is now | What the guard does |
|---|---|
| A stub that loads `grub.cfg` from **this system's `/boot`**: you moved `/boot`, or made it anew, and changed the stub to match, or a GRUB update rewrote it | Leaves it, and records it as the known-good one. The one before is kept as `/root/grub-esp-stub.cfg.known-good.prev` |
| Anything else: a full config, a stub for another filesystem, half a file, no file | Puts the recorded one back, and keeps the other as `grub.cfg.broken.<time>` (the five newest) |
| Anything else, and the recorded stub names a filesystem this Mac no longer has | Nothing: putting that one back would not boot either. The service fails, so `systemctl --failed` shows it |

Up to 4.2.2 it put the recorded one back every time, also over a stub you had
changed to follow a moved `/boot`, and also when that filesystem was gone.

A write seldom comes alone. `grub2-mkconfig -o` writes `grub.cfg.new` first and
the stub a moment later, and a GRUB and shim update writes eight files, while
systemd does not report a write that lands when the guard is already running.
So the guard keeps looking, twenty times a second, until the stub has been
right for a second. A reboot in that second stops it only after one last look:
in the test VM `grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg && reboot`
comes back up on the right stub. There a real `grub2-mkconfig` was undone 14 to
22 ms after its write closed, and a lone overwrite after 40 to 53 ms. Up to
4.2.2 a write that landed while the guard was running was missed, and after
five writes in ten seconds systemd's start limit switched the guard off until
the next boot. It is also on guard in the special boot that installs offline
updates, the way Discover does.

It watches the directory, not the file, for a reason measured on Fedora Asahi
Remix 45 with SELinux enforcing: the policy does not let systemd read files on
the EFI partition, so a path unit pointed at `grub.cfg` is refused its watch,
falls back to waiting for the file to be *created*, and never sees an
overwrite. The audit log shows the denial (`avc: denied { read } ...
comm="systemd" name="grub.cfg"`). A watch on the directory is allowed, and a
write to another file there (a GRUB or shim update) costs that second of
looking and changes nothing.

Releases up to 3.1.0 used a timer that looked every 60 seconds, which left up
to a minute in which a reboot would land on the overwritten file. Installing
this release over one of those removes the timer.

The recorded copy is made **from your own machine** at install time — the stub
embeds your `/boot` filesystem UUID, so it cannot be shipped. It lives at
`/root/grub-esp-stub.cfg.known-good` with its hash in `/root/grub-esp-stub.sha512`.

### Changing the stub on purpose

Once `/etc/fstab` mounts the new filesystem at `/boot`, just change the stub:
the guard sees that it loads this system's `/boot`, and records it. To point it
at any other filesystem, write the new stub to a file and hand it over, because
an edit in place would be undone:

```bash
sudo /usr/local/sbin/esp-grub-stub-rebaseline NEW-STUB    # puts it in place, and records it
```

Without a file it records the stub that is in place now. If the guard has
undone an edit of yours, it says so, and names the copy to give it. It refuses
a file longer than 40 lines (a full config, the exact broken state you would
not want pinned), one that is not a stub, and a stub for a UUID that no
filesystem on this Mac has. `--force` overrides that.

## clean-stale-efi-entries

U-Boot registers an EFI boot entry for every `shim.efi` it discovers on
removable media — every Fedora installer USB you have ever booted. They
persist after you unplug the drive and produce `can't find boot XXXX` errors
on the U-Boot screen at every boot.

**Where they persist is the whole point.** U-Boot is the firmware here, and it
keeps its non-volatile EFI variables — `Boot####`, `BootOrder` — in one file on
the EFI System Partition: `ubootefi.var` (`lib/efi_loader/efi_var_file.c`). It
reads the file at boot and writes it only from its own boot-time code. What
Linux sees through efivarfs is U-Boot's in-memory runtime copy, and a write to
it — `efibootmgr -B`, `efibootmgr -c` — stops there (`efi_set_variable_runtime`;
the Kconfig help for `EFI_RT_VOLATILE_STORE` says it plainly: *"The OS will be
responsible for syncing the RAM contents to the file, otherwise any changes made
during runtime won't persist reboots"*). Earlier releases of this guard ran
`efibootmgr -B` once per boot, logged *deleted*, and the entries were back the
next boot.

Now the guard edits the file. `uboot-efivar.py` parses it with U-Boot's own
layout (`include/efi_variable.h`: a header with magic, length and CRC32; then
entries of data length, attributes, time, vendor GUID, UTF-16 name, data),
decodes each `Boot####` load option's device path, drops every entry whose GPT
partition GUID is on no attached disk, takes the number out of `BootOrder`,
recomputes the CRC, writes the file atomically and keeps the previous one
beside it (`ubootefi.var.bak-<time>`). Then `efibootmgr -B` runs on the
runtime copy too, so the running system agrees with the file. On real UEFI
firmware (no `ubootefi.var`) efibootmgr is the persistent store and is all
that runs. Only entries that encode a `GPT,<uuid>` device path are considered;
`VenHw` entries (U-Boot's auto NVMe/USB enumeration) and file paths without a
partition GUID are left alone.

```bash
journalctl -t clean-stale-efi                       # what it removed
sudo /usr/local/sbin/uboot-efivar.py list           # every variable in the file, entries decoded
sudo /usr/local/sbin/uboot-efivar.py stale          # what the next run would remove
sudo /usr/local/sbin/uboot-efivar.py --dry-run prune-stale
sudo /usr/local/sbin/uboot-efivar.py remove 0006    # one entry, by number
```

A file U-Boot cannot parse is not a brick: it starts with no variables and
boots the default loader on the stub's own ESP (`EFI/BOOT/BOOTAA64.EFI`), and
shim's fallback re-registers the entry at that boot. The tool never writes a
file it cannot read back, and `tests/uboot-efivar-test.sh` builds one in
U-Boot's layout and takes it through the whole sequence.
