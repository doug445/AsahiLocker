# Installation Guide

Encrypting the root filesystem of an installed Fedora Asahi Remix system, start
to finish. Budget **60–90 minutes** including the encryption itself.

You do **not** need to reinstall Fedora, repartition, or move your data. The
existing btrfs filesystem is wrapped in a LUKS2 container in place.

---

## Before you begin

### 1. Confirm your system is a candidate

Run this on the installed system:

```bash
lsblk -f
findmnt -no FSTYPE /
```

You need a **btrfs** root, a separate **ext4 `/boot`**, and a **vfat EFI**
partition. That is the standard Fedora Asahi Remix layout, so unless you
customised your install, you are fine. If your root is already `crypto_LUKS`,
you are already encrypted and there is nothing to do.

Two more things have to be right, and the script stops before it encrypts if
one is not:

- **The root is on one partition.** `sudo btrfs filesystem show /` prints one
  `devid` line. If it prints two, see
  [the FAQ](FAQ.md#my-root-is-on-two-partitions).
- **There is room.** `df -h / /boot` shows it. `/boot` needs about 100 MiB: once
  the root is encrypted, every boot image is built anew beside the old one, and
  a 16 MiB backup of the LUKS header goes there. `sudo dnf remove
  --oldinstallonly` takes old kernels off. On the root, have 1 GiB free: to make
  way for the LUKS header, btrfs may have to move its last chunk, which can be
  that large.

### 2. Take a backup — a real one

In-place re-encryption rewrites every sector of the root partition. If it is
interrupted at the wrong moment and the header backup is also lost, the data is
unrecoverable.

"A real backup" means one you have actually browsed or restored from. Verify it:

```bash
borg check /path/to/repo          # if you use borg
# or simply: mount the backup drive and open a few files from it
```

macOS lives on separate APFS partitions and is never touched by this tooling.

### 3. Plug in the charger

The script refuses to start below 50% battery without an explicit override.
Losing power mid-encryption is the main way to lose data here.

### 4. Choose your passphrase now

There is **no TPM on Apple Silicon**, so nothing can auto-unlock the disk for
you — the passphrase (or the optional recovery key the script offers to enroll
during deployment) is the only way in. Forget the passphrase and lose the
recovery key, and the data is gone permanently. Pick something strong that you
will still know in a year, and write it down somewhere physically safe before
you start — not on the machine you are about to encrypt.

---

## Step 1 — Build a Fedora Asahi live USB

> **No USB stick to hand? You do not need one.** The built-in RAM rescue
> encrypts the system you are sitting in, with nothing plugged in and no second
> install: `sudo ./AsahiLocker/bin/ram-rescue.sh build --arm && sudo reboot`,
> then type `asahilocker` at its prompt. It replaces Steps 1 and 2 and the
> partition menus of Step 3; the prompts in
> [What it will ask you](#what-it-will-ask-you) and Steps 4 onward are the
> same. See [RAM-RESCUE.md](RAM-RESCUE.md).

> **If your Mac will not boot the stick**, try `usb start` at the U-Boot prompt
> first — an unpowered, unenumerated port is the usual cause and it looks
> exactly like "this machine cannot boot USB"
> ([LIVE-USB.md](LIVE-USB.md#if-the-usb-will-not-boot)). If it really will not,
> skip this step and Step 2 entirely: a second minimal Asahi install on the
> internal disk is an equally supported place to run the encryption from, and
> Steps 3 onward are unchanged. See
> [SECOND-INSTALL.md](SECOND-INSTALL.md).

You need a bootable **Fedora Asahi** USB. A stock Fedora ISO will not work —
Apple Silicon needs an aarch64 image with the Asahi kernel and firmware.

Full instructions, including build dependencies and the exact commands:
**[LIVE-USB.md](LIVE-USB.md)**

The short version, run from your existing Fedora Asahi install:

```bash
sudo dnf install arch-install-scripts bubblewrap dosfstools e2fsprogs \
                 gdisk mkosi openssl pandoc rsync systemd-container

git clone https://github.com/leifliddy/asahi-fedora-usb.git
cd asahi-fedora-usb

lsblk -o NAME,SIZE,TYPE,MODEL,VENDOR       # identify your USB — NOT nvme0n1

sudo su -                                   # the build script rejects `sudo` on itself
cd /path/to/asahi-fedora-usb                # su - starts in /root
./build.sh -d /dev/sda                      # ← substitute YOUR usb device
```

> **`build.sh` erases the entire target device.** Confirm you have the right one.

The root password on the resulting USB is **`fedora`**.

> **Note for Apple Silicon:** a Mac with only macOS cannot boot USB media at all.
> USB booting works because the Asahi installer already put m1n1 + U-Boot on your
> internal drive. Since you are encrypting an existing Asahi install, that is
> already true for you.

### Copy this tooling onto the USB

Stay in the root shell you built from — no `sudo`:

```bash
./build.sh mount
findmnt mnt_usb          # must print a line; if it prints nothing, stop here
/usr/bin/cp -a /path/to/AsahiLocker mnt_usb/root/
ls mnt_usb/root/AsahiLocker/bin/luks-deploy.sh
sync
./build.sh umount
```

> **Do not put `sudo` in front of `build.sh`.** It refuses to run under
> `sudo`, prints a one-line notice and exits *successfully*. Nothing is
> mounted, and the `cp` then quietly creates `mnt_usb/root/` as an ordinary
> folder on your build machine. The stick boots fine with no AsahiLocker on
> it. The `findmnt` line catches that.

> **Why put it on the USB** rather than run it from the internal disk? Otherwise
> the script sits on the very filesystem it is about to encrypt. On the USB it
> stays readable no matter what happens.
>
> Note the absolute `/usr/bin/cp` — if your shell aliases `cp` to `cp -i`, an
> unnoticed prompt can silently skip files during a recursive copy.

Forgot, or it did not land? You can still fetch it from the internal disk
after booting the live USB — see Step 3.

---

## Step 2 — Boot the live USB

Easiest method: with the USB plugged in, run this **on the installed system**,
then reboot and pick the new entry from the GRUB menu:

```bash
sudo grub2-mkconfig --no-grubenv-update -o /boot/grub2/grub.cfg
```

`--no-grubenv-update` leaves the kernel arguments in your boot entries alone.
Without it Fedora rewrites them from `/etc/default/grub`, and one you added with
`grubby` is gone.

> Watch that output path. `-o /boot/grub2/grub.cfg` is correct; never
> `-o /boot/efi/EFI/fedora/grub.cfg`. On Asahi the ESP file must stay a small
> chainload stub, and overwriting it drops an encrypted system into a GRUB rescue
> prompt.

If you would rather not touch the internal GRUB config, interrupt U-Boot instead
(mash a key at **"Hit any key to stop autoboot"** to reach the `=>` prompt):

```text
=> usb start
=> bootflow scan -l
=> bootflow select <N>     # the entry on usb0, NOT nvme0 (that's the internal disk)
=> bootflow info           # sanity check: confirm it's the USB
=> bootflow boot
```

Both methods, plus a persistent `eficonfig` boot order and what to do when the
USB does not appear: **[LIVE-USB.md](LIVE-USB.md)** ·
**[UBOOT-BOOTFLOW.md](UBOOT-BOOTFLOW.md)**

Log in as `root` with password `fedora`.

---

## Step 3 — Run the encryption

From the live environment:

```bash
sudo /root/AsahiLocker/bin/luks-deploy.sh
```

**The short way.** Name the install and take the recommended answers:

```bash
sudo /root/AsahiLocker/bin/luks-deploy.sh --list
sudo /root/AsahiLocker/bin/luks-deploy.sh /dev/nvme0n1p6 --defaults
```

`--list` shows every Asahi install on the Mac and its state (not encrypted,
encrypted, encryption interrupted, or the system you are running). Naming the
root partition takes its `/boot` and EFI from that install's own `/etc/fstab`,
so there are no partition menus. `--defaults` answers the questions that have a
recommended answer: run the btrfs check, use the default KDF profile
(`aggressive`; `moderate` on a Mac with 8 GB), enrol a recovery key. You
still type `encrypt`, confirm Caps Lock, and choose the passphrase.

**`command not found`?** The copy never reached the stick. Download it
straight onto the stick instead; the live image has `wget` and `tar`. From the
live USB, as root (this is the same code `git clone` gives you):

```bash
nmcli dev wifi connect <ssid> password <password>
cd /root
wget -O AsahiLocker.tar.gz https://github.com/doug445/AsahiLocker/archive/refs/heads/main.tar.gz
tar xzf AsahiLocker.tar.gz && mv AsahiLocker-main AsahiLocker
/root/AsahiLocker/bin/luks-deploy.sh
```

A particular release instead: replace `refs/heads/main` with
`refs/tags/vX.Y.Z`, and `AsahiLocker-main` with `AsahiLocker-X.Y.Z`, using a
version from the [Releases page](https://github.com/doug445/AsahiLocker/releases).
Releases are immutable and carry GitHub's signed attestation:
`gh release verify vX.Y.Z -R doug445/AsahiLocker` prints the tag's SHA, and
`git rev-parse vX.Y.Z` in a clone must print the same.

No network on the stick? If you cloned AsahiLocker into your home folder on
the installed system, copy it from there:

```bash
lsblk -f /dev/nvme0n1                     # your Fedora root: the btrfs partition
mount -o subvol=home /dev/nvme0n1pN /mnt  # N from the line above
find /mnt -name luks-deploy.sh            # note the folder that holds bin/
/usr/bin/cp -a /mnt/<user>/AsahiLocker /root/
umount /mnt
/root/AsahiLocker/bin/luks-deploy.sh
```

Two things to know about that route:

- **Use `subvol=home`, not `subvol=root`.** Fedora Asahi keeps `/home` in its
  own subvolume, so under `subvol=root` the `home` folder is empty.
- **Copy it, do not run it from `/mnt`.** The script has to unmount the
  target before it can encrypt it, and it cannot do that while it is running
  from it. It also mounts the install on `/mnt` itself later on. Started from
  anywhere under `/mnt`, or from the partition it is about to encrypt, it says
  so and stops before changing anything.

The script will ask you to choose a KDF profile (see the prompt table below); no
flags are needed, and Enter takes the default: `aggressive`, the strongest, on
every Mac with more than 8 GB; on an 8 GB Mac it is `moderate`. To pick one
non-interactively instead:

```bash
sudo LUKS_PROFILE=fast /root/AsahiLocker/bin/luks-deploy.sh
```

### What it will ask you

The script is interactive but every prompt has a sensible default. Every word
it asks you to type is lower case, so none of them sends a hand to Caps Lock
before the passphrase; type one in capitals and it says Caps Lock is on and asks
again. In order:

| Prompt | What it means | What to answer |
|--------|---------------|----------------|
| `Keep or close? (keep/close)` | `/dev/mapper/fedora_crypt` is still open from an earlier run. (Only appears in that case — and then it is the very first prompt.) | `keep` to reuse it (saves a passphrase prompt when re-running), `close` for a fresh start |
| `Confirm (Type 'sibling' to proceed)` | Only appears when you are running from an installed system rather than live media — the [second-install route](SECOND-INSTALL.md). It prints the install you booted from and the install about to be encrypted, one above the other. | Check they are the right way round, then `sibling`. Anything else aborts |
| `Continue on battery?` | Below 50% battery, no AC. | Plug in the charger and restart the script. `battery` overrides. |
| `Select [1-N] or device path` | Numbered menu of candidate partitions for root / boot / EFI. Candidates are scored: NVMe is preferred, matching labels score higher, the larger of two identically-labelled roots wins, and `BOOT`/`EFI` prefer the neighbours of the root you just chose. For `BOOT`, the partition that the EFI GRUB stub loads and whose boot entries start that root wins over a mere neighbour, and a LUKS container the boot entries open under another name (a second btrfs pool member, say) is not recommended as root. The boot files are read through read-only mounts. Anything the running system is using is marked `IN USE`, is never recommended, and cannot be selected at all. The default is almost always right. | Press Enter to accept the default, or type a number |
| `Accept anyway? (yes/no)` | The chosen partition scored poorly (e.g. it looks like it is on the USB). | `no` unless you are certain |
| `Unmount it now? (yes/no)` | The target partition is mounted somewhere (live desktops automount internal disks); encryption cannot run on a mounted device. | `yes` — the script unmounts it for you |
| `Proceed? (yes/no)` | Your root/boot/EFI selections span different physical disks. | `no` unless that is genuinely your layout |
| `Resume the interrupted encryption now?` | The selected root has a LUKS header with an **unfinished** encryption (a previous run was interrupted). | `yes` — the script finishes it with `--resume-only`, then redoes the config phase |
| `Re-run configuration + verification?` | The selected root is fully encrypted already — either a previous run died during the config phase, or you picked a working encrypted system. | `yes` to repair a half-configured install; `no` if the system already boots fine |
| `Type 'mismatch' to override` | The BOOT or EFI partition you selected does **not** match the UUID the target's own fstab expects — you probably picked a partition belonging to a different install. | Almost always abort and re-select. Only override if you know the fstab is the thing that is wrong |
| `Encrypt anyway, and fix the swap afterwards? (Type 'swap' to continue)` | The install swaps to the disk outside the encryption: a swap partition, or a swap file on `/boot` or another plain filesystem. What the kernel swaps out would reach the disk unencrypted. Fedora's default, zram, never asks this. | Stop, switch to zram or encrypt the swap ([FAQ](FAQ.md#can-swap-leak-what-the-encryption-protects)), run again. `swap` goes ahead, and you fix it afterwards |
| `Continue anyway? (yes/no)` | The BLS boot entries disagree with `/etc/fstab` about which subvolume is root. | `no` — investigate first; see [RECOVERY.md](RECOVERY.md) |
| `Run btrfs integrity check?` | A read-only `btrfs check`. Takes 5–30 min. | **`Y`** — this is your last chance to find pre-existing corruption |
| `Continue despite btrfs errors?` | The integrity check found problems. | Abort and repair the filesystem first. `force` overrides |
| `Select KDF profile [1-3]` | How hard your passphrase is to brute-force, versus how long you wait at every boot. The script benchmarks your machine and prints an estimate for each, so use the numbers it shows you rather than any figure quoted here. All three are argon2id. | `1` aggressive (4 GiB, 10 iters), `2` moderate (2 GiB, 8 iters), `3` fast (1 GiB, 9 iters). Default is `1`, the strongest; on a Mac with 8 GB it is `2`, and the menu says why |
| `Type 'encrypt' to begin` | The point of no return, shown after a full pre-flight summary. In configuration-only mode (already-encrypted root) the word is `configure` instead, and nothing is re-encrypted. | Read the summary carefully, then type `encrypt` (or `configure`) |
| `Type 'yes' in lower case to confirm Caps Lock is off` | The Caps Lock check, right before the passphrase. A lower-case word cannot be typed with Caps Lock on, so typing it is the proof. `cryptsetup` asks for the passphrase twice, so an inverted one verifies fine and only fails at the boot prompt. | `yes`, in lower case. If it arrives as `YES`, Caps Lock is on: turn it off and type it again |
| `Are you sure? (Type 'yes' in capital letters)` | `cryptsetup`'s own confirmation. | `YES` — hold **Shift**, do not reach for Caps Lock |
| *LUKS passphrase (twice)* | `cryptsetup` prompting for the new passphrase. | Type it carefully — a typo here becomes your real passphrase |
| `Try again? [Y/n]` | Only appears if `cryptsetup` stopped at its prompts: the two entries differed, the passphrase was refused as too weak (a dictionary word, say), or its `YES` was not in capitals. Nothing has been written at that point, and the script checks the partition to prove it before asking. | Enter to go round again (three attempts in all). `n` stops, with the partition untouched |
| `Enter passphrase for /dev/nvme0n1p6` | The encryption itself has finished (15–60 minutes later), and `cryptsetup` is opening the new volume so the boot configuration can be written into it. The script waits here for as long as it takes. | Your new passphrase |
| `Generate and enroll a recovery key now? [Y/n]` | A random 64-hex-character key in a second keyslot, saved next to the script: the way back in if the passphrase is ever forgotten. Asked after the encryption has finished; `cryptsetup` then asks for your passphrase once more to add the slot. | Enter (yes), then move the key to offline storage afterwards. See [Recovery key](../README.md#recovery-key) |

If the script is interrupted at **any** point — power loss, closed lid, killed
terminal — just boot the live USB (or the RAM rescue entry) and run it again. It detects the interrupted
state and resumes or repairs automatically; see
[RECOVERY.md](RECOVERY.md#encryption-was-interrupted).

### The pre-flight summary

Before the `encrypt` prompt you get a box like this. **Read it.** It is the last
checkpoint:

```
  ROOT    : /dev/nvme0n1p6  (UUID=89cb3d63-..., btrfs)
  BOOT    : /dev/nvme0n1p5  (UUID=725fee20-...)
  EFI     : /dev/nvme0n1p4  (UUID=A1B2-C3D4)
  Subvols : root=root, home=home
  Free    : 184320 MiB, and 640 MiB on /boot
  Arch    : aarch64
  Crypto  : cryptsetup 2.8.8
  Sector  : 4096-byte LUKS sectors (disk logical 4096, btrfs sectorsize 4096)
  Mode    : encrypt
  KDF     : argon2id aggressive — 4096 MiB, 10 iterations, 4 threads
            = 5x the work of cryptsetup's own default here (1024 MiB x 8)
```

Confirm `ROOT` is the partition you expect and the subvolumes match your fstab.

### Then wait

Encryption runs for **15–60 minutes** depending on partition size. Progress is
printed continuously. Do not close the terminal, do not let the machine sleep,
do not unplug. When it finishes, the script asks for your passphrase again to
open the new volume, and waits for you there: nothing is at risk if you are
away, but the configuration steps do not start until you answer.

The script runs 8 steps; the eighth is the 12-point verification gate. **If any
check fails it tells you and refuses to declare success** — do not reboot until you have
resolved it. See [RECOVERY.md](RECOVERY.md).

Everything is logged to `luks-deploy-<timestamp>.log` next to the script, and
pre-encryption state (fstab, GRUB defaults, kernel cmdline, blkid, BLS entries,
LUKS header) is saved to `pre-luks-state-<timestamp>/` in the same directory.

---

## Step 4 — First encrypted boot

Reboot and remove the USB.

You will be asked for your passphrase early in boot. **The prompt frequently
scrolls behind boot log text** — if the screen looks frozen shortly after GRUB,
it is almost certainly waiting for you. Type the passphrase and press Enter.

How long unlock takes depends on the profile you chose, and it tracks memory
*times* iterations — not memory alone. On an M2 Max the three profiles come to
roughly 2.7 s (fast), 4.2 s (moderate) and 9.5 s (aggressive, measured). A 1 GiB
argon2id unlock is not a slow unlock on any machine you would still boot; the
multi-second figures come mostly from the stacked iteration count, not the
gigabytes.

If it does not boot, do not panic — nothing is lost yet. Go to
**[RECOVERY.md](RECOVERY.md)**.

---

## Step 5 — Finish on the encrypted system

Once booted encrypted, run this from the folder that holds your AsahiLocker
clone on the installed system. (If it only ever lived on the USB stick, clone
it now: `git clone https://github.com/doug445/AsahiLocker.git`.)

```bash
sudo ./AsahiLocker/bin/post-encryption-setup.sh
```

This saves a labeled recovery bundle, creates the snapper snapshot subvolumes
(which must be made *after* encryption so they live on the encrypted volume),
enables the boot guards, installs the man pages of the commands, and verifies
the result. It is idempotent — safe to re-run. From then on, `man asahilocker`
is the overview, and every command has a page, such as `man luks-tune.sh`. The
boot guards and the extras bring their own pages. To have all of them at once,
or before you encrypt: `sudo ./AsahiLocker/man/install.sh`.

To also enable your own units afterwards, copy the example config:

```bash
cd AsahiLocker
cp bin/post-encryption.conf.example bin/post-encryption.conf
# edit EXTRA_UNITS=( ... ), then re-run the script
```

### Install the boot guards

```bash
sudo ./AsahiLocker/boot-guards/install.sh
```

Two guards, both worth having on an encrypted Asahi box:

- **ESP stub guard** — `/boot/efi/EFI/fedora/grub.cfg` on Asahi is a tiny 4-line
  stub that chainloads the real config from `/boot`. Plenty of guides tell you to
  run `grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg`, which replaces that stub
  with a full generated config that has no idea how to reach an encrypted root —
  and you land in a GRUB rescue prompt. (Fedora's `grub2-mkconfig` refuses to
  do that elsewhere, but its check looks in `EFI/fedora-asahi-remix/` and never
  fires on Asahi.) This guard puts the stub back the moment anything writes it,
  milliseconds later, and checks it once more at every boot. The baseline is
  generated from *your* stub at install time, since it embeds your own `/boot`
  UUID. Installed over an older release's guards, it replaces their 60-second
  timer: re-running the installer is the whole upgrade.
- **Stale EFI entry cleaner** — U-Boot auto-registers an EFI boot entry for every
  `shim.efi` it finds on removable media. They persist after you unplug the
  installer USB and produce `can't find boot XXXX` errors. This removes entries
  whose partition is no longer attached — from `ubootefi.var` on the ESP, the
  file U-Boot actually reads them from; a runtime `efibootmgr -B` only edits
  U-Boot's in-memory copy and is undone by the next boot.

### Optional: the boot tripwire

```bash
sudo ./AsahiLocker/extras/boot-tripwire/install.sh
```

`/boot` and the EFI partition stay unencrypted (see
[the README](../README.md#what-this-protects-and-what-it-does-not)). The
tripwire records a checksum of every file on them at each shutdown, on the
encrypted root, compares at each boot, and tells you, at login and in the
journal, if anything changed while the Mac was off. It detects; it cannot
prevent. Details: [extras/README.md](../extras/README.md#boot-tripwire--was-boot-changed-while-the-mac-was-off).

### Optional: encryption status readout

```bash
sudo ./AsahiLocker/extras/install.sh
```

Adds `luks-fetch-cache` for fastfetch — an aligned per-volume summary of LUKS and
BitLocker volumes (KDF, cipher, key size), renewed whenever a drive comes or goes.
Public header metadata only. [extras/README.md](../extras/README.md) has the two
lines for your fastfetch config.

---

## Step 6 — Secure the recovery bundle

`post-encryption-setup.sh` writes a bundle to `/root/LUKS-RECOVERY-<host>-<date>/`
containing the LUKS header, your boot configuration, and a recovery README.

**Copy it off the machine.** Right now it sits on the very drive it protects,
which makes it useless if that drive dies. Put it on an encrypted USB stick or
another machine.

The header contains key *slots*, not your key — it cannot decrypt anything
without your passphrase — but treat it as sensitive anyway.

---

## Step 7 — Verify

```bash
# Root is on a LUKS mapper:
lsblk -f | grep crypt

# KDF is what you asked for:
sudo cryptsetup luksDump /dev/nvme0n1p6
#   → PBKDF: argon2id  Memory: 4194304  Time cost: 10  Threads: 4
#   → AF hash: sha512   Digests: Hash: sha512

# Boot entries carry the LUKS parameters:
sudo grep -r rd.luks /boot/loader/entries/

# Nothing broken:
systemctl --failed
```

Then take a fresh backup, so the encrypted box has its own first snapshot with
the new `crypttab`/`fstab`. That's it — LUKS2 root encryption is installed and
verified.

---

## Uninstalling AsahiLocker (Not Recommended)

```bash
sudo ./AsahiLocker/boot-guards/install.sh --uninstall
sudo ./AsahiLocker/extras/install.sh --uninstall
sudo ./AsahiLocker/extras/boot-tripwire/install.sh --uninstall   # if installed
sudo ./AsahiLocker/extras/kbd-backlight/install.sh --uninstall   # if installed
sudo ./AsahiLocker/bin/ram-rescue.sh remove     # if you built the RAM rescue
sudo ./AsahiLocker/man/install.sh --uninstall   # the man pages
```

Removing the *encryption* is a different matter: `cryptsetup reencrypt
--decrypt` can do it, but back up first and expect to reverse the fstab,
crypttab, cmdline and BLS changes by hand.
