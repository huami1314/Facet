#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Compile the real preset list and URL normalizer without SwiftUI or a network client.
# File-scope `private` is dropped so the separate test file can see them.
{
    echo 'import Foundation'
    sed -n '/^private struct APIProviderPreset/,/^}/p; /^private let providerPresets/,/^]/p' \
        Sources/App/HomeOrganizerTool.swift | sed 's/^private //'
    sed -n '/^    private func normalizedBaseURL/,/^    }/p' Sources/Core/HomeOrganizerStore.swift \
        | sed 's/^    private func /func /'
} > "$work/Presets.swift"
swiftc "$work/Presets.swift" Tests/ProviderPresetTests.swift -o "$work/check"
"$work/check"

# The settings hint is a localization key: it must exist in every table.
hint=$(sed -n 's/.*Text(L("\(Supports DeepSeek[^"]*\)")).*/\1/p' Sources/App/HomeOrganizerTool.swift)
[[ "$hint" == *"AI/ML API"* ]] || { echo "Settings hint does not mention AI/ML API" >&2; exit 1; }
for table in Sources/Resources/*.lproj/Localizable.strings; do
    grep -qF "\"$hint\" = " "$table" || { echo "Missing hint key in $table" >&2; exit 1; }
done
echo "Provider preset checks passed"
