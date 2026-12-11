# zacOS — notes for Claude sessions

zacOS is a Linux distribution: Ubuntu 26.04 LTS base + KDE Plasma 6 on Wayland, with a desktop
whose layout follows macOS conventions (top menu bar, centred dock, window buttons on the left),
and every customisation shipped as our own `.deb` packages. This repository is the build system;
its output is a bootable, installable ISO. **The repository is public.**

The owner writes Thai: answer in Thai. `docs/PLAN.md` and `docs/TUNING.md` are in Thai with
English technical terms; code and comments are in English.

## Start here

- `docs/PLAN.md` — the spec: decisions, mandatory build rules (section 4), milestones with
  acceptance criteria, and a status table at the top. Keep the status table current.
- `docs/TUNING.md` — every tuning value with its reason.

## How the owner wants the work done

1. The main session plans and **reviews**. Implementation of each milestone is delegated to a
   subagent running on Opus, briefed with the relevant plan section plus what is already known.
2. The implementer does not commit. The reviewer reads the whole diff, re-runs lint, the build and
   the boot tests itself, looks at every screenshot, then sends a fix list or accepts.
3. Accepted milestones are fast-forwarded onto `main`. Work in progress lives on a working branch
   and may contain `WIP:` checkpoint commits that have not been reviewed.
4. Report plainly: anything not actually run is named as untested.

## Build and test

Needs a Linux host (Ubuntu/Debian, or WSL2) and root: the build uses debootstrap, chroot and mount.

Host packages: `make debootstrap ubuntu-keyring python3 curl gpg` to build, `qemu-system-x86 ovmf`
for boot tests, `shellcheck grub-common` for lint. Everything else comes from a tools chroot.

```
sudo make iso PROFILE=full BROWSER=firefox   # the image users get -> build/iso/*.iso
sudo make iso PROFILE=dev BROWSER=falkon     # fast image without firmware, for QEMU
sudo make test-boot PROFILE=dev              # BIOS + UEFI self-test in QEMU
sudo make test-boot PROFILE=dev TEST_ARGS="--mode uefi-sb"   # with Secure Boot enforced
make lint
```

Stages are cached under `build/` (git-ignored); `make clean` keeps downloaded packages,
`make distclean` removes everything.

## Things already learned (do not rediscover)

- **Packages are installed with Recommends.** Deliberate omissions go in
  `config/packages/exclude.list` with a reason; the build fails on any unsatisfied Recommends that
  is not listed. Installing without Recommends silently dropped Wi-Fi, logind sessions, AppArmor
  and Ubuntu's hardening sysctls.
- **`ID=zacos` in os-release confuses tools keyed on the distribution id.** unattended-upgrades
  matched no origin until zacos-core named Ubuntu's origins explicitly. Expect the same class of
  problem with other Ubuntu tools and verify each one when it is added.
- **Build chroots are isolated on purpose:** private `/dev` with pseudo-devices only, read-only
  `/proc/sys`, no `CAP_MKNOD`. If a maintainer script fails because of that, find out what it
  wanted; do not loosen the isolation.
- **Boot self-test hook:** the ISO's GRUB adds a self-test entry only when the SMBIOS product name
  is `zacos-selftest` (set by `tests/boot-qemu.sh`), so the tested ISO is the shipped ISO.
- AppArmor profiles are not loaded in a casper live session (Ubuntu's behaviour); installed
  systems load them at boot. The self-test loads them itself to prove they work.
- Ubuntu's 7.0 generic kernel already has `HZ=1000`, `PREEMPT_DYNAMIC` (default lazy) and
  sched_ext. We set `preempt=full`; a custom kernel (M6) would add little for smoothness.
- No Apple assets, fonts, names or trademarks in anything shipped; lint scans for the names.
- Public repository: no secrets and nothing host-specific (paths, proxies) in any file.
- Development so far ran in a sandbox without KVM (QEMU under TCG is slow) and with network
  access limited to the Ubuntu archive and GitHub. Hence `BROWSER=falkon` in all tested builds:
  the Firefox (Mozilla APT repository) and Flathub paths have never been exercised.
  `tests/boot-qemu.sh` always uses TCG; using KVM when the host has it is not implemented yet.

## Current state

- **M1** (build system, bootable BIOS/UEFI ISO, system tuning, security baseline): accepted, on `main`.
- **M2a** (desktop engine: Plasma packages, session, system-wide defaults, top bar + dock layout
  with stock widgets, headless screenshot harness `make shots`, desktop checks in the boot test):
  in progress on branch `claude/sharp-faraday-o7sdvz` as WIP commits, **not yet reviewed**.
- **M2b** (visual identity: colour schemes, Plasma style, window decoration, icon theme,
  wallpapers, the plasmoids `org.zacos.menu` and `org.zacos.appname`): not started; it iterates
  through the harness M2a provides.
- **M3–M6**: not started; see the plan.
