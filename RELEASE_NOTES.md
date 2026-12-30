# Facet 0.3.0 — Latest Terminus Backend

## Supported scope

This is an initial KRW release, not a claim that every iPhone/iPad is already
hardware-validated.

- iOS/iPadOS 27.0–27.2.1, subject to the exact kernelcache and ANE family.
- Kernel layout, KASLR, ANE/socket carrier selection and MTE pointer handling
  come from upstream Terminus commit `ab98ffe` (2026-12-28). The old XPF
  dynamic-profile handoff and all lara runtime files/models are removed.
- Facet resolves its own process through Terminus's derived PID-hash
  descriptor and live proc_ro/task chain. No static per-device kernel address
  or profile row is stored in the app.
- 42-bit targets keep the socket carrier after initialization; file access
  does not reopen the ANE bulk session on socket targets.
- iPhone19,7 / 24A446 is the author's current device; the upstream Terminus
  Demo passed socket-only RemoteCall there, while this exact Facet build still
  needs on-device validation.

## Included

- Real KRW-backed system font replacement and material/UI presets.
- Upstream Terminus exact-kernelcache layout derivation, KASLR cache, dynamic
  ANE/socket carrier, and a reversible read/write/restore probe on Initialize.
- Read-only proc/fileglob/vnode/mount layout validation before writes.
- SpringBoard RemoteCall tool over Terminus's verified Duo session: getpid
  self-test, status bar time format, hide icon labels, dock columns, home grid,
  upside-down, grid app switcher, UIKit debug overlay and performance HUD.
- SpringBoard plist and hidden settings tool: opens SpringBoard/Managed
  Preferences locations once system file access is active, plus hidden toggles.
- Material recipes now preserve the original plist layout and support both
  CoreMaterial color-matrix filtering and plain tinting.
- SFUI variable-font skeleton retention, vertical-metric scaling, PingFang UI
  collection generation, and Restore Default Fonts.
- Explicit Apply → Refresh SpringBoard flow. Opening a page never writes.
- Original-file backups and restore-default actions.
- Background session cleanup through Terminus `krw_deinit`.
- Explicit read/write/restore proof before ready.
- No MobileGestalt editor (use GestaltX).

Changes are file/page-cache based and revert after reboot. Some material
presets may need a manual Apply again after later SpringBoard reloads. iOS 27
material effects still vary by surface; unsupported or unverified targets are
shown as such rather than reported as universally working.

## Package

The IPA is unsigned arm64e for AltStore, TrollStore, or Sideloadly. Build with:

```sh
./scripts/build-release.sh
```
