<p align="center">
  <img src="docs/images/asahilocker-logo.png"
       alt="AsahiLocker logo: a faceted pink and silver polyhedron bearing the Fedora mark and the Asahi Linux 'A', standing on a dark angular platform lit with magenta and blue neon"
       width="820">
</p>

# AsahiLocker — in-place LUKS2 disk encryption for Fedora Asahi Remix on Apple Silicon

[![CI](https://github.com/doug445/AsahiLocker/actions/workflows/lint.yml/badge.svg)](https://github.com/doug445/AsahiLocker/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Free and open source](https://img.shields.io/badge/Free%20and%20open%20source-brightgreen.svg)](LICENSE)
[![Platform: Apple Silicon](https://img.shields.io/badge/platform-Apple%20Silicon%20(M1--M3)-lightgrey.svg)](docs/COMPATIBILITY.md)
[![KDF: argon2id](https://img.shields.io/badge/KDF-argon2id-blue.svg)](#crypto-parameters--aes-256-xts-and-argon2id)

**The complete, audited way to encrypt Asahi Linux.** One command, the
strongest key derivation `cryptsetup` can write, and a machine that boots
afterwards — checked before you are allowed to reboot.

Encrypt the root filesystem of an **already-installed Fedora Asahi Remix** system
on Apple Silicon — in place, without reinstalling, without wiping macOS, and
without a second copy of your data.

`luks-deploy.sh` converts your existing btrfs root partition into a LUKS2
container holding that same filesystem. Your files, subvolumes, snapshots and
btrfs UUID all survive; the partition simply gains an encryption layer. It then
rewrites every piece of boot configuration that has to change (`crypttab`,
`fstab`, `/etc/kernel/cmdline`, GRUB defaults, **all** BLS entries, dracut
config, **all** initramfs images) and refuses to let you reboot until a 12-point
verification gate passes.

Built for every M-series Mac that Fedora Asahi Remix boots — laptop or
desktop: MacBook Air and Pro, Mac mini, Mac Studio, iMac and the 2023 Mac Pro,
across M1, M2 and M3 and their Pro / Max / Ultra variants. Nothing in the
tooling is model-specific: partitions, subvolumes, the boot layout, the disk's
sector size and the initramfs contents are all read at run time. Which machines
are verified, which are expected to work, and what changes on a desktop (a
Bluetooth keyboard cannot type the passphrase, and since kernel 7.2 one on a
USB-C port needs 4.2.1 or later; there is no battery to ride out a mains dip) is in **[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md)**. M4 and
later (M4 Pro and Max, M5, the A18 Pro MacBook Neo) are not claimed: the
kernel ships their device trees, but Asahi does not boot them yet.

**New here?** The one-page guide, [Encrypt Asahi Linux with LUKS2, in
place](https://doug445.github.io/AsahiLocker/), walks through the whole job
start to finish.

**Official source.** The official AsahiLocker is
[github.com/doug445/AsahiLocker](https://github.com/doug445/AsahiLocker).
Releases are published only here, and the guide only at
[doug445.github.io/AsahiLocker](https://doug445.github.io/AsahiLocker/). This
tool rewrites your root partition, so take it from the source.

**Use the official tooling for every route.** Wrappers, forks and repackaged
copies are outside this project's tests and audits, and they can be missing
fixes that decide whether the machine boots. One measured example: a rescue
image that finds the root partition by its *filesystem* UUID cannot find it
again after a power cut in mid-encryption, because that UUID disappears the
moment the LUKS header is written — and a half-encrypted root does not boot
until the encryption is resumed. The built-in
[`ram-rescue.sh`](docs/RAM-RESCUE.md) finds the root by GPT partition UUID and
resumes. If another build has left you there, nothing is lost: boot the
official RAM rescue or a live USB and run `luks-deploy.sh`; it finds the
interrupted encryption and finishes it.

> **This is destructive-by-nature tooling.** It rewrites a live root filesystem.
> Read [`docs/INSTALL.md`](docs/INSTALL.md) before running anything, and have a
> verified backup. See [Risks](#risks--read-this).

## What this protects, and what it does not

| Protected | Not protected |
|---|---|
| **A lost or stolen Mac, switched off.** Your root and `/home` cannot be read without the passphrase or the recovery key. | **A Mac that is on, or asleep.** While it runs, the key is in memory and the disk is open; closing the lid does not lock the disk. |
| **An image of the disk, attacked offline.** Every guess at the passphrase costs argon2id at 4 GiB x 10 (2 GiB x 8 on a Mac with 8 GB). | **A weak or reused passphrase.** The KDF multiplies the cost of each guess; it cannot make a short passphrase long. |
| **Swap.** The installer refuses to leave swap on the disk outside the encryption without telling you. Fedora's default, zram, never touches the disk. | **Someone with repeated physical access who changes `/boot` or the EFI partition** to capture the passphrase at your next boot. Both stay unencrypted and unsigned, as on every Asahi install: only m1n1 stage 1 is verified on this platform. The optional [boot tripwire](extras/README.md#boot-tripwire--was-boot-changed-while-the-mac-was-off) tells you at the next boot if they were changed while the Mac was off. It detects; nothing here can prevent it. |
| | **macOS**, on its own APFS partitions: that is FileVault's job. |

An unencrypted `/boot` is the normal LUKS arrangement, not a shortcut.
Fedora's, Ubuntu's and Debian's installers, the ones most people use, encrypt
the root and leave `/boot` unencrypted. Where an installer does encrypt `/boot`,
GRUB opens it with PBKDF2; an argon2id `/boot` needs a GRUB 2.14 built by hand,
and on x86 stops at exactly 1 GiB. What installers call "full disk
encryption" is the root: `/boot` stays unencrypted there too. On a Mac, encrypting it would buy almost nothing, because the
boot code on the EFI partition would stay just as open; [the
FAQ](docs/FAQ.md#why-is-boot-left-unencrypted) has the measurements.

---

## Why AsahiLocker

- **It is the whole job, not a wrapper around one command.** Encrypt in place,
  rewrite every boot file, rebuild every initramfs, verify, and recover:
  start to finish, with three ways to run it — including a built-in RAM rescue
  that needs no USB stick and no second install.
- **The strongest key derivation `cryptsetup` can write, by default.**
  argon2id at 4 GiB x 10: five times the work per guess of a stock
  `luksFormat` on the same Mac (on a Mac with 8 GB, 2 GiB x 8 by default:
  twice the work). Measured on your machine, enforced at run
  time. No profile, flag or code path goes below stock, and none uses pbkdf2.
- **Tested where you can check it.** Eleven test suites, 349 checks, run on
  every push on GitHub's runners, the core of them on aarch64: the real
  encrypt, hard-kill, repair and resume sequence against a loop device, the
  partition menus on a two-install disk, a root that spans two partitions, the
  boot guards upgraded over an earlier release under a real systemd. Every
  release since 2.1.0 has also
  encrypted the official Fedora Asahi Remix image in a VM and booted it.
  [The record](#tested).
- **Run on real Macs, by people other than the author.** An M3 MacBook Air,
  written up on kirsle.net; a 14" M2 Max MacBook Pro from the RAM rescue,
  issues #7 to #9; two M1 machines in PR #5. Plus the author's three Macs,
  encrypted with it and in daily use. Every report is linked under
  [Tested](#tested).
- **Boot guards for what is particular to Apple Silicon.** A stray
  `grub2-mkconfig` over the EFI partition's GRUB stub, which Fedora's own check
  misses on Asahi, is undone within milliseconds (17–26 ms, measured live on an
  M2 Max); U-Boot's
  stale boot entries are removed from the file they live in.
  [Details](#asahi-specific-boot-guards).
- **Built so that a mistake does not cost you the machine.** A 12-point gate
  checks every boot file before you may reboot. A run that is interrupted,
  power cut included, resumes when you run the same command again. A
  mistyped passphrase is asked for again. The script refuses the system it is
  running from and a directory it is about to mount over, and stops at a
  `/boot` that belongs to a different install, at a root that is on two
  partitions, and where there is no room for the new boot images.
- **Audited in full four times.** Every script, every test, every document.
  Nothing counted as a finding until it had been reproduced, and every
  finding was fixed. The record, with what was found, is under
  [Audit](#audit).
- **Documented like it matters.** Every prompt and what to answer, every file
  it changes, every failure mode and the way out, every number and where it
  was measured.
- **Free, MIT-licensed, actively developed.** Good ideas get built in and
  credited by name.

---

## Security at a glance

- **AES-256-XTS** with a 512-bit key, in 4096-byte encryption sectors that match
  Apple's NVMe.
- **argon2id at 4 GiB x 10 iterations, by default** (2 GiB x 8 on a Mac
  with 8 GB, where 4 GiB is half the machine). 4 GiB is the most memory
  `cryptsetup` will let a keyslot cost. Every single guess at your passphrase
  has to fill 4 GiB, ten passes over: a 24 GB GPU holds about **six guesses at
  once**.
- **5x the work per guess of a stock `luksFormat`** on the same Mac. A runtime
  guard refuses to write anything weaker than what `cryptsetup` would pick on
  its own. **pbkdf2 is never used.**
- **You pay the KDF once per boot; an attacker pays it for every guess.** About
  9.5 s at power-on on an M2 Max, after which the disk runs at full AES speed.
  With an 8-word diceware passphrase, an offline attack runs past **10^20
  years**.
- **sha512 everywhere it counts:** the keyslot AF splitter and the volume-key
  digest, pinned on every keyslot this tool writes, so none silently falls back
  to sha256.
- **A 256-bit recovery key** in its own keyslot and a LUKS header backup, so a
  forgotten passphrase or a damaged header is not the end of your data.
- **Verified before you reboot.** A 12-point gate refuses to hand you a machine
  that will not boot.

The numbers, their sources and the FileVault comparison:
**[docs/CRYPTO.md](docs/CRYPTO.md)**.

---

## Asahi-specific boot guards

Two ways an Apple Silicon Mac running Fedora Asahi Remix loses its boot are
particular to this platform, and neither Fedora nor the Asahi installer guards
against either. `sudo ./AsahiLocker/boot-guards/install.sh` adds both guards;
running it again upgrades guards installed by any earlier release.

**1. The GRUB stub on the EFI partition.** On Asahi,
`/boot/efi/EFI/fedora/grub.cfg` is a three- or four-line stub that finds
`/boot` and loads the real menu from there. Overwrite it with a full config,
which is what `grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg` does (the
command many GRUB guides give), and an encrypted Mac stops at a GRUB prompt.
Fedora's `grub2-mkconfig` refuses that on other Fedora systems, but it looks
for the stub under `EFI/$ID/`, and on Asahi `ID` is `fedora-asahi-remix`: the
check never fires. The guard puts the stub back as soon as the write is
closed, and checks it once more at every boot. If you change the stub on
purpose, to follow a `/boot` you moved, it keeps your change and guards that.

Measured live on a MacBook Pro 14" (M2 Max), Fedora Asahi Remix 45, kernel
7.3.4, SELinux enforcing, with the guard of 4.0.0:

| What overwrote the stub | Stub back after the write closed |
|---|---|
| A real `sudo grub2-mkconfig -o /boot/efi/EFI/fedora/grub.cfg`: 281 lines over the 4-line stub, Fedora's check silent | **19.4 ms** |
| A rewrite the way `grub2-mkconfig` writes it, two runs | **17 ms** and **26 ms** |

The guard of 5.0.0, in a VM: 14 to 22 ms after a real `grub2-mkconfig`, five
runs. With `&& reboot` on the same line, it still came up on the right stub.

It works where the obvious design does not: SELinux does not let systemd watch
a file on the EFI partition, so a path unit pointed at `grub.cfg` installs,
reports itself active, and never fires. This one watches the directory.
Details: [boot-guards/README.md](boot-guards/README.md).

**2. Stale boot entries.** U-Boot registers an EFI boot entry for every shim it
finds on removable media, and keeps the entries in `ubootefi.var` on the EFI
partition. `efibootmgr -B` only edits U-Boot's in-memory copy, so a deleted
entry is back at the next boot. The cleaner edits the file itself, in U-Boot's
own format, keeping the previous file beside it. On the M2 Max above it removed
the entry of a USB install no longer attached, and U-Boot booted the rewritten
file.

---

## Quick start

Before any route: **a backup you have actually restored from**, the charger
plugged in, and a passphrase chosen and written down somewhere that is not this
Mac. Encrypting needs a system that is **not** the one being encrypted, so pick
one of three:

| Route | Needs | Pick it when |
|---|---|---|
| [**A. The built-in RAM rescue**](#a-the-ram-rescue-nothing-to-plug-in) | Nothing extra | Almost always: no stick, no second install. |
| [B. A live USB](#b-a-live-usb) | A Fedora Asahi stick your Mac's U-Boot can see | You already keep one, for repairs and new installs. |
| [C. A second, minimal Asahi install](#c-a-second-asahi-install) | ~20 GB, set up from macOS | You want a whole system to work from to encrypt. |

**Check what you download** (optional). Every release is immutable and carries
a signed attestation from GitHub:

```bash
gh release verify -R doug445/AsahiLocker     # the latest release: its tag and SHA, signed
git clone --branch <that tag> https://github.com/doug445/AsahiLocker.git
git -C AsahiLocker rev-parse <that tag>      # must print the same SHA
```

### A. The RAM rescue: nothing to plug in

On the system you want encrypted:

```bash
git clone https://github.com/doug445/AsahiLocker.git
sudo ./AsahiLocker/bin/ram-rescue.sh build --arm
sudo reboot
```

It boots into the rescue. At its prompt type `asahilocker`, then follow
[After any route](#after-any-route). Full guide:
[docs/RAM-RESCUE.md](docs/RAM-RESCUE.md).

### B. A live USB

Boot the stick ([docs/LIVE-USB.md](docs/LIVE-USB.md) builds and boots one), with
AsahiLocker on it, then:

```bash
sudo ./AsahiLocker/bin/luks-deploy.sh --list                     # find your install
sudo ./AsahiLocker/bin/luks-deploy.sh /dev/nvme0n1p6 --defaults  # encrypt that one
```

### C. A second Asahi install

Boot the second install, clone AsahiLocker there, and run the same two commands
as B. The install you are booted from is marked `IN USE` and cannot be chosen.
Full guide, including removing it afterwards:
[docs/SECOND-INSTALL.md](docs/SECOND-INSTALL.md).

### After any route

The script asks, in order: `encrypt` (after a summary of exactly what it will
do), `yes` to prove Caps Lock is off, `cryptsetup`'s own `YES` (hold Shift, do
not use Caps Lock), the new passphrase twice, the passphrase once more to open
the volume, and Enter for a recovery key. Then it verifies 12 things and says
whether you may reboot. Reboot, type the passphrase at the prompt (it can sit
behind boot text: just type), and finish on the encrypted system:

```bash
sudo ./AsahiLocker/bin/post-encryption-setup.sh
sudo ./AsahiLocker/boot-guards/install.sh
sudo ./AsahiLocker/bin/ram-rescue.sh remove     # route A only
```

Move the recovery key (in `/root/asahilocker-pre-luks-state-*/`, or next to
the script on a stick) to offline storage.

`--defaults` takes the recommended answer to every question that has one: the
btrfs check, the default KDF profile (`aggressive`; `moderate` on a Mac
with 8 GB), a recovery key. `/boot` and EFI come from your install's own
`/etc/fstab`. What stays is what protects you: you type `encrypt`, confirm Caps
Lock is off, and choose the passphrase. Every word the scripts ask you to type
is lower case, so none of them sends a hand to Caps Lock just before the
passphrase. Mistype the
passphrase, or pick one `cryptsetup` refuses as too weak, and it asks again
instead of making you start over. If anything is interrupted, power cut
included, run the same command again and it picks up where it stopped.

Every script answers `--help`, and none of them needs root for that.

Full walkthrough: **[docs/INSTALL.md](docs/INSTALL.md)**

---

## Tested

**On every push**, on GitHub's runners ([CI](https://github.com/doug445/AsahiLocker/actions/workflows/lint.yml)),
eleven suites, 349 checks; the loop-device ones on aarch64:

| Suite | What it proves |
|---|---|
| [`loopback-core-test.sh`](tests/loopback-core-test.sh) | The exact `cryptsetup reencrypt` the script runs, on a loop device: shrink, encrypt, header and content survival, recovery key, resume after a hard kill (`cryptsetup repair`), 4096-byte sectors, a refused passphrase that must write nothing |
| [`multi-install-selection-test.sh`](tests/multi-install-selection-test.sh) | The partition menus on a disk with two installs: the running one refused, the right root recommended, `/boot` and EFI paired with it; a second btrfs pool member and a relocated `/boot` told apart from the root and the old `/boot` |
| [`btrfs-pool-test.sh`](tests/btrfs-pool-test.sh) | A root on two partitions: refused for a fresh encryption, with the other partition named; both containers kept opening at boot by a configuration-only run; the right btrfs device shrunk when it is not device 1. Also two partitions with the UUID of `/boot` |
| [`luks-mount-test.sh`](tests/luks-mount-test.sh) | `luks-mount.sh` on a plain and an encrypted loop-image install, and on a root whose second partition is still locked |
| [`boot-guards-test.sh`](tests/boot-guards-test.sh) | The boot guards installed over 3.1.0's under a real systemd: an overwrite of the ESP stub undone within half a second, also in a burst of writes and right before a reboot; a stub changed on purpose kept; a re-run, removal |
| [`boot-tripwire-test.sh`](tests/boot-tripwire-test.sh) | Tampering with a `/boot` tree reported by path, and never recorded over until accepted; what changes at every boot ignored; the kernel-install plugin; the live-USB `verify` |
| [`deploy-checks-test.sh`](tests/deploy-checks-test.sh) | The default KDF per Mac, the plain-swap check, the lower-case typed words, the USB-C drivers in every initramfs, the unlock arguments of other LUKS volumes left in place |
| [`cli-smoke-test.sh`](tests/cli-smoke-test.sh), [`uboot-efivar-test.sh`](tests/uboot-efivar-test.sh) | Every script's command line; the U-Boot variable-file editor |
| [`man-test.sh`](tests/man-test.sh) | A man page for every command, with every option it accepts; clean in `groff`; installed and removed by the installers |
| [`luks-fetch-cache-test.sh`](tests/luks-fetch-cache-test.sh) | The fastfetch readout never reads an optical drive, never waits long behind a run that is stuck, and shows every volume, however many there are |

**Every release since 2.1.0**, end to end in a KVM guest running the official
Fedora Asahi Remix image: RAM rescue, encrypt, the 12-point gate, an encrypted
boot ([docs/TESTED-SYSTEMS.md](docs/TESTED-SYSTEMS.md) has each run).

**On real Macs**, with the evidence:

| Mac | Who | Route | Evidence |
|---|---|---|---|
| MacBook Air 13" (M3) | Noah Petherbridge | second install | "Asahi Linux with LUKS Encryption", 19 Sept 2026, [kirsle.net](https://www.kirsle.net/asahi-linux-with-luks-encryption) |
| MacBook Pro 14" (M2 Pro) | [Isaza20](https://github.com/Isaza20) | RAM rescue | issue [#10](https://github.com/doug445/AsahiLocker/issues/10): encrypted, boots with the passphrase, boot guards enabled |
| MacBook Pro 14" (M2 Max) | [piscisaureus](https://github.com/piscisaureus) | RAM rescue | issues [#7](https://github.com/doug445/AsahiLocker/issues/7), [#8](https://github.com/doug445/AsahiLocker/issues/8), [#9](https://github.com/doug445/AsahiLocker/issues/9), fixed in 3.1.0 |
| MacBook Air (M1), MacBook Pro 13" (M1) | [kernelzeroday](https://github.com/kernelzeroday) | RAM rescue (her builder) | [PR #5](https://github.com/doug445/AsahiLocker/pull/5) |
| MacBook Pro 14" (M2 Max), MacBook Pro 16" (M1 Pro), MacBook Air 13" (M2) | the author | live USB, in daily use | [docs/TESTED-SYSTEMS.md](docs/TESTED-SYSTEMS.md) |

Every other M-series Mac, and what is known about each:
[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). **Run it on yours?** [Report
it](https://github.com/doug445/AsahiLocker/issues/new?template=hardware_report.yml),
whether it worked or not; reports go into that table, credited. Independent
review of the code is just as welcome, as an issue or a
[discussion](https://github.com/doug445/AsahiLocker/discussions).

---

## What you get

- **In-place btrfs → LUKS2 conversion.** No reinstall, no backup-and-restore
  round trip, no second disk. Subvolumes, snapshots and the btrfs UUID survive.
- **Pinned argon2id, never pbkdf2.** AES-256-XTS with argon2id at 4 GiB by
  default, the maximum `cryptsetup` allows (2 and 1 GiB on request).
  Memory-hard by design, so GPU and ASIC cracking stays expensive.
- **Every profile is stronger than `cryptsetup`'s own defaults — enforced, not
  asserted.** The weakest profile on offer (`fast`) does 1.125x the work of a plain
  `luksFormat` on the same machine, and the strongest (`aggressive`) does 5x. Before it writes
  anything the installer benchmarks what `cryptsetup` would have chosen unaided
  and refuses to ship weaker: a named profile below that bar is raised past it,
  pinned parameters below it are fatal. There is no flag to opt out.
- **Benchmarked on *your* machine.** The installer measures your hardware and
  shows real unlock-latency estimates before you pick a KDF profile.
- **Every boot file rewritten, then verified.** `crypttab`, `fstab`,
  `/etc/kernel/cmdline`, GRUB defaults, all BLS entries, dracut config and all
  initramfs images — behind a 12-point gate that refuses to let you reboot into
  a broken system.
- **Resumable after any interruption.** LUKS2 re-encryption is journaled with
  checksum resilience; re-run the script and it detects the interrupted state
  and finishes it.
- **One command when you want it.** `luks-deploy.sh --list` shows every install
  on the Mac and its state; `luks-deploy.sh /dev/nvme0n1pN --defaults` encrypts
  one, with `/boot` and EFI proven from that install's own fstab instead of
  guessed from partition order.
- **No USB stick needed.** The built-in RAM rescue (`ram-rescue.sh`) boots your
  own kernel from RAM and encrypts in place, and survives a power cut midway.
- **Maintenance built in.** `luks-mount.sh` lists, unlocks, mounts and chroots
  into any other Asahi install on the Mac, encrypted or not, then locks it all
  up again on exit.
- **A `--dry-run` that really is dry.** The entire read-only half, including the
  exact `cryptsetup reencrypt` invocation it would issue, with nothing modified.
- **Recovery you can actually use.** Optional 64-hex recovery key in a second
  keyslot, plus a labeled bundle with the LUKS header and every changed config.
- **No swap left behind.** A swap partition, or a swap file outside the root,
  would write what the kernel swaps out to the disk unencrypted. The installer
  finds it in the install's fstab and stops until you say so; the setup after
  the first boot checks again.
- **Asahi-specific boot guards.** Undo a stray `grub2-mkconfig` over the ESP
  stub the moment it happens (Fedora's own check for it never fires on Asahi:
  it looks in the wrong directory), and clear U-Boot's stale EFI entries — in the file they
  actually live in (`ubootefi.var` on the ESP), which a runtime `efibootmgr`
  delete never reaches. Re-running the installer upgrades guards from any
  earlier release.
- **An optional boot tripwire.** Records every file on `/boot` and the EFI
  partition, on the encrypted root, and tells you at the next boot if any of
  them changed while the Mac was off. Updates, offline updates from Discover
  included, are recorded as they happen and never raise an alarm.
- **Tested in CI on every push**, on aarch64 runners, against a real loop device.

---

## What's in here

| Path | What it is |
|------|------------|
| `bin/luks-mount.sh` | Maintenance for the other installs on the Mac: `list` them and their state, `mount` one (unlocking it if encrypted) with `/boot` and EFI taken from its own fstab, `chroot` into it with everything put back on exit, `umount`, `status`. Refuses the partitions of the running system. Also in the RAM rescue, as `luks-mount`. |
| `bin/luks-deploy.sh` | **The main event.** In-place LUKS2 encryption of the installed btrfs root, run from a live USB, a [second minimal Asahi install](docs/SECOND-INSTALL.md) or a [RAM-only rescue](docs/RAM-RESCUE.md). Auto-detects everything, excludes the partitions of whatever system it is running from and refuses them as targets, cross-checks the selected boot/EFI partitions against the target's own fstab, self-repairs failed initramfs/BLS steps, fixes SELinux labels, and gates the reboot behind 12 verification checks. Fully resumable: re-run it after any interruption and it finishes the encryption (`--resume-only`) or redoes just the config phase. |
| `bin/ram-rescue.sh` | Builds, arms, reports on and removes the [RAM-only rescue](docs/RAM-RESCUE.md): this Mac's own kernel with an initramfs carrying `luks-deploy.sh`, every tool it needs and the cracklib dictionary, in a GRUB entry of its own. Encrypts the root in place with no USB stick and no second install; finds the partitions by GPT partition UUID, so it resumes after a power cut. |
| `bin/post-encryption-setup.sh` | Run once on the newly-encrypted system. Saves a recovery bundle, creates snapper subvolumes on the encrypted volume, enables the boot guards, puts the USB-keyboard driver in the initramfs (kernel 7.2+), installs the man pages, verifies the result. Idempotent. |
| `bin/luks-tune.sh` | An ncurses front-end (`dialog`, falling back to `whiptail`) for inspecting and re-costing the argon2id parameters of keyslots on volumes that already exist. Shows the measured unlock time and what the cost buys against a GPU fleet before you commit, backs the header up first, and hands the passphrase prompt to `cryptsetup` rather than reading it. Pins `--hash sha512` so a re-cost cannot walk a slot's AF hash back to cryptsetup's `sha256` default. Never creates or destroys a keyslot, never changes a passphrase, never touches data. `--dry-run` prints the command and changes nothing. |
| `bin/save-luks-recovery-bundle.sh` | Labeled recovery bundle: a fresh, **verified** header backup of **every** LUKS volume on the machine (not just root), the public `luksDump` of each, the **partition table** of every disk holding one (`sfdisk --dump`, so a header backup is never a puzzle about offsets), crypttab/fstab/every command-line carrier/boot entries/EFI boot variables, sha256 sums, and a README with the repair steps for this machine's initramfs style and the checks to make before any header is restored. Refreshes a stale `/boot` emergency copy (keeping the old one). Key files named in crypttab are listed, never copied. `--dry-run` writes nothing. **Key material — never attach it to a bug report.** |
| `bin/post-encryption.conf.example` | Optional config for the above — snapper subvolumes and any extra units you want enabled post-encryption. |
| `boot-guards/` | Two small Asahi-specific boot guards, plus an installer that also upgrades older ones: **ESP stub guard** (a systemd path unit that puts the stub back the moment a stray `grub2-mkconfig` overwrites it, and keeps one you changed on purpose) and **stale EFI entry cleaner** (removes U-Boot's leftover entries for unplugged USB installers — from `ubootefi.var` on the ESP, where they actually live; `uboot-efivar.py` reads and edits that file). |
| `extras/` | Optional. `boot-tripwire/` records every file on `/boot` and the EFI partition at shutdown and reports at the next boot anything changed while the Mac was off. `luks-fetch-cache` is an aligned LUKS/BitLocker status readout for fastfetch; it reads public header metadata only, no key material. `kbd-backlight/` lights a MacBook keyboard at 100% at the LUKS passphrase prompt: a dracut module that adds the backlight drivers to the initramfs, including Fedora's 0-rescue image; `--always-on` keeps it at 100% after boot too. |
| `man/` | A man page for every command and extra: start with `man asahilocker`. The installers and `post-encryption-setup.sh` install the pages of what they set up; `sudo ./man/install.sh` installs all of them, `--uninstall` removes them. |
| `tests/` | `loopback-core-test.sh`: runs the exact encrypt/resume/recovery-key sequence against a throwaway file-backed loop device — including a hard-kill mid-reencrypt followed by `cryptsetup repair` + `--resume-only`, and a passphrase refused at `cryptsetup`'s prompt, which must leave the device untouched. `multi-install-selection-test.sh`: builds a sparse two-install disk and checks the partition menus exclude the running system, recommend the right root, and pair boot/EFI with it. Safe to run locally with sudo. `luks-mount-test.sh`: builds a three-partition loop image laid out like an Asahi install, plain and encrypted, and checks `luks-mount.sh` mounts `/boot` and EFI parent first from the install's own fstab, honours `--ro`, and leaves nothing mounted or unlocked however the directory is spelled. `cli-smoke-test.sh` needs no root: every script answers `--help`, refuses an option it does not know, and stops in one line without `sudo`. `uboot-efivar-test.sh` covers the U-Boot variable-file editor. `btrfs-pool-test.sh`, `deploy-checks-test.sh`, `boot-tripwire-test.sh`, `boot-guards-test.sh`, `man-test.sh` and `luks-fetch-cache-test.sh`: see [Tested](#tested). All eleven run in CI on every push, the loop-device suites on aarch64 runners. |
| `docs/` | [COMPATIBILITY](docs/COMPATIBILITY.md) · [INSTALL](docs/INSTALL.md) · [LIVE-USB](docs/LIVE-USB.md) · [SECOND-INSTALL](docs/SECOND-INSTALL.md) · [RAM-RESCUE](docs/RAM-RESCUE.md) · [RECOVERY](docs/RECOVERY.md) · [CRYPTO](docs/CRYPTO.md) · [FAQ](docs/FAQ.md) · [U-Boot bootflow](docs/UBOOT-BOOTFLOW.md) · [Internals](docs/INTERNALS.md) · [Fleet deployment](docs/FLEET.md) · [Tested systems](docs/TESTED-SYSTEMS.md) · [Encrypted /boot research, retired](docs/BOOT-ENCRYPTION-STATUS.md) · [Release history](docs/RELEASE-HISTORY.md) |
| `tools/boot-probe/` | **Retired research, not part of any install.** Builds throwaway LUKS containers and a self-contained GRUB 2.14 image to measure what argon2id can actually do inside GRUB under U-Boot. Touches no real volume. See [BOOT-ENCRYPTION-STATUS.md](docs/BOOT-ENCRYPTION-STATUS.md). |

---

## How the encrypted boot actually works on Apple Silicon

```
iBoot → m1n1 stage 1 → m1n1 stage 2 → U-Boot → shim → GRUB → Linux
                                        │                 │
                       provides the UEFI environment      │
                                                          │
                        reads BLS entries from /boot/loader/entries/
                                                          ↓
                                            kernel + initramfs load
                                                          ↓
                                     initramfs reads rd.luks.uuid from the
                                     kernel cmdline, prompts for your
                                     passphrase, opens LUKS, mounts root
```

U-Boot is the firmware/UEFI layer on Apple Silicon; GRUB is the bootloader
running on top of it. Both are in the chain on Fedora Asahi Remix.

**`/boot` stays unencrypted** (plain ext4) so GRUB can read kernels and
initramfs images. The encrypted root is unlocked by the *initramfs*, not by
GRUB — see [docs/INTERNALS.md](docs/INTERNALS.md#why-boot-stays-unencrypted).

> Encrypting `/boot` was researched here and is **retired**: not shipped, and
> not pursued. Measured on an M2 Max, GRUB's argon2id is **8.5× slower than the
> kernel's**, and past a certain length of computation the machine resets, so a
> `/boot` keyslot as strong as the root's cannot be had; anything weaker becomes
> the cheapest way in. It would not close the gap anyway: m1n1 stage 2, U-Boot
> and GRUB sit on the EFI partition, which nothing can encrypt. An unencrypted
> `/boot` is how LUKS is normally set up: Fedora's, Ubuntu's and Debian's
> installers leave it unencrypted. The record is kept in
> [docs/BOOT-ENCRYPTION-STATUS.md](docs/BOOT-ENCRYPTION-STATUS.md).

### Partition layout, before and after

```
nvme0n1
  p1  APFS    iBootSystemContainer
  p2  APFS    macOS  ← untouched
  p3  APFS
  p4  vfat    EFI          → /boot/efi   ← stays plain
  p5  ext4    BOOT         → /boot       ← stays plain
  p6  btrfs   fedora       → / and /home ← becomes LUKS2(btrfs)
  p7  APFS    RecoveryOS
```

Partition *numbers* are auto-detected; this is just the common Asahi shape.

---

## Crypto parameters — AES-256-XTS and argon2id

Pinned explicitly rather than left to `cryptsetup`'s auto-benchmark, so every box
you deploy to ends up identical instead of picking a machine-dependent memory
cost and sha256.

| Parameter | Value |
|-----------|-------|
| Cipher | `aes-xts-plain64`, 512-bit key (AES-256-XTS) |
| KDF | argon2id (always — no profile selects pbkdf2) |
| Memory cost | 4 / 2 / 1 GiB, by profile |
| Iterations (time cost) | 10 / 8 / 9 — `aggressive` / `moderate` / `fast` |
| Parallelism | 4 threads |
| Hash | sha512 — sets both the AF splitter hash and the LUKS2 volume-key digest |
| Encryption sector | **4096 bytes** when the btrfs sectorsize allows it (it does on every Asahi install), else 512. Apple NVMe is a 4096-byte-sector disk and btrfs writes 4096-byte blocks; cryptsetup's default of 512 made every filesystem block eight XTS blocks with eight IVs. Verified in place for 4096-byte and 512-byte devices alike; `LUKS_SECTOR_SIZE=512` pins the old value. cryptsetup refuses 4096-byte sectors on a partition whose size is not a multiple of 4096 — and on a 512-byte-sector GPT disk the last partition never is (GPT reserves 33 sectors at the end of the disk). The script then asks: type `align` to move the partition's end down by those few bytes (the table is backed up first; type, name, GUID and attributes are kept; the filesystem, already 32 MiB smaller, loses nothing), or press Enter for 512-byte sectors. `LUKS_ALIGN_PARTITION=yes\|no` answers it non-interactively. On Apple's 4096-byte-sector NVMe the question never comes up |

The KDF re-runs **in the initramfs at every boot**, so its memory cost must be
allocatable there — and you pay its full cost as unlock latency on every boot.

### Choosing an argon2id profile

The installer **benchmarks your machine** and offers three profiles, with an
estimate for each taken from your own hardware rather than someone else's. All
three are argon2id — no profile selects pbkdf2 — and all three are stronger
than what `cryptsetup` picks for itself, which a runtime guard enforces rather
than assumes.

| Profile | Memory | Iterations | Threads | At boot, M2 Max | KDF alone, M2 Max | vs stock |
|---------|--------|-----------|---------|-----------------|-------------------|----------|
| `aggressive` (default*) | 4 GiB | 10 | 4 | **9.5 s** (measured) | 7.3 s | 5x |
| `moderate` | 2 GiB | 8 | 4 | ~4.2 s | 3.2 s | 2x |
| `fast` | 1 GiB | 9 | 4 | ~2.7 s | 2.0 s | 1.125x |

*At boot:* `aggressive` measured from the boot journal (the gap between
systemd-cryptsetup taking the passphrase and the volume opening); the others
scaled from it. *KDF alone:* `cryptsetup open --test-passphrase`, median of five
runs, re-clocked 2026-11-20 with cryptsetup 2.8.8. Boot runs about 1.3x the KDF
alone. `luks-tune.sh` also offers `paranoid` (4 GiB x 12): 8.6 s KDF alone,
~11.3 s at boot.

\* On every Mac with more than 8 GB. With 8 GB, whatever the chip, the default is `moderate`:
the KDF's memory must be free in the initramfs at every boot or the volume does
not open, and 4 GiB is half of that machine. `aggressive` stays on its menu.

![The luks-deploy.sh KDF profile prompt, showing three argon2id profiles with unlock times benchmarked on the running machine, aggressive marked as the default](docs/images/kdf-profile-menu.png)

*Times shown are from an M2 Max. Your machine is benchmarked at run time, so the
numbers you see will be your own.*

**Take the default unless you have a reason not to.** You pay the KDF once per
boot; an attacker with an image of your disk pays it once per guess. Memory cost
only has to be allocatable in the initramfs, which has the machine to itself;
on a Mac with 8 GB that is why the default is `moderate`.

**[docs/CRYPTO.md](docs/CRYPTO.md)** has the rest: the full case for
`aggressive` and what a `paranoid` profile would buy, [changing the KDF on a
volume that already exists](docs/CRYPTO.md#changing-the-kdf-on-a-volume-that-already-exists),
[why nothing here uses pbkdf2](docs/CRYPTO.md#never-use-pbkdf2), [how this
compares with FileVault on the same
disk](docs/CRYPTO.md#how-this-compares-with-filevault--the-kdf-macos-gives-the-same-disk),
[how much your passphrase actually
contributes](docs/CRYPTO.md#your-passphrase-is-the-other-half), and the GRUB
argon2id constraints.

---

## Deployment options

### Dry run

```bash
sudo ./bin/luks-deploy.sh --dry-run     # or LUKS_DRY_RUN=1
```

Runs the entire read-only half — detection, selection menus, fstab
cross-checks, the KDF benchmark, the state backup to the deployment drive —
prints exactly what a real run would do (including the full
`cryptsetup reencrypt` invocation), and exits before the point of no return.
Nothing on the target is modified.

### Boot splash

The deploy strips `rhgb quiet` from the boot args, because with the splash
active the first LUKS passphrase prompt hides behind it and the boot looks
hung. `post-encryption-setup.sh` restores both tokens after the first
encrypted boot (via a marker in `/var/lib/asahilocker/`).

Each script has its own setting, and they mean opposite things:

| You want | Use |
|---|---|
| The splash left **on** throughout | `LUKS_KEEP_SPLASH=1` when you run `luks-deploy.sh`: nothing is stripped |
| The splash **off** for good, so the prompt is visible at every boot | `sudo ./bin/post-encryption-setup.sh --keep-splash-off`, or `RESTORE_SPLASH=0` in `post-encryption.conf`: nothing is restored, and the marker is removed so a later run does not restore it after all |

`LUKS_KEEP_SPLASH` is read by `luks-deploy.sh` only. `post-encryption-setup.sh`
stops with a message if it is set, rather than ignore it and restore the
splash.

If the splash is already back and you want it off:

```bash
sudo grubby --update-kernel=ALL --remove-args="rhgb quiet"
sudo sed -i -E ':a; s/(^|[ "])(rhgb|quiet)([ "]|$)/\1\3/; ta' /etc/kernel/cmdline /etc/default/grub
```

To bring it back later, write the marker again and run the script:

```bash
echo "rhgb quiet" | sudo tee /var/lib/asahilocker/restore-splash
sudo ./bin/post-encryption-setup.sh
```

### Recovery key

During deployment the script offers to enroll a **recovery key**: 64 random hex
characters in a second LUKS keyslot, saved to the deployment drive (pin the
choice with `LUKS_RECOVERY_KEY=yes|no`). If the passphrase is ever forgotten,
the recovery key still unlocks the volume — type it at the boot prompt, or use
it as a `--key-file` from a live USB. It is enrolled *before* the header backup
is taken, so the backup contains the slot. **Move it to secure offline storage
after deployment** — anyone holding it can unlock the disk.

> GRUB's own argon2id limits — the 4 GiB overflow, the firmware-dependent
> ceiling below it — do not constrain the root volume, because GRUB never
> unlocks it. They only matter for a volume GRUB itself must open, such as the
> retired encrypted-`/boot` research. See
> [docs/CRYPTO.md → GRUB and argon2id](docs/CRYPTO.md#grub-and-argon2id).

---

## How this differs from encrypting by hand

The manual route — `cryptsetup reencrypt` followed by editing `crypttab`,
`fstab`, the kernel cmdline, GRUB defaults and the BLS entries yourself — works,
and there are guides for it, this project's own included:
**[docs/MANUAL-ENCRYPTION.md](docs/MANUAL-ENCRYPTION.md)**, every command on one
line, the boot guards at the end, run end to end on the official Fedora Asahi
Remix 45 image. What this kit adds is the part those guides leave to you:

| | Manual `cryptsetup reencrypt` | AsahiLocker |
|---|---|---|
| Partition selection | You identify root/boot/EFI yourself | Auto-detected, fstype-checked, and cross-checked against the target's own fstab |
| KDF parameters | `cryptsetup` auto-benchmarks — machine-dependent, and picks sha256 | Pinned argon2id + sha512, identical on every box, chosen from a menu benchmarked on your hardware |
| Boot config | You edit `crypttab`, `fstab`, cmdline, GRUB defaults and every BLS entry by hand | All rewritten, including *every* BLS entry and *every* initramfs image |
| Did it work? | You find out at reboot | 12-point verification gate refuses the reboot until it passes |
| Interrupted run | You debug the header state yourself | Detected and resumed automatically; `cryptsetup repair` path handled |
| SELinux | Relabel it yourself or boot to AVC denials | Relabelled and verified |
| Undo / recovery | Whatever you thought to save | Header backups plus a labeled bundle of every changed file |
| The Asahi footguns | `grub2-mkconfig` clobbering the ESP stub; stale U-Boot EFI entries | Boot guards install to prevent both |

If you want to understand what it changes before trusting it, `--dry-run` prints
every action, and [docs/INTERNALS.md](docs/INTERNALS.md) documents each one.

---

## Risks — read this

- **No TPM on Apple Silicon.** There is nowhere to seal a key, so you type the
  passphrase at *every* boot. That is by design, not a limitation of this tooling.
- **Forget the passphrase and the data is gone** — unless you enrolled the
  optional recovery key and can still find it. There is no backdoor. Back up the
  recovery bundle, keep the recovery key offline, and remember the passphrase.
- **Have a verified backup before you start.** Not "a backup" — one you have
  actually restored from or browsed. In-place re-encryption rewrites every sector
  of the root partition.
- **You cannot brick the Mac.** Apple Silicon DFU / System Recovery always works,
  and macOS is on separate APFS partitions this tooling never touches. An
  interrupted encryption is not fatal either: LUKS2 re-encryption is journaled
  with checksum resilience, and re-running the script detects the interrupted
  state and resumes it automatically. The header backups cover the remaining
  worst case of a damaged header.
- **LUKS protects data at rest, not boot integrity.** Only m1n1 stage 1 is
  cryptographically verified on Asahi; `/boot` is unencrypted and unsigned. An
  attacker with repeated physical access could tamper with the initramfs. See
  [What this protects, and what it does not](#what-this-protects-and-what-it-does-not)
  and the optional boot tripwire.
- **The passphrase prompt can hide behind boot text.** If the machine looks hung
  right after GRUB, it is probably waiting — type the passphrase and press Enter.
  (The deploy strips the boot splash, and `post-encryption-setup.sh` restores
  it, precisely so this prompt stays visible on the first encrypted boots.)
  
---

## Requirements

- An **already-installed** Fedora Asahi Remix system with a **btrfs** root, on
  one partition ([it is on two?](docs/FAQ.md#my-root-is-on-two-partitions)).
- Somewhere to run the encryption **from** — the script refuses to encrypt the
  filesystem it is booted from, and there is no override for that one.
  Any of the three works:
  - the **built-in RAM rescue**: nothing to plug in and nothing to install.
    `ram-rescue.sh build --arm` on the system you want encrypted, reboot, type
    `asahilocker` — see [docs/RAM-RESCUE.md](docs/RAM-RESCUE.md). It needs
    `gdisk` and about 200 MiB free on `/boot`.
  - a **Fedora Asahi live USB**. A stock Fedora ISO will not boot on Apple
    Silicon; build one with
    [`asahi-fedora-usb`](https://github.com/leifliddy/asahi-fedora-usb) as
    described in [docs/LIVE-USB.md](docs/LIVE-USB.md). If the stick looks dead
    at the U-Boot prompt, try `usb start` before anything else — an
    unenumerated, unpowered port is the usual cause.
  - a **second, minimal Asahi install** on the internal disk, for machines that
    genuinely will not boot USB. The deploy script excludes the running
    install's partitions from every menu and refuses them as targets, so the
    shared-disk hazard is handled — see
    [docs/SECOND-INSTALL.md](docs/SECOND-INSTALL.md).
- About 100 MiB free on `/boot` and 1 GiB on the root (`df -h / /boot`).
- AC power connected (the script enforces AC or >50% battery).
- `cryptsetup` ≥ 2.4 (for `reencrypt --encrypt`), `btrfs-progs` and `dracut` —
  all present in the live environment.
- 15–60 minutes, depending on partition size.

**AsahiLocker is for Fedora Asahi Remix on Apple Silicon (aarch64) only.** The
boot guards, the ESP stub handling and the U-Boot documentation all assume the
m1n1 → U-Boot → GRUB chain, and Apple Silicon is the only platform it is
developed and tested on.

**If you are not on Apple Silicon, use
[LinuxLocker](https://github.com/doug445/LinuxLocker) instead** — the same
in-place LUKS2 approach, written for everything else: it detects the distro,
filesystem and boot stack, handles systemd-boot as well as GRUB, and rebuilds
and re-signs Unified Kernel Images for Secure Boot.

---

## Frequently asked questions

Every question and its full answer is in **[docs/FAQ.md](docs/FAQ.md)**:

- [Can I encrypt Fedora Asahi Remix *after* installing it?](docs/FAQ.md#can-i-encrypt-fedora-asahi-remix-after-installing-it)
- [Does this touch or wipe macOS?](docs/FAQ.md#does-this-touch-or-wipe-macos)
- [Why do I have to type a passphrase at every boot? Can't it use the Secure Enclave?](docs/FAQ.md#why-do-i-have-to-type-a-passphrase-at-every-boot-cant-it-use-the-secure-enclave)
- [Which KDF does this use, and can I change it?](docs/FAQ.md#which-kdf-does-this-use-and-can-i-change-it)
- [Why is `/boot` left unencrypted?](docs/FAQ.md#why-is-boot-left-unencrypted)
- [Can swap leak what the encryption protects?](docs/FAQ.md#can-swap-leak-what-the-encryption-protects)
- [My root is on two partitions](docs/FAQ.md#my-root-is-on-two-partitions)
- [What happens if the encryption is interrupted — power loss, a crash, a closed lid?](docs/FAQ.md#what-happens-if-the-encryption-is-interrupted--power-loss-a-crash-a-closed-lid)
- [Will a quantum computer break this?](docs/FAQ.md#will-a-quantum-computer-break-this)
- [Can I run it unattended across several machines?](docs/FAQ.md#can-i-run-it-unattended-across-several-machines)
- [Will this work on a Mac with only 8 GB of RAM?](docs/FAQ.md#will-this-work-on-a-mac-with-only-8-gb-of-ram)
- [Does it work on anything other than Asahi?](docs/FAQ.md#does-it-work-on-anything-other-than-asahi)
- [My USB keyboard does nothing at the passphrase prompt](docs/FAQ.md#my-usb-keyboard-does-nothing-at-the-passphrase-prompt)
- [How do I check what I actually ended up with?](docs/FAQ.md#how-do-i-check-what-i-actually-ended-up-with)
- [Changing your KDF after installation](docs/FAQ.md#changing-your-kdf-after-installation)

---

## Documentation

Seven of these are also published as pages of the guide site, easier to read and
search: [live USB](https://doug445.github.io/AsahiLocker/live-usb/) ·
[U-Boot bootflow](https://doug445.github.io/AsahiLocker/u-boot-bootflow/) ·
[second install](https://doug445.github.io/AsahiLocker/second-install/) ·
[which Macs](https://doug445.github.io/AsahiLocker/which-macs/) ·
[argon2id and AES-XTS](https://doug445.github.io/AsahiLocker/argon2id/) ·
[recovery](https://doug445.github.io/AsahiLocker/recovery/) ·
[FAQ](https://doug445.github.io/AsahiLocker/faq/).

| Doc | Covers |
|-----|--------|
| [COMPATIBILITY.md](docs/COMPATIBILITY.md) | Every M-series Mac, laptop and desktop, tiered by evidence — and what a desktop changes at the passphrase prompt |
| [TESTED-SYSTEMS.md](docs/TESTED-SYSTEMS.md) | The machines behind the ✅ claims — hardware, layout, what was verified and what was found |
| [INSTALL.md](docs/INSTALL.md) | Step-by-step install, start to finish, with what each prompt means |
| [RAM-RESCUE.md](docs/RAM-RESCUE.md) | Encrypting with no USB stick and no second install: build the rescue, encrypt, resume after a power cut, remove it |
| [LIVE-USB.md](docs/LIVE-USB.md) | Building a Fedora Asahi live USB, and the three ways to boot it |
| [SECOND-INSTALL.md](docs/SECOND-INSTALL.md) | The other route: encrypting from a second minimal Asahi install when the machine will not boot USB — and removing it cleanly afterwards |
| [RECOVERY.md](docs/RECOVERY.md) | Interrupted encryption, unbootable system, corrupt header, undoing a shrink |
| [MANUAL-ENCRYPTION.md](docs/MANUAL-ENCRYPTION.md) | The whole job by hand, one command per line, then the boot guards |
| [CRYPTO.md](docs/CRYPTO.md) | The argon2id profiles in full: why `aggressive`, retuning an existing volume, never pbkdf2, the FileVault comparison, passphrase strength, GRUB's own limits |
| [FAQ.md](docs/FAQ.md) | The questions people actually ask, answered at length |
| [UBOOT-BOOTFLOW.md](docs/UBOOT-BOOTFLOW.md) | Getting to the U-Boot prompt and booting the live USB |
| [INTERNALS.md](docs/INTERNALS.md) | Every config file changed, the 12-point gate, self-repair, why `/boot` stays plain |
| [FLEET.md](docs/FLEET.md) | Deploying across several M-series boxes, and the UUID-uniqueness footgun |
| [BOOT-ENCRYPTION-STATUS.md](docs/BOOT-ENCRYPTION-STATUS.md) | **Retired research, kept as a record.** Encrypted `/boot`: what was measured on an M2 Max, and why it is not pursued |
| [BOOT-ENCRYPTION-DESIGN.md](docs/BOOT-ENCRYPTION-DESIGN.md) | **Retired, never implemented.** The encrypted-`/boot` design that research was for |

---

## Contributing

**AsahiLocker is actively developed, and good ideas end up in it.** If you
have one, open a [feature
request](https://github.com/doug445/AsahiLocker/issues/new?template=feature_request.yml)
or start a [discussion](https://github.com/doug445/AsahiLocker/discussions).
Any good free and open-source idea that keeps to the security rules gets built
into AsahiLocker itself and credited by name under
[Acknowledgements](#acknowledgements). That is how the RAM-only rescue arrived.
There is no need to maintain a separate tool for it.

Bug reports and patches are welcome — open an
[issue](https://github.com/doug445/AsahiLocker/issues) or a pull request.

Because this tooling rewrites a live root filesystem and its bootloader, a
description of what went wrong is rarely enough to act on.
**[CONTRIBUTING.md](CONTRIBUTING.md)** has copy-pasteable commands for the
things that are: a read-only diagnostic bundle, running the loopback suite and
the CI lint checks locally, dry-running the deploy, and verifying the GRUB
argon2 constraint on your own machine.

Ran it on your Mac? A [hardware
report](https://github.com/doug445/AsahiLocker/issues/new?template=hardware_report.yml)
is the most useful thing you can send, whether it worked or not.

## Audit

**AsahiLocker has been code-audited in full four times, for coding excellence** —
every script, the test suites and the documentation, checked for correctness,
safety and code quality, as independent code review of in-place LUKS2
full-disk encryption on Apple Silicon. One rule held every time: nothing
counted as a finding until it had been reproduced — against the code, on a
loop device, in a virtual machine running the official Fedora Asahi Remix
image, or on a running Mac.

**2026-09-05 — Claude Fable 5.1 (Anthropic).** The first complete audit of the
encryption path for Fedora Asahi Remix. Findings shipped as v1.10.0–v1.10.2 —
the recovery-keyslot AF-hash fix, the busy-device guard, the harden-only
guarantee — and v1.11.0 marks the audited state.

**2026-09-21 — Claude Fable 5.1 (Anthropic).** A second full audit, scheduled
for the week the second-install route landed, so the new code met a reviewer
before it met anyone's disk. Nine findings, each reproduced and then fixed,
shipped as v2.0.0 — among them a closing banner that pointed at a mountpoint the
exit trap had already released, and a live-desktop path that udisks
automounting could block. The same pass verified the tooling against every
M-series Mac the Asahi kernel boots — MacBook Air, MacBook Pro, Mac mini, Mac
Studio, iMac and Mac Pro, M1 through M3 — and recorded the result, machine by
machine, in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

**2026-11-20 — Claude Fable 5.2 (Anthropic).** A third full audit, by
Anthropic's most capable generally available model, in the week 2.1.0 and 2.2.0
added the RAM rescue, `luks-mount.sh` and one-command encryption. It read every
script, test and document for ease of use as much as for safety: what a person
actually meets when they mistype, forget `sudo`, or run a script from the wrong
place. Thirteen findings, each reproduced before it was fixed — on a loop device
or in a KVM guest running the official Fedora Asahi Remix 45 image, released
script and fixed script side by side — and the fixed tree then encrypted that
guest from the RAM rescue, passed the 12-point gate and booted. Among them:

- a passphrase mistyped at `cryptsetup`'s prompt (two entries that differ, one
  refused as too weak, a lower-case `yes`) ended the whole run, after every
  other prompt and a `btrfs check` of up to half an hour. `cryptsetup` stops
  there before writing anything; the script now proves that on the partition
  and asks again;
- a partition menu whose input had closed went round its loop for ever,
  writing to the deploy log on every pass: 1.5 GB in six minutes;
- both installers treated any argument they did not know as "install", so
  `install.sh --help` installed;
- run from a drive mounted on `/mnt`, the script mounted the target over its
  own directory and stopped *after* the encryption, unable to write the header
  copy; and on any exit, a dry run included, it unmounted whatever the
  operator had on `/mnt`;
- `luks-mount.sh mount /dev/X /mnt/` followed by `umount /mnt` left the volume
  unlocked, with a stale record; and in a UTF-8 locale it tried `/boot/efi`
  before `/boot`, so a maintenance chroot silently had no EFI partition;
- `post-encryption-setup.sh` warned that it "could not confirm crypt support"
  in the initramfs of every correctly encrypted system;
- from an install that AsahiLocker had itself encrypted, a second install
  could not be encrypted at all: the first one's mapper name was reported as a
  leftover from a previous run, with no way forward on offer.

The rest: a forgotten `sudo` that produced a log file and a page of recovery
advice for an encryption that never started, a silent exit in the
sector-alignment path, a summary that reported 4096-byte sectors for a
512-byte volume, and two tracebacks in `uboot-efivar.py`. Every script now
answers `--help` without root and refuses an option it does not know, and
four additions to the tests keep all of it that way: `tests/cli-smoke-test.sh`,
`tests/luks-mount-test.sh`, the refused passphrase in the loopback suite, and
the closed-stdin menu.

The fixes shipped as v2.2.1, and **v3.0.0 marks the audited state**, as
v1.11.0 and v2.0.0 marked the first two. A major number, because the scripts
are deliberately stricter than before: an option a script does not know is an
error, `luks-mount.sh umount` acts only on what it mounted, and a run from a
place that cannot work is refused before it starts.

**2026-12-23 — Claude Opus 5.6 (Anthropic).** A fourth full audit: every script,
test and document, and the website. It began with a Mac whose `/boot` had no room
for the next kernel. On a disk where `/boot` had been moved to a bigger
partition, the menus still recommended the old one, so this time the question
was what happens on a disk that no longer looks the way the installer left it.
More than twenty findings, each reproduced before it was fixed: on loop devices,
or in a KVM guest running the official Fedora Asahi Remix 45 image, 4.2.2 and
the fixed scripts side by side. The fixed tree then encrypted that guest from
the RAM rescue, passed the 12-point gate and booted, in the standard layout and
with `/boot` moved. Among them:

- a root on two partitions (`btrfs device add`) was encrypted by half and did
  not mount again. It is refused now, with the other partition named; once both
  are in LUKS, a configuration-only run keeps both opening at boot;
- with `/boot` nearly full, the run failed *after* the encryption, when there was
  no room for the new boot images: an encrypted root, and nothing that could
  open it. The room is measured before anything is written now;
- `grub2-mkconfig` rewrites the kernel arguments of every boot entry from
  `/etc/default/grub`. The scripts ran it, so arguments added with `grubby` were
  lost, and the by-hand repair in RECOVERY.md lost the unlock arguments it had
  just added;
- the guard on the EFI partition's GRUB stub missed a write that landed while it
  was still at work, put the old stub back over one changed on purpose, and after
  five writes in ten seconds was off until the next boot;
- `ram-rescue.sh remove --help` removed the rescue, `arm --help` armed it, and
  `uboot-efivar.py` ignored a misspelt `--dry-run` and wrote;
- the by-hand recipe went on to encrypt when making the filesystem smaller had
  failed, as it does on a full disk. That cuts off the filesystem's end, and it
  does not mount again. The two are one command now;
- the fleet guide's recipe for a cloned disk gave the EFI partition a new GUID,
  and m1n1 finds that partition by the old one;
- `post-encryption-setup.sh` took your own snapper configs off snapper's list,
  and the recovery bundle found nothing to save where LVM sits inside the
  container.

The fixes shipped as v5.0.0, and **v5.0.0 marks the audited state**. A major
number, because two kinds of disk that earlier releases went ahead with are
refused now: a root on more than one partition, and one without the room to
finish.

The design decisions are the author's; the audits check that the code keeps
them. Nothing here has changed hands.

## Acknowledgements

- **[Noah Petherbridge](https://www.kirsle.net/)** — for writing up a real
  end-to-end run of this tooling on an M3 MacBook Air in September 2026
  ("Asahi Linux with LUKS Encryption", 19 Sept 2026, on
  [kirsle.net](https://www.kirsle.net/)), including the parts that did not go
  smoothly. That write-up is where the
  second-install route came from: the observation that the machine would not
  boot a USB stick, that the deploy script assumed a live USB and defaulted its
  partition menus to the rescue install it was running from, and that the
  cleanup afterwards needs `diskutil` and a Startup Disk change. The `IN USE`
  exclusions, the hard self-target refusal, the neighbour-aware `BOOT`/`EFI`
  defaults, the `sibling` confirmation, the recovery-bundle warning and
  [docs/SECOND-INSTALL.md](docs/SECOND-INSTALL.md) all exist because of it.
- **[kernelzeroday](https://github.com/kernelzeroday)** — for the RAM-only
  rescue idea. [PR #5](https://github.com/doug445/AsahiLocker/pull/5) and
  [asahi-ram-rescue](https://github.com/kernelzeroday/asahi-ram-rescue) showed
  that `luks-deploy.sh` could encrypt a root in place from the target's own
  initramfs, with no USB stick and no second install, on a MacBook Air M1 and
  a MacBook Pro 13" M1. Those runs turned up the two bugs that stopped it: the
  silent `lsblk` exit when `/` is `rootfs`, and the missing cracklib
  dictionary that made cryptsetup refuse every passphrase.
  [docs/RAM-RESCUE.md](docs/RAM-RESCUE.md) and `bin/ram-rescue.sh` exist
  because of it.
- **[piscisaureus](https://github.com/piscisaureus)** — for the first reported
  run of `bin/ram-rescue.sh` on Apple hardware, a 14" MacBook Pro (M2 Max),
  and three reports that each arrived with the cause already found.
  [#7](https://github.com/doug445/AsahiLocker/issues/7): the build refused
  every Apple Silicon Mac, because its image check took the compiled-in
  `simple-pm-bus` driver for a missing module; the fix in 3.1.0 is the one
  proposed in the report.
  [#9](https://github.com/doug445/AsahiLocker/issues/9): the deploy's SELinux
  relabel did nothing and reported success, which from the RAM rescue left
  every file it wrote unlabeled; the report named `setfiles` and reading the
  label back as the remedy, and that is what 3.1.0 does.
  [#8](https://github.com/doug445/AsahiLocker/issues/8): there was no way to
  keep the boot splash off, and the README read as if there were.
- **[Isaza20](https://github.com/Isaza20)** — for the first report from an M2 Pro,
  a 14" MacBook Pro encrypted in place from the RAM rescue
  ([#10](https://github.com/doug445/AsahiLocker/issues/10)): a backup verified and test-restored before
  starting, the rescue booted once without encrypting anything, and every
  step of the result checked afterwards. It moved the M2 Pro from expected to
  reported in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).
- **[Jordan Anderson](https://github.com/pjordanandrsn)** — for
  [asahi-luks-setup](https://github.com/pjordanandrsn/asahi-luks-setup),
  published in May 2026. A review of it in August 2026 brought several of its
  hardware-tested lessons into `luks-deploy.sh`: the boot splash taken off so
  the first passphrase prompt is visible, the check that a keyboard driver is
  in the initramfs, a passphrase file for unattended runs, a configurable
  mapper name, `--dry-run`, and a loopback test of the encryption core. These
  were written for this project's own flow. The check that skips a second
  btrfs shrink is adapted from his.

## License and contact

MIT — see [LICENSE](LICENSE).

- **Author:** William MacKinnon ([doug445](https://github.com/doug445))
- **Email:** spilled-bowline0j@icloud.com
- **Repository:** https://github.com/doug445/AsahiLocker

Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
