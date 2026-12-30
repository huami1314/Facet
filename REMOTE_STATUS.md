# Remote Facet status — 2026-12-29

## Direction

- The previous Facet-local Terminus/XPF integration was replaced with **upstream
  Terminus** at commit `ab98ffe002422df52f26d3480f6e839ac982f51f`
  (2026-12-28). Kernel layout, KASLR, exact-kernelcache parsing, ANE/socket
  carrier selection, MTE pointer handling and teardown all come from upstream.
- All lara runtime files, models, bridge code and `Terminus-lara.log`
  diagnostics were removed. `FacetDynamicOffsets.*`, `target_profile.*` and
  the static XPF archive were also removed from the app target and repository.
- Facet's own process lookup uses Terminus's derived PID-hash descriptor and
  live `proc_ro -> task` relationship. No per-device kernel address or profile
  row is stored in Facet.
- 42-bit targets keep the verified socket carrier; Facet skips the ANE bulk
  session on socket targets and never reactivates ANE for file reads. Non-socket
  targets use Terminus's public bulk-read session.
- Initialize runs a real reversible read/write/restore proof inside Terminus's
  reversible scratch span before reporting ready.

## New feature integration

- **SpringBoard RemoteCall** (`Sources/RemoteCall`, `RemoteCallTool.swift`):
  vendored the upstream Terminus Duo RemoteCall engine and added an additive
  generic operation callback (`krw_duo_perform_operation` / `RCDuoRemote*`).
  The tool exposes `getpid`, status bar time format, hide icon labels, dock
  columns, home screen grid, upside down, floating dock, grid app switcher,
  UIKit debug overlay and performance HUD through the verified socket-only
  session.
- **Hidden SpringBoard plists** (`HiddenSpringBoardTool.swift`): with system
  file access active, opens SpringBoard, Preferences, Managed Preferences,
  SpringBoardHome, SpringBoard Cache and BackBoard directories in the file
  browser, and provides hidden preference toggles for BackBoard, SpringBoard,
  GlobalPreferences, Pasteboard, App Store and Notes.
- **Material recipes** (`MaterialRecipeStore.swift`, `DesktopMaterialTool.swift`):
  ported lara-f2's recipe editing behavior — preserve the original plist
  structure, use CoreMaterial color-matrix filtering for normal surfaces and
  plain tinting for Control Center background, and recognize both transparent
  formats when reloading state.
- All existing Facet tools remain in the target (fonts, desktop materials,
  Liquid Glass, status bar, lock screen, icons, badges, Wallet, camera,
  AirDrop, watch pairing, CarPlay, OTA, accent color, etc.).

## Validation completed

- Build: `** BUILD SUCCEEDED **`; executable is Mach-O arm64e (non-fat).
- Unsigned IPA: `/Volumes/DATA/Facet/build/Facet-0.3.0.ipa`
- Group-test copy: `/Volumes/DATA/Facet/build/Facet-0.3.0-group-test.ipa`
- Offline iPhone19,7/24A446 test copy:
  `/Volumes/DATA/Facet/build/Facet-0.3.0-group-test-offline.ipa`
  (bundles the exact raw kernelcache so first-run download is skipped)
- Build stamp: **`20261228T153747Z-9110862`**
- Standard SHA-256:
  **`7efe4af926265490244d225184e3f2f03f77183262ccab75d524365ff4e39f63`**
- Offline iPhone19,7 SHA-256:
  **`3b499e467ee1cd991d428380d33e9712692f07f162e2e035c91d835e752a06f4`**
- All 12 Terminus template resources in the app bundle match the sizes and
  SHA-256 values declared in `target.m`.
- Host regression checks passed: passcode theme/import, Lock Screen archive,
  keypad artwork/filesystem transactions, status bar archive, organizer prompt.
- Package inspection finds no lara runtime/models, `FacetLara*` strings,
  `Terminus-lara`, XPF, old target-profile files, or legacy `s2/s4/s5/s10`
  templates. The app bundle contains the upstream Terminus carrier set.

## Hardware validation boundary

- No physical device was touched by the remote agent.
- The user separately ran upstream Terminus `main-latest` on `iPhone19,7 /
  24A446`: the main app reached `READY` with the socket carrier, and the
  offline-kernelcache Demo completed RemoteCall successfully. That validates
  the upstream Terminus stack on this device class, **not this exact Facet
  build**.
- This Facet build still needs volunteer/device validation for: Initialize +
  reversible probe, background deinit, file/sandbox access, the new
  RemoteCall actions, hidden plist reads/toggles, and the updated material
  writer.
- The standard IPA does not bundle a kernelcache and downloads it on first run,
  like upstream Terminus. The offline iPhone19,7/24A446 test IPA bundles the
  exact raw kernelcache in the app bundle.

## Known limitations

- The lara-f2 RemoteView action set was ported (including Floating Dock); the
  large Cyanide Home/Status catalogs (Axon, Gravity, etc.) were not ported.
- `hide icon labels` applies the SBIconView default-region swizzle; existing
  labels may require a respring to redraw.
