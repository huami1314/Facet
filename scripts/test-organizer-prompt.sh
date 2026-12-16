#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Compile the actual draft logic without SwiftUI, device access or a network client.
echo 'import Foundation' > "$work/Draft.swift"
sed -n '/^struct OrganizerPromptDraft {/,/^}/p' Sources/App/HomeOrganizerTool.swift >> "$work/Draft.swift"
swiftc "$work/Draft.swift" Tests/OrganizerPromptTests.swift -o "$work/check"
"$work/check"
