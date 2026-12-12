# SPDX-License-Identifier: GPL-3.0-only
"""Isolate store logic from UIKit, native status structures and the device access layer."""
import sys
from pathlib import Path


def source(name):
    return Path(f"Sources/Core/{name}.swift").read_text()


def before(text, marker):
    return text[:text.index(marker)]


def after(text, marker):
    return text[text.index(marker):]


card = source("CardStore")
card = before(card, "    // MARK: - 租约") + """
    func acquire() throws -> String {
        fixture.path
    }
""" + after(card, "    // MARK: - 写入卡面")
card = before(card, "    // MARK: - 诊断") + after(card, "    private struct SkinFile")
card += after(source("WalletCard"), "struct BackupEntry")
tone = before(source("ToneStore"), "    func setLocked") + "}"
icon = before(source("IconThemeStore"), "@MainActor")
store = source("StatusBarStore")
status = after(store, "final class StatusBarStore")
status = (
    before(status, "    var usesArchive")
    + "    var usesArchive = true\n"
    + after(status, "    private var backupURL")
)
status = (
    before(store, "struct StatusBarConfig")
    + before(status, "    /// Snapshots")
    + before(after(status, "    func restore(log:"), "    func diagnostics()")
    + "}"
)
status = status.replace("StatusBarArchive.path", '"archive"')
parts = [source("StoredFile"), source("PlistStore"), card, tone, icon, status]
text = "\n".join(parts).replace("import UIKit", "")
for manager in ("fm", "FileManager.default"):
    text = text.replace(f"{manager}.urls(for: .documentDirectory, in: .userDomainMask)[0]", "fixture")
text = text.replace("/private/var/mobile/Library", r"\(fixture.path)")
text = text.replace("UserDefaults.standard", "testDefaults")
for line in text.splitlines():
    if not line.strip().startswith("//") and any(
        token in line for token in ("/var/mobile", "documentDirectory", "UserDefaults.standard")
    ):
        raise RuntimeError(f"Unisolated store access: {line}")
Path(sys.argv[1]).write_text(text)