- RemoteCall actions that are memory-only revert after SpringBoard restarts.
- The additive generic RemoteCall helpers are local to Facet and have not been
  submitted upstream.
- Do not push to GitHub or publish releases from the remote environment.

## APFS ownership primitive (`FacetKRWFileOwn*`)

- Confirmed local lara `apfs.m` layout: `apfs_fsnode.ino=0x08`,
  `uid=0x80`, `gid=0x84`, `mode=0x88`; `vnode.v_data=0xe0`.
- Confirmed 24A446 profile offsets match FilzaJailed27's iOS 26/27 table:
  `proc.p_fd=0xd0`, `fd_ofiles=0x28` (Facet uses combined `proc+0xf8`),
  `fd_cdir=0x48` (combined `proc+0x118`), `fileproc.fp_glob=0x10`,
  `fileglob.fg_data=0x38`, `vnode.v_data=0xe0`, `v_writecount=0xb0`,
  `v_mount=0xd8`.
- Added `FacetKRWFileOwnRead`, `FacetKRWFileOwnPath` and
  `FacetKRWFileOwnTree` to `FacetKRWFile.h/.m`:
  - resolves vnode via open() descriptor, chdir `fd_cdir`, or parent vnode
    name-cache fallback;
  - validates kernel inode/uid/gid/mode against `lstat()` before any write;
  - writes the 8-byte uid/gid owner word through Terminus `krw_kwritebuf`
    (no split 32-bit writes), verifies both kernel readback and `lstat()`;
  - refuses symlinks, non-APFS/read-only volumes, protected roots, and
    `_CodeSignature` / `SC_Info`;
  - tree walker skips `_CodeSignature` / `SC_Info` and symlinks.
- This is the DAC bypass primitive needed before wiring real app-bundle
  `Assets.car` / loose PNG icon replacement; no bundle asset writer has been
  enabled yet.

## Socket carrier safe-state (arm/park)

- `krw_socket.m` now parks the original six receive-queue words with byte
  count zero at the end of socket setup and after every public socket
  read/write exit (including failure/rollback paths). The fake M_EXT mbuf is
  re-armed at operation entry and `_socket.armed` prevents duplicate toggling.
- `_socket` retains `pageAlias` and `scratchAddress` for re-arming.
- Nested read/write calls inside a write operation share the outer arm state;
  standalone `krw_kwrite64_exact_noreadback` also wraps its store-chunk call.
- Build succeeds (`** BUILD SUCCEEDED **`). No `iphone-cli` or connected device
  was available in this session, so hardware arm→read→park→arm→write→park
  validation remains for the device side.

## Arm-hold read sessions and aned orphan cleanup

- Added `krw_socket_arm_hold_begin()` / `krw_socket_arm_hold_end()` and
  `_socket.armHoldDepth`: a held socket stays armed across multiple public
  reads/writes and is parked when the outer hold ends.
- `duo_milestone.m` `RCReadSessionBegin/End` now send a real read-session
  request to the worker on socket targets; the worker holds the socket armed
  for the whole read-dense RemoteCall section and parks on end/disconnect.
  `RCDemoResolveTarget` is also wrapped in one hold.
- Facet file setup, APFS `OwnRead` and `OwnOneUnsafe` use the hold API around
  their read-heavy chains, reducing one-arm-per-8-byte-read behavior.
- Added `FacetKRWFileCleanAnedOrphanCache`: scans
  `/private/var/mobile/Library/Caches/com.apple.aned` and
  `/private/var/tmp/com.apple.aned`, temporarily chowns directories to mobile
  through the APFS ownership primitive, unlinks orphan `.hwx` files older
  than five minutes, and restores directory ownership. `AnedCacheCleaner`
  runs it after sandbox activation (6-hour gate, 30-minute periodic retry
  timer).
- Build succeeds (`** BUILD SUCCEEDED **`). Hardware validation of the new
  arm-hold session and `.hwx` cleanup still requires the device side.

## Legacy S9 (iPhone17,2 / 24B156) zero64 fix

- Resolved the supplied `iPhone17,2` `24B156` kernelcache with
  `krw_kernel_layout_resolve`: `legacyGeometry` (read planes 235/236, write
  planes 91/92, `readPostObjectLinkOffset=0`), ANE generation 16.
- With live ANE subtype 9, `KRWTargetConfigure` selects `read_s9_template`
  and `zero_s9_template` (`zeroMapCount=1`, `transientZeroWrite=NO`).
- `zero_s9_template` (compiled `-t h17`) was verified on the Mac against
  ANEServices: its runtime graph has the same 10 common inputs + 1 output
  shape as `zero_s6_template`. Its load completes `loaded=1` with a live
  handle and no error, but `zero64AtAddress` only accepted H12/S6/H13 or the
  pinned post-store reject, so init failed with
  `zero64 did not reach the pinned post-store failure`.
- Fix: added `s9Completed` acceptance in `krw_ane_write.m` for subtype 9,
  `zeroMapCount=1`, `loaded=1`, handle nonzero, no exception/loadError, and
  `numInputs=10 / numOutputs=1`; extended the failure text to report
  inputs/outputs/exception.
