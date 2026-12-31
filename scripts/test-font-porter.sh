#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build SystemFontPorter and its malformed-font checks on macOS, outside the iOS target.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Sources/Core/SystemFontPorter.swift Tests/FontPorterRobustnessTests.swift "$work/"
swiftc -O -o "$work/FontPorterRobustnessTests" \
  "$work/SystemFontPorter.swift" "$work/FontPorterRobustnessTests.swift"
"$work/FontPorterRobustnessTests"
