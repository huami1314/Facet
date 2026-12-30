# Changelog

English | [简体中文](CHANGELOG_ZH-CN.md)

## [0.4.8] - 2026-12-31

Supports iOS/iPadOS 27.0–27.2.1.

### Fixed

- Fixed some symbols showing up blank after applying a font.

## [0.4.7] - 2026-12-31

Supports iOS/iPadOS 27.0–27.2.1.

This release fixes symbols going blank after applying a font, improves how Japanese kana is applied, and completes the Simplified and Traditional Chinese localization.

### Fixed

- Fixed many symbols (such as ★ ① ②) showing up blank after applying a font.
- Improved Japanese kana application so it takes effect on more devices.
- Completed previously English-only text in Settings (Simplified and Traditional Chinese for the Font, Home Screen and Utilities pages).

## [0.4.6] - 2026-12-31

Supports iOS/iPadOS 27.0–27.2.1.

This update brings full, professional font editing and selection: import one font and have Facet apply it across English, Chinese, Japanese and Korean automatically, plus battery-number font support and Lock Screen clock improvements.

### Added

- System font, one tap: import a single font and apply it everywhere it has glyphs for — English, Chinese, Japanese, Korean, the Lock Screen clock and the battery numbers — in one go. Characters the font doesn't include keep the current system font.
- System font: Japanese, Korean and Battery / Status Bar are now targets, and the right font is chosen automatically per language. You can still pick one target to replace just that file.
- Built-in font editor: adjust character size (how large the glyphs are within their spacing) and line spacing for the font you apply.
- Home Screen: set app icon size and adjust horizontal and vertical spacing, with values that don't fit limited automatically.
- Home Screen: option to remove the Dock background.
- Home Screen & Dock changes are remembered and re-applied automatically after the Home Screen refreshes or the device restarts.

### Changed

- Reorganized the Home Screen & Dock page: each tweak is a single switch with its settings shown inline.
- Facet keeps working when you switch to another app and come back, instead of starting over.
- Completed the English localization.

### Fixed

- Fixed Home Screen icons bunching up, overlapping or misaligning after changing the number of columns or rows.
- Fixed changing the Dock column count disturbing the Home Screen icon layout.
- Fixed Chinese full-width punctuation leaving an extra empty space after applying a font.
- Fixed symbols the font actually contains (math signs, enclosed numbers, misc marks, Greek, …) showing blank after applying a Chinese/Korean font — the replacement now carries the font's full coverage.
- Fixed brackets/parentheses overlapping into the next character.
- Lock Screen clock font: fixed digits built from shared shapes rendering wrong, and kept tall digits within the clock's height.

## [0.4.5] - 2026-12-30

Supports iOS/iPadOS 27.0–27.2.1.

### Added

- Lock Screen clock font: import any font to restyle the Lock Screen clock digits, with adjustable size and spacing and a live preview.
- Status bar clock: optional live-ticking seconds (off by default).

### Fixed

- Fixed app icon replacement not taking effect for certain apps.

## [0.4.4] - 2026-12-29

Supports iOS/iPadOS 27.0–27.2.1.

### Fixed

- Fixed the A18 / M5 (iPhone 16 series) devices being unsupported.
- Fixed SpringBoard becoming laggy after using the status-bar clock seconds.

### Changed

- App icon changes now batch — change several apps, then refresh the Home Screen once.

## [0.4.3] - 2026-12-29

Supports iOS/iPadOS 27.0–27.2.1.

### Added

- **Status bar clock seconds**: when the time format includes seconds, the clock now ticks live every second instead of only updating each minute.
- **Custom path replacement (advanced)**: in System Font, replace the font at any system path you specify with a font you pick.
- **Auto target on import**: importing a Chinese font now auto-selects the Chinese target, so a Chinese font no longer looks "too large" on the English slot.
- **Sort apps by icon color**: a new Home Organizer option that arranges apps into a color order.

### Fixed