- Facet release app builds successfully; offline test IPA for
  iPhone17,2/24B156:
  `/Volumes/DATA/Facet/build/Facet-0.4.3-s9fix2.ipa` (no kernelcache
  embedded). Hardware validation pending.

## A18 Pro follow-up: `populateBindIO` panic fix

- The first S9 fix let init pass `zero64`, then the device panicked in
  `AppleH16ANEInterface.populateBindIO` (`brk #0x800` bounds assertion) from
  `programLoadFromMachoFile` / `ANE_DoProgramCreate` (panicked task: `aned`).
- Symboling the panic showed the next ANE program creation was colliding with
  the still-live malformed S9 zero program: completed zero/max/read results
  were only scheduled for delayed unload, not synchronously released when the
  caller did not retain the ticket.
- Fix: added `releaseTransientLoadResult:error:` (acknowledge + drain pending
  unloads, 5 s bound) and call it from `zero64AtAddress`,
  `write64MaxAtAddress` and `aneRead64AtAddress` for completed results not
  returned to a ticket-owning caller. Added the H17 `write64_max` completed
  shape `7 inputs / 1 output`. Subtype 9 now sets
  `transientZeroWrite=YES` for legacy geometry too, skipping the 1,056-field
  exact-scratch warmup and going straight to socket setup.
- Updated offline test IPA:
  `/Volumes/DATA/Facet-0.4.3-s9fix2.ipa` (also
  `/Volumes/DATA/Facet/build/Facet-0.4.3-s9fix2.ipa`), SHA-256
  `3254cc32ee17e9855afbb31fc6c0f79666be76bab2a82b3969f41db3917ee210`.
  No kernelcache is embedded (the app uses its normal kernelcache source /
  cache). Build: `** BUILD SUCCEEDED **`. Hardware validation pending.

## H17 random panic fix (shared host_statistics cache residue)

- Device report on iPhone17,1/24B156: repeated Terminus init, socket
  selection, read/write probe and background closes all passed, but a later
  kernel data abort occurred in a WeChat thread at
  `ipc_kobject_server -> ... -> host_statistics64 -> memmove`, reading a
  corrupted cached-data pointer `0x25c56` from the shared
  `host_statistics64` cache slot (`bulkReadControlBase`, static
  `0xfffffff00b754218`).
- Root cause: H17 legacy was using the one-map `zero_s9_template`, whose load
  completes `loaded=1` and can republish parser residue into the target after
  returning. When that target is a shared `host_statistics64` cache pointer,
  another process can observe the transient small value and panic.
- Fix: subtype 9 now uses the two-map H18 zero carrier (`zeroMapCount=2`) for
  both redirect and legacy geometry, matching the older H17 legacy profile and
  the hardware-validated H17 redirect plan. Its zero load reaches the
  synchronous pinned post-store reject, leaving no completed transient zero
  program/residue. `transientZeroWrite=YES` remains enabled.
- New clean test IPA (no embedded kernelcache):
  `/Volumes/DATA/Facet-0.4.3-h17fix3.ipa` (also
  `/Volumes/DATA/Facet/build/Facet-0.4.3-h17fix3.ipa`), SHA-256
  `c12cbc9e61d63dfdcb3a9795b1723bd159d5d826a973eeead283ac430f465ea3`.
  Build: `** BUILD SUCCEEDED **`. Hardware validation pending.

## iPad13,8 / M1 24A446 panic fix (software kalloc tag on non-MTE 42-bit)

- Device report: iPad13,8 (iPad Pro M1, T8103) on 27.0.1/24A446 panicked
  deterministically in the `Facet` process at
  `host_statistics64 -> memmove`, faulting on source pointer
  `0xf8fffe111e1545d0` (canonical `0xfffffe111e1545d0` with tag nibble `8`).
- The pointer was stored in the shared host_statistics64 cache slot
  `bulkReadControlBase+0x18` (`0xfffffe003bc781e0`). Terminus's internal
  socket setup read a tagged 42-bit kernel pointer, preserved the kalloc tag,
  and passed it to `bulkReadAtAddress`, which wrote the tagged address into
  the cache slot. On non-MTE M1 hardware the kernel's direct memmove cannot
  dereference the tagged virtual address and panics.
- Fix: added `KRWTargetHasHardwareMTE` and `KRWAddressForKernelAccess` in
  `krw_util`. On 42-bit kernels without FEAT_MTE/FEAT_MTE2, strip the tag
  nibble to the canonical address; on MTE hardware preserve it; leave 39-bit
  addresses untouched. Applied to bulk read/observed writes, socket
  read/write/store and socket/pageAlias setup, and ANE read/write/zero entry
  points so internal socket-setup pointers are covered too.
- New clean test IPA (no embedded kernelcache):
  `/Volumes/DATA/Facet-0.4.3-ipadfix4.ipa` (also
  `/Volumes/DATA/Facet/build/Facet-0.4.3-ipadfix4.ipa`), SHA-256
  `2b29b94ec257ee388b794f4c38ad80b3eaf422b16575bf2e6c11789485b1677f`.
  Build: `** BUILD SUCCEEDED **`. Hardware validation pending.
