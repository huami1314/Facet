#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Static regression checks for the Helium merge inside Facet.

Run from the repository root:  python3 scripts/test-helium-merge.py

The real proof is the device build; these checks only make sure the integration
wiring that is easy to break by hand stays in place:

* the Helium engine is still part of the app target,
* the single executable still routes `-hud` before SwiftUI starts,
* the bridging header still exposes the HUD launcher,
* every string used by the new UI has en / zh-Hans / zh-Hant entries,
* the TrollStore entitlements still grant what the overlay needs.
"""

from __future__ import annotations

import json
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAILURES: list[str] = []


def fail(message: str) -> None:
    FAILURES.append(message)


def read(path: str) -> str:
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        return handle.read()


def require_file(path: str) -> None:
    if not os.path.exists(os.path.join(ROOT, path)):
        fail(f"missing file: {path}")


def walk(relative: str):
    for base, _dirs, files in os.walk(os.path.join(ROOT, relative)):
        for name in files:
            yield os.path.relpath(os.path.join(base, name), ROOT)


# ---------------------------------------------------------------- structure
REQUIRED = [
    "Sources/main.mm",
    "Sources/App/FacetEntry.swift",
    "Sources/Helium/HeliumPrefix.h",
    "Sources/Helium/HeliumPrivateLink.h",
    "Sources/Helium/HeliumPrivateLink.m",
    "Sources/Helium/HeliumHUDLauncher.h",
    "Sources/Helium/HeliumHUDLauncher.mm",
    "Sources/Helium/HeliumPrefs.swift",
    "Sources/Helium/HeliumToolView.swift",
    "Sources/Helium/hud/HUDRootViewController.mm",
    "Sources/Helium/hud/HUDMainApplication.mm",
    "Sources/Helium/hud/HUDMainApplicationDelegate.mm",
    "Sources/Helium/hud/HUDMainWindow.mm",
    "Sources/Helium/widgets/WidgetManager.mm",
    "Sources/Helium/widgets/WidgetManager.swift",
    "Sources/Helium/extensions/LunarDate.mm",
    "Sources/Helium/extensions/FontUtils.mm",
    "Sources/Helium/extensions/WeatherUtils.mm",
    "Sources/Helium/helpers/ts/TSEventFetcher.mm",
    "Sources/Helium/views/navigation/WidgetCustomizationView.swift",
    "Sources/Helium/views/navigation/HeliumSettingsView.swift",
    "Sources/Helium/views/widgetset/EditWidgetSetView.swift",
    "Sources/Helium/views/widget/WidgetPreferencesView.swift",
    "Sources/Assets.xcassets/HeliumWallpaper.imageset/Contents.json",
]
for path in REQUIRED:
    require_file(path)

# ---------------------------------------------------------------- entry point
main_source = read("Sources/main.mm")
if not re.search(r"\bint\s+main\s*\(", main_source):
    fail("Sources/main.mm does not define main()")
if "HeliumRunHUDInvocationIfNeeded" not in main_source:
    fail("main() no longer routes HUD invocations")
if "FacetRunMain" not in main_source:
    fail("main() no longer calls FacetRunMain()")

entry = read("Sources/App/FacetEntry.swift")
if "FacetApp.main()" not in entry or "_cdecl(\"FacetRunMain\")" not in entry:
    fail("FacetEntry.swift must export FacetRunMain calling FacetApp.main()")

for path in walk("Sources"):
    if not path.endswith(".swift") or path.startswith("Sources/Widgets/"):
        continue  # the widget extension keeps its own @main WidgetBundle
    if re.search(r"^\s*@main\b", read(path), re.MULTILINE):
        fail(f"@main attribute found in {path}; the C main() owns the entry point")

# ---------------------------------------------------------------- bridging
bridging = read("Sources/Access/CardFace-Bridging-Header.h")
for header in ("HeliumHUDLauncher.h", "LunarDate.h", "FontUtils.h", "WeatherUtils.h"):
    if header not in bridging:
        fail(f"bridging header does not import {header}")

# ---------------------------------------------------------------- dead links
for path in walk("Sources/Helium"):
    if not path.endswith((".swift", ".m", ".mm", ".h")):
        continue
    text = read(path)
    if "Helium-Swift.h" in text:
        fail(f"{path} still imports the old generated header Helium-Swift.h")
    if "Wallpaper.imageset/wallpaper" in text:
        fail(f"{path} still uses the old wallpaper asset")

# ---------------------------------------------------------------- project.yml
project = read("project.yml")
if "$(SRCROOT)/Sources/Helium" not in project:
    fail("project.yml is missing $(SRCROOT)/Sources/Helium in HEADER_SEARCH_PATHS")
if "Sources/Helium/helpers/private_headers" in project.replace(
        "$(SRCROOT)/Sources/Helium\n", ""):
    # Adding that directory to the global search path would shadow system
    # headers such as <libproc.h>.
    fail("private_headers must not be on the global header search path")

# ---------------------------------------------------------------- strings
def parse_strings(path: str) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line in read(path).splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("//"):
            continue
        match = re.match(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*")\s*;$', stripped)
        if not match:
            fail(f"{path}: malformed line: {stripped[:60]}")
            continue
        entries[match.group(1)] = match.group(2)
    return entries


strings = {
    locale: parse_strings(f"Sources/Resources/{locale}.lproj/Localizable.strings")
    for locale in ("en", "zh-Hans", "zh-Hant")
}

used: set[str] = set()
for path in walk("Sources/Helium"):
    if not path.endswith(".swift"):
        continue
    used.update(re.findall(r'L\("([^"]+)"\)', read(path)))
for key in ("Status Bar Widgets", "Helium overlay: time, network, battery, weather"):
    used.add(key)  # ToolsView entry

for key in sorted(used):
    quoted = '"' + key.replace("\\", "\\\\").replace('"', '\\"') + '"'
    for locale, entries in strings.items():
        if quoted not in entries:
            fail(f"missing {locale} localization for: {key}")

# ---------------------------------------------------------------- entitlements
with open(os.path.join(ROOT, "Facet.tipa.entitlements"), "rb") as handle:
    entitlements = plistlib.load(handle)
for key in (
    "com.apple.private.persona-mgmt",
    "com.apple.springboard.accessibility-window-hosting",
    "com.apple.backboard.client",
    "com.apple.private.hid.client.event-dispatch",
):
    if entitlements.get(key) is not True:
        fail(f"Facet.tipa.entitlements lost {key}")

# ---------------------------------------------------------------- manifest
with open(os.path.join(ROOT, "Info.plist"), "rb") as handle:
    info = plistlib.load(handle)
if "UIApplicationSceneManifest" not in info:
    fail("Info.plist lost its scene manifest (SwiftUI needs it)")

json.load(open(os.path.join(ROOT, "Sources/Assets.xcassets/HeliumWallpaper.imageset/Contents.json")))

# ---------------------------------------------------------------- report
if FAILURES:
    print(f"FAILED ({len(FAILURES)}):")
    for item in FAILURES:
        print(" -", item)
    sys.exit(1)

print(f"OK: Helium merge wiring intact ({len(used)} localized keys checked).")