- Fixed initialization, file access, and "Apply" failing/crashing on more device models, so applying changes now works on those devices.
- Fixed importing fonts from files other apps provide.
- Removed an incorrect signing/Bundle ID warning that could appear even when everything was working.
- Various stability fixes.

## [0.4.1] - 2026-12-29

Supports iOS/iPadOS 27.0–27.2.1.

### Fixed

- Fixed known issues.

## [0.4.0] - 2026-12-29

Supports iOS/iPadOS 27.0–27.2.1.

### Added

- **Real App Icon** (Tools → Real App Icon): replace an app's actual Home Screen icon, with separate **light and dark** icons — set a dark icon even for apps that don't ship one. Automatic backup and one-tap restore. Apps that use the new iOS 26 layered icon are detected and flagged as possibly unsupported.
- **WeType (微信输入法) Skin** (Tools → WeType Input Method Skin): recolor the keyboard and replace its key and toolbar icons, import `.zip` skin packs, separate light/dark configs, automatic backup and one-tap restore.
- **System Font replacement**: replace the system font (iOS 27 compatible).
- **SpringBoard tweaks**: status-bar time format, hide icon labels, Dock columns, Home Screen grid, grid App Switcher, upside-down mode and UIKit debug overlays, plus SpringBoard preferences / hidden settings.

## [0.2.6] - 2026-12-21

### Added

- **AirDrop Permanent “Everyone” Mode** (Tools → AirDrop): removes the 10-minute automatic revert back to “Contacts Only” across all regions (including Mainland China models). Applies immediately without rebooting or respringing, with optional direct “Everyone” switch and one-tap restore.
- **Apple Watch Cross-Version Pairing** (Tools → Watch Pairing): unlocks `NanoRegistry` compatibility bounds and retired chip-ID restrictions so lower-iOS iPhones can pair newer watchOS watches without updating iOS, and newer iOS can pair older Apple Watch models (existing paired Watch data is preserved).
- **Liquid Glass Customization** (Tools → Liquid Glass): live preview card; applies on Refresh SpringBoard:
  - **Hide iOS 27 black drop shadows under clear Liquid Glass**: removes the dark shadows beneath transparent Liquid Glass controls and bars for a cleaner appearance.
  - **Per-surface rim highlight removal**: strip bright specular borders independently on the Dock, folders, widgets, or across all surfaces while keeping glass refraction.
  - **Surface & app controls**: revert Dock to classic blur, enable flat Home Screen icons, enable Liquid Glass on older-SDK apps, override developer `Info.plist` Liquid Glass opt-outs, and adjust highlight/border opacity.
