#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build the Objective-C font engines and their malformed-font checks on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Sources/Core/{FacetFontSubset.m,FontPatcher.m,FacetClockFontEngine.m} \
   Sources/Core/{FacetFontSubset.h,FontPatcher.h,FacetClockFontEngine.h} \
   Tests/FontEngineRobustnessTests.m "$work/"
clang -O1 -fobjc-arc -framework Foundation -I"$work" \
  "$work/FontEngineRobustnessTests.m" "$work/FacetFontSubset.m" \
  "$work/FontPatcher.m" "$work/FacetClockFontEngine.m" \
  -o "$work/FontEngineRobustnessTests"
"$work/FontEngineRobustnessTests" | grep -v '^\[FONTPATCH\]'
