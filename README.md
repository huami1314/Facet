<p align="center">
  <img src="Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Facet" width="112" height="112">
</p>

<h1 align="center">Facet</h1>

<p align="center">
  <a href="https://github.com/huami1314/Facet/releases/latest"><img src="https://img.shields.io/badge/version-0.1.5-blue" alt="Version"></a>
  <a href="#download"><img src="https://img.shields.io/badge/iOS-16.0%E2%80%9327.3%20RC-black?logo=apple" alt="Platform"></a>
  <a href="https://github.com/huami1314/Facet"><img src="https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift" alt="SwiftUI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPLv3-blue" alt="License"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README_ZH-CN.md">简体中文</a>
</p>

An iOS customization utility for Wallet card artwork, status bar overrides, global preferences, and call recording tones. Developed by [huamidev](https://github.com/huami1314).

## Features

| Category | Tools |
| --- | --- |
| Wallet Card Face | Browse Wallet passes, card detail page, interactive drag & pinch-to-zoom crop (`1536×969`), automatic backup, backup history & one-tap restore |
| Lock Screen | Custom wallpaper with a footnote, saved designs, supervised-device message profiles and a keypad theme preview |
| Custom App Icons | Replace Home Screen app icons with square drag/zoom crop, auto-hide original apps in place, single or full layout restore |
| Status Bar | Carrier name (dual-SIM), cellular bars, clock text, battery percentage, Wi-Fi bars, restore original |
| Global Preferences | Status bar build version, freeze Clock icon second hand, Metal performance HUD, accessory developer mode |
| Call Recording Tones | Silence call recording start/stop disclosure tones, automatic backup & restore |
| Refresh SpringBoard | Built-in NeoSpring respring |
| Diagnostics & Languages | Built-in log viewer; English, Simplified Chinese, Traditional Chinese |

### Lock Screen

Open **Tools → Lock Screen**. Choose a color palette or photo, enter an optional public message, adjust its position, and export a PNG. Save the image and select it in **Settings → Wallpaper**. The preview clock is left out of the PNG. To remove the text, switch wallpapers or export a new image with an empty message.

For supervised devices, **Export footnote profile** creates an unsigned, text-only [Apple Lock Screen Message profile](https://developer.apple.com/documentation/devicemanagement/lockscreenmessage). Review it with the device administrator before installation. iOS permits one such payload. Exporting, deleting a design or resetting the editor does not install or remove profiles.

**Keypad preview** accepts ZIP or ZIP-based `.passthm` archives with one PNG or JPEG per digit (0–9), including filenames like `en-2-A B C--white.png`. Import a single set, then name and save it in the local theme library. The preview is noninteractive. It never accepts a passcode, changes the iOS keypad or adds keypad keys to the exported wallpaper.

To check the editor and renderer on macOS 13 or later, run `scripts/test-lock-screen.sh` with a Swift 5.9+ toolchain. The first run fetches the pinned ZIPFoundation dependency.

## Screenshots

<p align="center">
  <img src="docs/facet-tools.png" alt="Tools" width="22%">
  <img src="docs/app-card-list.png" alt="Wallet Cards" width="22%">
  <img src="docs/statusbar-page.png" alt="Status Bar" width="22%">
  <img src="docs/facet-about.png" alt="About" width="22%">
</p>

## Download

Download the IPA from [Releases](https://github.com/huami1314/Facet/releases/latest). No App Group or pairing file required.

When self-signing, make sure the app's Bundle ID matches your provisioning profile's App ID (or use a wildcard profile), or install via SideStore, AltStore, or LiveContainer.

## Credits

- [lostfnm / Simon Münch — hotd0g](https://github.com/lostfnm/hotd0g)
- [rooootdev — NeoSpring](https://github.com/rooootdev/neospring)
- [LinkPass888 — AirBeep](https://github.com/LinkPass888/AirBeep)
- [leminlimez — Nugget](https://github.com/leminlimez/Nugget)