- **CarPlay Wallpaper Replacement** (Tools → CarPlay Wallpaper): preview Dark and Light CarPlay wallpapers, replace single or batch slots at native dimensions with automatic backups and restore; reconnect CarPlay to apply.
- **New System Tweaks** (apply on Refresh SpringBoard): **numeric cellular RSSI (`dBm`) in status bar**, **single-tap status bar to open Control Center**, **suppress “No SIM Card Installed” alerts**, **allow window resizing for all apps**, skip unlock icon fly-in animation, disable App Switcher snapshots, disable wallpaper parallax, allow notification banners during screen sharing, haptic tap on Raise to Wake, and show internal diagnostic widgets.
- **Lock Screen Passcode Theme** (#23): import `.passthm` or ZIP archives containing `0–9` key artwork, preview all ten keys, apply at native dimensions with verified backups, save themes locally, and restore original artwork.
- **Wallet Card Face gallery, text overlay, bulk apply & skin packs** (#41): 50+ built-in card designs across 8 categories, custom text overlay in the crop sheet, bulk apply across all Wallet cards, and `.json` skin pack import/export.
- **Batch PNG icon import, Status Bar SIM badges & presets, Settings transfer & AI Organizer options** (#5, #30, #76, #82): batch-import `bundleID.png` icon folders, customize or hide primary/secondary SIM badge labels (#68), named status bar presets, full settings/presets JSON export & import, advanced AI Home Organizer API parameters, and backup card artwork thumbnails & full-size preview.

### Improved & Fixed

- **System file write safety hardening**: added strict per-key `SystemStatus.framework` subclass validation and live `STStatusBarData` unarchive verification before writing `StatusBarOverrides.archive`, removed premature file truncation, and added byte-for-byte readback verification with automatic rollback.
- **Refined per-module activation & `cfprefsd` cache synchronization**: flushes `cfprefsd` before and after preference file writes so Refresh SpringBoard immediately loads updated `.GlobalPreferences` / domain keys without reverting them, posts Darwin reload notifications (AirDrop applies immediately, Camera and Safari apply on app relaunch), and shows a floating Apply bar whenever changes are pending.
- **Fixed iOS 17 / 18 `NSFileProviderErrorDomain -1005` on Library grants** (#66, #69, #81).
- **Fixed custom icons opening `facet.local` in browsers / in-app browsers** (#64, #70, #78).
- **Fixed iOS 16 Wallet photo picker crop sheet (#73), AI Home Organizer folder app retention, and Backups tab reload loop (#50, #72)**, and updated compatibility docs to iOS 27.3 (#55, #59).

## [0.2.5] - 2026-12-16

### Improved

- **Auto-activate Sandbox Token**: Opening **About → Sandbox Token (blobswap)** now automatically activates and refreshes the transferable sandbox-extension token in the background once per session (without overwriting your clipboard or showing a popup), so you don't need to tap Activate every time you revisit the page.

## [0.2.4] - 2026-12-16

### Added

- **Built-in Activation Helper (Generate & Copy Sandbox Token)**: Facet can now grant and issue transferable read-write sandbox-extension tokens (`Containers/Data/Application`, `Media`, `Library`) directly from **About → Sandbox Token (blobswap)** and copy them to the clipboard, so other Bundle IDs (another Facet build or other hotd0g tools) can paste and run without an explicit App ID match.

### Improved

- Clearer XPC / Bundle ID mismatch error message guiding users to match the Bundle ID to the signing certificate's App ID or sign via SideStore / AltStore / LiveContainer / a wildcard certificate.
- Fixed `isUnsandboxed` detection so importing a `/private/var/mobile/Media` sandbox token can no longer falsely classify a sandboxed build as TrollStore unsandboxed.

## [0.2.3] - 2026-12-14

### Added

- **iPhone Duo & iPad adaptive display support**: supports full-screen resizing on unfolded inner displays and all orientations without triggering the unadapted compatibility prompt.
- **Expanded Camera switches** (automatically filtered by device model and iOS version):
  - Always-on top indicators: live physical lens aperture, manual focus position, and Dual Capture front PIP indicator.
  - Practical switches: single shot on self-timer (disables 10-photo burst), preserve all Camera settings, night starburst mitigation, C2PA provenance capture, orientation guide overlay, mute video recording audio, and alternate Camera UI layout.
  - Advanced overrides: Personal Photographer mode (iOS 27+), plus Smart Framing, Cinematic audio mixing, TrueVideo, and Ultra Wide/Telephoto Night mode on older models.
- **Four new System Tweaks groups** (all with in-place backups and one-tap restore):
  - **Display**: high refresh rate and Variable Refresh Rate (VRR) on external USB-C displays.
  - **Safari**: unlimited tabs (removes the 500-tab limit) and built-in automatic dark mode for web pages (iOS 27+).
  - **Clipboard**: disable Universal Clipboard while keeping Handoff, announce all silent background pastes, and play a sound on paste.
  - **Accessibility**: hide the Back Tap confirmation banner, enhanced percussion/vocals in Music Haptics, and AssistiveTouch bubble mode.

### Fixed

- Fixed Call Tones silencing failing on iOS 27 devices where `StopDisclosure.caf` is absent or replaced by a directory.
- Fixed preference backup permission errors when saving System Tweaks or Camera switches on some systems.
- Fixed "Dual front & rear video" resetting after a force restart.

## [0.2.2] - 2026-12-14

### Fixed

- Since 0.2.0, System Tweaks (and other modules) failed with "Could not obtain access: NSPOSIXErrorDomain 1" — the in-place backup folder is hidden, and FileProvider refuses to grant hidden items; the grant now falls back to the `Library` token, which covers it.

## [0.2.1] - 2026-12-14

### Fixed

- Severe lag / second-generation freeze in the AI Home Organizer — streaming updates are throttled to ~10fps, the plan preview layout is computed once and cached, the message list is lazy, and the miniature page cards skip redraw when unchanged.
- Connecting to a self-hosted / plain-HTTP (`http://…`) AI endpoint was blocked by App Transport Security — added an ATS exception to allow non-HTTPS endpoints.

## [0.2.0] - 2026-12-14

### Added

- **AI Home Organizer**: reads and writes the Home Screen layout directly via `hotd0g` — no pairing, no computer, no VPN tunnel — and applies via a NeoSpring refresh.
  - Conversational organizing over any OpenAI-compatible endpoint (SSE streaming; works with DeepSeek / OpenAI / OpenRouter / Gemini, etc.) with a customizable style prompt; live reasoning display with a "Thinking Ns / Thought for Ns" timer, collapsed by default and expandable to the full chain.
  - Composer uses native iOS 26 Liquid Glass (interactive), expands to a large editor on focus, switches models from a picker, attaches reference images (vision models), and the send button becomes a stop button while generating.
  - Preview before applying: the chat renders a miniature of the resulting layout plus each folder's contents; nothing is written until you confirm.
  - When a request can't be met or has several approaches, the AI asks back and offers tappable options (or type your own).
  - Compact the layout to a target page count: folders, loose apps, and widgets are repacked across the grid, so the page count follows the content.
  - API-free local actions: sort by name (A–Z / Z–A), dissolve folders on selected pages, multiple layout snapshots with one-tap restore.
  - Before writing, it verifies app and widget conservation and a valid layout structure, backs up in place, and keeps the Dock untouched; any failed check aborts without writing.
- **In-place backups**: Wallet card face, custom icons, badges, status bar, system tweaks, and call tones now store backups in their system directories, so they're still recognized and restorable after reinstalling Facet.

### Changed

- Home tools are sorted by rendered title width, shortest to longest.

### Fixed

- On devices without iCloud Drive enabled, `hotd0g` couldn't obtain its carrier and failed — it now falls back to the app's own container, so everything works without iCloud Drive.
- Custom Icons: removing a WebClip on restore failed ("no access") — deletion now goes through `hotd0g` instead of the unprivileged file API.

## [0.1.10] - 2026-12-13

### Added

- **Sandbox Token (`YangJiiii/blobswap` compatibility)**: added **About → Sandbox Token (blobswap)** to import and consume sandbox-extension tokens from the `hotd0g` activation helper, allowing Facet to run with any custom Bundle ID alongside other `hotd0g` tools on a single explicit-App-ID certificate.

## [0.1.9] - 2026-12-13

### Added

- **Control Center Widgets**: added iOS 18+ Control Center buttons (**Clear Badges & Respring**, **Clear All App Badges**, and **Refresh SpringBoard**).
- **Shortcuts (App Intents)**: added **Clear Badges & Respring**, **Clear All App Badges**, **Clear App Badge** (pick any single app), and **Refresh SpringBoard** actions.
- **System Tweaks**: moved **Show seconds in system time (`HH:mm:ss`)** into its own **Date & Time** section and clarified it does not affect the status bar.

## [0.1.8] - 2026-12-13

### Added

- **App Badges**: customize Home Screen red notification badges (any number or text) or clear all badges at once.
- **System Tweaks**: renamed from SpringBoard Tweaks and added **Show seconds in system time (`HH:mm:ss`)** with force-restart guidance.
- **Camera**: added a dedicated Camera tool with verified native switches (Live histogram, Telephoto zoom PIP, Viewfinder pro indicators / shutter speed / white balance, Dual front & rear video).

## [0.1.7] - 2026-12-12

### Added

- **Status Bar (iOS 27+)**: added cellular **Network type** selector (`5G`, `5GA`, `5G+`, `5G UW`, `5G UC`, `5GE`, `4G`, `LTE`, `LTE-A`, `LTE+`, `3G`, `EDGE`, `GPRS`, `1x`, `Satellite`, `None`), defaulting to `5G` so the 5G/4G indicator no longer disappears when overriding the carrier name.
- **Status Bar (iOS 27+)**: added **Hide Bluetooth** toggle (`STStatusBarDataBluetoothEntry`).

## [0.1.6] - 2026-12-12

### Fixed

- **Status Bar Restore**: always remove `StatusBarOverrides.archive` and `statusBarOverrides` directly (with read-back verification) instead of writing back a potentially stale backup from a previous install/re-sign, and keep the restore button always visible.
- **Disclaimer**: strengthened the first-run risk warning to explicitly call out device backup, Recovery Mode / bootloop risk, and user responsibility.

## [0.1.5] - 2026-12-12

### Fixed

- **Status Bar (iOS 27+)**: encode `locationEntry`, `quietModeEntry`, and `ringerSilenceEntry` with their exact `SystemStatus` subclasses (`STStatusBarDataLocationEntry`, `STStatusBarDataQuietModeEntry`, `STStatusBarDataBoolEntry`) instead of base `STStatusBarDataEntry`, preventing SpringBoard crash-loops when hiding those icons.
- **Backup & Restore**: validate backups before restore, preserve original preference values (#3), and restore the original status bar archive when turning off the last hidden icon (#4).

## [0.1.4] - 2026-12-12

### Added

- **Status Bar**: hide VPN, Location, Rotation Lock, Alarm, Silent Bell, and Focus icons on iOS 27+.

## [0.1.3] - 2026-12-12

### Fixed

- **Status Bar**: decode binary `StatusBarOverrides.archive` carrier names in diagnostics and allow reapplying saved carrier overrides after upgrading (#2).
- **Wallet Card Face**: keep the crop centered on the same point when resizing the preview window and constrain the busy overlay width (#1).

## [0.1.2] - 2026-12-12

### Fixed

- **Status Bar (iOS 27+)**: fix `StatusBarOverrides.archive` integer field encoding (`displayRawValue`, `saverModeActive`, `prominentlyShowsDetailString`) so carrier name, battery, and Wi-Fi overrides unarchive cleanly on iOS 27.

## [0.1.1] - 2026-12-12

### Added

- **Custom App Icons**: replace Home Screen app icons with square drag & pinch-to-zoom crop, automatic in-place hiding of original icons, and single or full layout restore.

## [0.1.0] - 2026-12-12

Initial public release of **Facet**.

### Added

- **Wallet Card Face**: list `.pkpass` artwork, card detail page with backup history and one-tap original restore, and interactive drag/pinch-to-zoom crop (`1536×969`) with automatic cache invalidation.
- **Status Bar**: override carrier name (dual-SIM), cellular bars, clock text, battery percentage, and Wi-Fi bars via `StatusBarOverrides.archive` (iOS 27+) or `statusBarOverrides` (iOS 16–26), with iOS 27 restore-reboot protection.
- **SpringBoard / Global Preferences**: `.GlobalPreferences.plist` toggles (build version in status bar, freeze Clock second hand, Metal HUD, accessory developer mode) with NeoSpring refresh.
- **Call Recording Tones**: silent replacement for call recording disclosure tones with automatic backup and restore.
- **NeoSpring**: built-in WebKit-based SpringBoard refresh.
- **Localization**: English, Simplified Chinese, and Traditional Chinese.
- **Diagnostics**: built-in log viewer and signing/channel diagnostics.
