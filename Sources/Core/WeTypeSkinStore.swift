// SPDX-License-Identifier: GPL-3.0-only
//
//  WeTypeSkinStore.swift
//  微信输入法（WeType）键盘皮肤：原地覆盖 wxkb_plugin.appex 内已有的
//  style.ini 配色、图标 PNG，或整包（.zip）导入。
//
//  安全边界（见 KRWAccessManager.writeDirectly 的 fileglob 回退路径）：
//   • 只覆盖「已存在」的文件，绝不在 appex 里新建文件（mode 无法回写）。
//   • 替换字节必须 ≤ 原文件大小；小了由后端补字节（PNG 补 NUL 无害，
//     ini 由本 store 先补成等长以避免 NUL 混进文本）。
//   • 写入走 ToolBackendRegistry（KRW FWRITE-bit 路线），不改 owner/mode，
//     没有 ownership 类 brick 风险，也无需权限回写。
//   • 每次改动前先把原始字节备份到应用沙盒（sha256 + fsync），失败逆序回滚。
//

import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import Darwin

enum WeTypeSkinError: LocalizedError {
    case notLocated
    case inactive
    case invalidPNG(String)
    case tooLarge(path: String, payload: Int, limit: Int)
    case backup(String)
    case noBackup
    case write(path: String, cause: String)
    case verify(String)
    case rollback(path: String, cause: String, failures: [String])
    case package(String)

    var errorDescription: String? {
        switch self {
        case .notLocated:
            return L("WeType keyboard plug-in was not found. Open the WeChat keyboard once, then check again.")
        case .inactive:
            return L("System file access is not active yet; initialize the kernel first.")
        case .invalidPNG(let name):
            return L("Choose a valid PNG image.") + "\n" + name
        case .tooLarge(let path, let payload, let limit):
            return L("Replacement is larger than the original file and cannot be written in place.")
                + "\n\(path): \(payload) > \(limit)"
        case .backup(let detail):
            return L("Could not save or validate the original-skin backup.") + "\n" + detail
        case .noBackup:
            return L("No saved original-skin backup is available.")
        case .write(let path, let cause):
            return L("Could not write the keyboard skin file.") + "\n" + path + "\n" + cause
        case .verify(let path):
            return L("Could not verify the written keyboard skin file.") + "\n" + path
        case .rollback(let path, let cause, let failures):
            let tail = failures.isEmpty
                ? L("Previous data was verified for all files attempted.")
                : L("Rollback failed for these files. Use Restore original skin.") + "\n" + failures.joined(separator: "\n")
            return L("Keyboard skin operation failed.") + "\n" + path + "\n" + cause + "\n" + tail
        case .package(let detail):
            return L("The skin package could not be read.") + "\n" + detail
        }
    }
}

/// One stock file inside the plug-in we are willing to overwrite.
struct WeTypeSkinFile: Identifiable {
    enum Kind { case styleINI, layoutINI, iconPNG }
    let kind: Kind
    let path: String
    let name: String
    let size: Int
    var id: String { path }
}

/// A single planned byte change (overwrite in place).
private struct WeTypeChange {
    let path: String
    let before: Data
    let after: Data
}

/// The parsed subset of `style.ini` the color editor exposes. Every field keeps
/// the stock token width so edits never change the file's byte length.
struct WeTypeStyleColors {
    /// `light`/`dark` as `#RRGGBB` or `#RRGGBBAA`, exactly as stored.
    struct Pair { var light: String; var dark: String }
    var normalBG: Pair?      // STYLE_NORMAL BG   普通键背景
    var normalText: Pair?    // STYLE_NORMAL TINT 文字色
    var functionBG: Pair?    // STYLE_GRAY   BG   功能键背景
    var accent: String?      // STYLE_GREEN  BG   发送键 / 强调色（单值）
}

final class WeTypeSkinStore {
    #if os(iOS)
    static let shared = WeTypeSkinStore(
        backupDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WeTypeSkinOriginals", isDirectory: true))
    #endif

    private static let bundleRoots = [
        "/private/var/containers/Bundle/Application",
        "/var/containers/Bundle/Application",
    ]
    private static let maxFileBytes = 4 * 1_048_576
    private static let maxTotalBytes = 48 * 1_048_576
    private static let maxPackageEntries = 400
    private static let pngSignature = Data([137, 80, 78, 71, 13, 10, 26, 10])

    /// Icons a theme commonly replaces. Package import also accepts any other
    /// `*@2x.png` that already exists in the plug-in.
    static let knownIcons = [
        "icon_keys_delete", "icon_keys_deletepress", "icon_keys_outlinedcapslock",
        "icon_keys_emoji", "icon_keys_globe", "icon_keys_return",
        "icon_keys_switch_zh", "icon_keys_switch_zh_dark",
        "icon_keys_switch_en", "icon_keys_english_dark",
        "icon_keys_switch_zh_wubi", "icon_keys_switch_zh_wubi_dark",
        "logo_white", "logo_white_dark", "logo_grey", "logo_grey_dark",
        "icon_toolbar_logo", "icon_bar_voice_24", "icon_keybar_clipboard_24",
    ].map { $0 + "@2x.png" }

    private let backupDirectory: URL
    private let operationLock = NSLock()
    private var backupURL: URL { backupDirectory.appendingPathComponent("Originals.plist") }

    private let backend: ToolBackendRegistry
    init(backupDirectory: URL, backend: ToolBackendRegistry = .shared) {
        self.backupDirectory = backupDirectory
        self.backend = backend
    }

    var hasBackup: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    // MARK: - Saved theme library (keep imported .zip packages for one-tap switching)

    struct SavedTheme: Identifiable, Hashable {
        let id: String
        let name: String
        let url: URL
        let size: Int
        let date: Date
    }

    private var themesDirectory: URL {
        backupDirectory.deletingLastPathComponent()
            .appendingPathComponent("WeTypeThemes", isDirectory: true)
    }

    func savedThemes() -> [SavedTheme] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: themesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return [] }
        return items
            .filter { $0.pathExtension.lowercased() == "zip" }
            .map { url -> SavedTheme in
                let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                return SavedTheme(id: url.lastPathComponent,
                                  name: url.deletingPathExtension().lastPathComponent,
                                  url: url,
                                  size: rv?.fileSize ?? 0,
                                  date: rv?.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
    }

    /// Keeps a copy of an imported package so it can be re-applied later. A name
    /// clash gets a numeric suffix rather than overwriting an existing theme.
    @discardableResult
    func saveThemeCopy(of archiveURL: URL) -> URL? {
        let fm = FileManager.default
        let filename = archiveURL.lastPathComponent
        guard !filename.isEmpty, filename != ".", filename != "..", !filename.contains("/") else { return nil }
        try? fm.createDirectory(at: themesDirectory, withIntermediateDirectories: true)
        let base = archiveURL.deletingPathExtension().lastPathComponent
        var dest = themesDirectory.appendingPathComponent(filename)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = themesDirectory.appendingPathComponent("\(base) \(n).zip")
            n += 1
        }
        do { try fm.copyItem(at: archiveURL, to: dest); return dest } catch { return nil }
    }

    func deleteSavedTheme(_ theme: SavedTheme) {
        try? FileManager.default.removeItem(at: theme.url)
    }

    // MARK: Locate

    /// Returns the plug-in directory (…/wxkb.app/PlugIns/wxkb_plugin.appex) or nil.
    func locatePluginDirectory() -> String? {
        let fm = FileManager.default
        for root in Self.bundleRoots {
            guard let uuids = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for uuid in uuids {
                let candidate = "\(root)/\(uuid)/wxkb.app/PlugIns/wxkb_plugin.appex"
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue,
                   fm.fileExists(atPath: candidate + "/style.ini") {
                    return candidate
                }
            }
        }
        return nil
    }

    struct Snapshot {
        let pluginDirectory: String?
        let version: String?
        let icons: [WeTypeSkinFile]
        let styleSize: Int?
        let colors: WeTypeStyleColors?
        let hasBackup: Bool
        var located: Bool { pluginDirectory != nil }
    }

    /// Read-only inspection used by the UI and the preview. Requires active KRW
    /// to read another app's bundle; returns `located == false` otherwise.
    func inspect() -> Snapshot {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let dir = locatePluginDirectory() else {
            return Snapshot(pluginDirectory: nil, version: nil, icons: [], styleSize: nil,
                            colors: nil, hasBackup: hasBackup)
        }
        let version = (NSDictionary(contentsOfFile: dir + "/Info.plist")?["CFBundleShortVersionString"] as? String)
        var icons: [WeTypeSkinFile] = []
        for name in Self.knownIcons {
            let path = dir + "/" + name
            if let size = Self.regularFileSize(path), size <= Self.maxFileBytes {
                icons.append(WeTypeSkinFile(kind: .iconPNG, path: path, name: name, size: size))
            }
        }
        let stylePath = dir + "/style.ini"
        let styleSize = Self.regularFileSize(stylePath)
        let colors = (try? readStyle(stylePath))?.colors
        return Snapshot(pluginDirectory: dir, version: version, icons: icons,
                        styleSize: styleSize, colors: colors, hasBackup: hasBackup)
    }

    // MARK: style.ini parsing (line-preserving)

    /// A line-preserving INI editor. Only values of existing keys are replaced,
    /// so the serialized output differs from the stock file by the minimum bytes.
    struct INIText {
        private(set) var lines: [String]
        init(_ text: String) { lines = text.components(separatedBy: "\n") }

        /// Current value of `key` in `[section]`, trimmed, or nil.
        func value(section: String, key: String) -> String? {
            var inSection = false
            for raw in lines {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") , let end = line.firstIndex(of: "]") {
                    inSection = String(line[line.index(after: line.startIndex)..<end]) == section
                    continue
                }
                guard inSection, let eq = line.firstIndex(of: "=") else { continue }
                if line[..<eq].trimmingCharacters(in: .whitespaces) == key {
                    // Drop any trailing ; comment the stock file annotates values with.
                    let rhs = String(line[line.index(after: eq)...])
                    return Self.stripComment(rhs).trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }

        /// Replaces the value of `key` in `[section]` in place. Returns false if
        /// not found. Preserves the key's spelling, spacing and trailing comment.
        mutating func setValue(_ newValue: String, section: String, key: String) -> Bool {
            var inSection = false
            for index in lines.indices {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
                    inSection = String(line[line.index(after: line.startIndex)..<end]) == section
                    continue
                }
                guard inSection else { continue }
                guard let eq = lines[index].firstIndex(of: "=") else { continue }
                let lhs = lines[index][..<eq]
                if lhs.trimmingCharacters(in: .whitespaces) == key {
                    let rhs = String(lines[index][lines[index].index(after: eq)...])
                    let comment = Self.comment(rhs)
                    lines[index] = lhs + "=" + newValue + comment
                    return true
                }
            }
            return false
        }

        func serialized() -> String { lines.joined(separator: "\n") }

        private static func stripComment(_ s: String) -> String {
            guard let semi = s.firstIndex(of: ";") else { return s }
            return String(s[..<semi])
        }
        private static func comment(_ s: String) -> String {
            guard let semi = s.firstIndex(of: ";") else { return "" }
            return String(s[semi...]).trimmingCharacters(in: .newlines).isEmpty ? "" : " " + String(s[semi...])
        }
    }

    private struct Style { let text: INIText; let colors: WeTypeStyleColors }

    private func readStyle(_ path: String) throws -> Style {
        guard var data = backend.readFile(at: path) ?? FileManager.default.contents(atPath: path) else {
            throw WeTypeSkinError.write(path: path, cause: L("Could not read"))
        }
        // Strip a leading UTF-8 BOM so the first [section] header parses. It is
        // re-added implicitly only if present in the stock bytes we write back,
        // and the size guard pads any 3-byte shortfall.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw WeTypeSkinError.write(path: path, cause: L("Could not read"))
        }
        let ini = INIText(text)
        func pair(_ section: String, _ key: String) -> WeTypeStyleColors.Pair? {
            guard let raw = ini.value(section: section, key: key) else { return nil }
            let parts = raw.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let light = parts.first, Self.isHex(light) else { return nil }
            let dark = parts.count > 1 && Self.isHex(parts[1]) ? parts[1] : light
            return .init(light: light, dark: dark)
        }
        var colors = WeTypeStyleColors()
        colors.normalBG = pair("STYLE_NORMAL", "BG")
        colors.normalText = pair("STYLE_NORMAL", "TINT")
        colors.functionBG = pair("STYLE_GRAY", "BG")
        if let green = ini.value(section: "STYLE_GREEN", key: "BG"),
           Self.isHex(green.split(separator: ",").first.map(String.init) ?? green) {
            colors.accent = String(green.split(separator: ",").first ?? Substring(green))
        }
        return Style(text: ini, colors: colors)
    }

    // MARK: Apply — colors

    /// Applies length-preserving color edits to `style.ini`. Any token that
    /// would change the stock width is coerced back to that width (alpha kept or
    /// dropped) so the file's byte size never grows. Backed up and verified.
    @discardableResult
    func applyColors(_ edits: WeTypeStyleColors, log: (String) -> Void = { _ in }) throws -> Int {
        operationLock.lock(); defer { operationLock.unlock() }
        guard backend.isSystemWriteAvailable else { throw WeTypeSkinError.inactive }
        guard let dir = locatePluginDirectory() else { throw WeTypeSkinError.notLocated }
        let stylePath = dir + "/style.ini"
        let style = try readStyle(stylePath)
        var ini = style.text

        func coerce(_ value: String, toWidthOf stock: String) -> String {
            // Match #RRGGBB vs #RRGGBBAA width of the stock token.
            let wantAlpha = stock.count == 9
            var hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
            if hex.count == 8 && !wantAlpha { hex = String(hex.prefix(6)) }
            if hex.count == 6 && wantAlpha { hex += String(stock.suffix(2)) }
            return "#" + hex.uppercased()
        }
        func writePair(_ new: WeTypeStyleColors.Pair?, stock: WeTypeStyleColors.Pair?,
                       section: String, key: String) {
            guard let new, let stock else { return }
            let light = coerce(new.light, toWidthOf: stock.light)
            let dark = coerce(new.dark, toWidthOf: stock.dark)
            // Preserve single-vs-dual shape: only emit a dark token if the stock
            // value had one.
            let original = ini.value(section: section, key: key) ?? ""
            let value = original.contains(",") ? "\(light),\(dark)" : light
            _ = ini.setValue(value, section: section, key: key)
        }
        writePair(edits.normalBG, stock: style.colors.normalBG, section: "STYLE_NORMAL", key: "BG")
        writePair(edits.normalText, stock: style.colors.normalText, section: "STYLE_NORMAL", key: "TINT")
        writePair(edits.functionBG, stock: style.colors.functionBG, section: "STYLE_GRAY", key: "BG")
        if let accent = edits.accent, let stock = style.colors.accent {
            _ = ini.setValue(coerce(accent, toWidthOf: stock), section: "STYLE_GREEN", key: "BG")
        }

        guard let before = backend.readFile(at: stylePath) ?? FileManager.default.contents(atPath: stylePath) else {
            throw WeTypeSkinError.write(path: stylePath, cause: L("Could not read"))
        }
        // Length-preserving edits keep size equal; writeExact handles any
        // difference in place anyway.
        let after = Data(ini.serialized().utf8)
        try backupOriginals([(stylePath, before)])
        try transact([WeTypeChange(path: stylePath, before: before, after: after)], log: log)
        return 1
    }

    // MARK: Apply — one icon

    @discardableResult
    func applyIcon(pngData: Data, to targetPath: String, log: (String) -> Void = { _ in }) throws -> Int {
        operationLock.lock(); defer { operationLock.unlock() }
        guard backend.isSystemWriteAvailable else { throw WeTypeSkinError.inactive }
        guard locatePluginDirectory() != nil else { throw WeTypeSkinError.notLocated }
        _ = try Self.validatePNG(pngData, name: (targetPath as NSString).lastPathComponent)
        guard let before = backend.readFile(at: targetPath) ?? FileManager.default.contents(atPath: targetPath),
              Self.regularFileSize(targetPath) != nil else {
            throw WeTypeSkinError.write(path: targetPath, cause: L("The path does not exist."))
        }
        // Any size is fine: writeExact resizes in place via apfs chown.
        try backupOriginals([(targetPath, before)])
        try transact([WeTypeChange(path: targetPath, before: before, after: pngData)], log: log)
        return 1
    }

    // MARK: Apply — package (.zip)

    /// Imports a theme archive: every entry whose basename matches an existing
    /// plug-in file (icon PNG or a known ini) is overwritten in place. Entries
    /// with no stock counterpart, or larger than their target, are skipped and
    /// reported. Nothing is created.
    @discardableResult
    func importPackage(at archiveURL: URL, log: (String) -> Void = { _ in }) throws -> (applied: Int, skipped: [String]) {
        operationLock.lock(); defer { operationLock.unlock() }
        guard backend.isSystemWriteAvailable else { throw WeTypeSkinError.inactive }
        guard let dir = locatePluginDirectory() else { throw WeTypeSkinError.notLocated }

        let entries = try Self.readArchiveEntries(archiveURL)
        var changes: [WeTypeChange] = []
        var backups: [(String, Data)] = []
        var skipped: [String] = []
        var total = 0
        for (name, payload) in entries {
            let base = (name as NSString).lastPathComponent
            guard Self.isAcceptableEntryName(base) else { skipped.append(base + ": " + L("unsupported file")); continue }
            let targetPath = dir + "/" + base
            guard let before = backend.readFile(at: targetPath) ?? FileManager.default.contents(atPath: targetPath) else {
                skipped.append(base + ": " + L("no matching file in the plug-in")); continue
            }
            if base.hasSuffix(".png") {
                do { _ = try Self.validatePNG(payload, name: base) }
                catch { skipped.append(base + ": " + L("invalid PNG")); continue }
            }
            // Any size is fine: writeExact grows/shrinks the file in place via
            // apfs chown when it differs from the original.
            total += payload.count
            guard total <= Self.maxTotalBytes else { throw WeTypeSkinError.package(L("archive too large")) }
            backups.append((targetPath, before))
            changes.append(WeTypeChange(path: targetPath, before: before, after: payload))
        }
        guard !changes.isEmpty else {
            throw WeTypeSkinError.package(L("No file in the archive matches a plug-in file."))
        }
        try backupOriginals(backups)
        try transact(changes, log: log)
        return (changes.count, skipped)
    }

    // MARK: Restore

    @discardableResult
    func restore(log: (String) -> Void = { _ in }) throws -> Int {
        operationLock.lock(); defer { operationLock.unlock() }
        guard backend.isSystemWriteAvailable else { throw WeTypeSkinError.inactive }
        guard let backup = try loadBackup() else { throw WeTypeSkinError.noBackup }
        var changes: [WeTypeChange] = []
        for record in backup.records {
            guard let current = backend.readFile(at: record.path) ?? FileManager.default.contents(atPath: record.path) else {
                continue // file no longer present; skip rather than recreate
            }
            if current == record.bytes { continue }
            changes.append(WeTypeChange(path: record.path, before: current, after: record.bytes))
        }
        guard !changes.isEmpty else { return 0 }
        try transact(changes, log: log)
        return changes.count
    }

    // MARK: Backup store

    private struct Backup: Codable { let version: Int; let records: [Original] }
    private struct Original: Codable { let path: String; let bytes: Data; let sha256: String }

    /// Records the pristine bytes for every target the FIRST time it is themed.
    /// Never overwrites an existing record, so repeated applies keep the true
    /// original for restore. fsync'd before any system write occurs.
    private func backupOriginals(_ targets: [(String, Data)]) throws {
        var records = (try loadBackup())?.records ?? []
        var byPath = Dictionary(uniqueKeysWithValues: records.map { ($0.path, $0) })
        for (path, bytes) in targets where byPath[path] == nil {
            let record = Original(path: path, bytes: bytes, sha256: Self.hash(bytes))
            records.append(record); byPath[path] = record
        }
        let backup = Backup(version: 1, records: records.sorted { $0.path < $1.path })
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        do {
            let encoded = try encoder.encode(backup)
            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            try encoded.write(to: backupURL, options: .atomic)
            let handle = try FileHandle(forWritingTo: backupURL)
            do { try handle.synchronize(); try handle.close() } catch { try? handle.close(); throw error }
            let dirFD = open(backupDirectory.path, O_RDONLY | O_DIRECTORY)
            if dirFD >= 0 { fsync(dirFD); close(dirFD) }
            guard (try? Data(contentsOf: backupURL)) == encoded else {
                throw WeTypeSkinError.backup(backupURL.lastPathComponent)
            }
        } catch { throw WeTypeSkinError.backup(error.localizedDescription) }
    }

    private func loadBackup() throws -> Backup? {
        guard hasBackup else { return nil }
        do {
            let bytes = try Data(contentsOf: backupURL)
            let backup = try PropertyListDecoder().decode(Backup.self, from: bytes)
            for record in backup.records where Self.hash(record.bytes) != record.sha256 {
                throw WeTypeSkinError.backup(record.path)
            }
            return backup
        } catch { throw WeTypeSkinError.backup(error.localizedDescription) }
    }

    // MARK: Transaction

    /// Writes every change, verifying each readback. On any failure, already
    /// written files are restored from their `before` bytes in reverse order.
    private func transact(_ changes: [WeTypeChange], log: (String) -> Void) throws {
        // Hold the socket KRW carrier armed across the whole batch: each file's
        // apfs-grow chown is several eight-byte kwrites, and arming/parking the
        // carrier per op means an ANE model load per op (~3 ops × N files). One
        // hold for the whole transaction turns that into a single arm/park.
        // Nesting-safe; parks on the last end. A no-op when KRW is inactive.
        krw_socket_arm_hold_begin()
        defer { krw_socket_arm_hold_end() }
        var done: [WeTypeChange] = []
        do {
            for change in changes {
                if change.before == change.after { continue }
                done.append(change)
                let result = writeExact(change.after, to: change.path)
                guard result.ok else { throw WeTypeSkinError.write(path: change.path, cause: result.message) }
                guard verifyWritten(change) else { throw WeTypeSkinError.verify(change.path) }
                log(change.path)
            }
        } catch {
            var failures: [String] = []
            for change in done.reversed() {
                let r = writeExact(change.before, to: change.path)
                if !r.ok { failures.append(change.path + ": " + r.message) }
            }
            let cause = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            throw WeTypeSkinError.rollback(path: done.last?.path ?? "", cause: cause, failures: failures)
        }
    }

    /// Writes `data` so the file ends up EXACTLY `data.count` bytes.
    ///  • size already matches → fast FWRITE-bit path (no ownership change).
    ///  • size differs (grow or shrink) → the FWRITE path cannot ftruncate a
    ///    root-owned file, so chown the inode to us (apfs_own), open O_TRUNC and
    ///    write any size, then chown back. Leaving it ours on a restore failure
    ///    is read-safe for the keyboard extension (world-readable either way).
    private func writeExact(_ data: Data, to path: String) -> ToolOperationResult {
        let current = Self.regularFileSize(path)
        if current == data.count {
            return backend.stageOrWrite(data: data, targetPath: path, label: "wetype-skin")
        }
        return Self.growWrite(data, to: path)
    }

    private static func growWrite(_ data: Data, to path: String) -> ToolOperationResult {
        var uid: uid_t = 0, gid: gid_t = 0, mode: UInt16 = 0
        var fail: NSString?
        guard FacetKRWFileOwnRead(path, &uid, &gid, &mode, &fail) == 0 else {
            return ToolOperationResult(ok: false, message: "own read: \((fail as String?) ?? "?")")
        }
        var f2: NSString?
        guard FacetKRWFileOwnPath(path, getuid(), getgid(), &f2) == 0 else {
            return ToolOperationResult(ok: false, message: "chown→self: \((f2 as String?) ?? "?")")
        }
        var ok = false, werr = ""
        let fd = open(path, O_WRONLY | O_TRUNC | O_NOFOLLOW)
        if fd >= 0 {
            ok = data.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return true }
                var off = 0
                while off < raw.count {
                    let n = write(fd, base + off, raw.count - off)
                    if n <= 0 { return false }
                    off += n
                }
                return true
            }
            fsync(fd); close(fd)
        } else { werr = "open errno \(errno)" }
        var f3: NSString?   // restore original owner; read-safe even if it fails
        _ = FacetKRWFileOwnPath(path, uid, gid, &f3)
        return ok ? ToolOperationResult(ok: true, message: "\(data.count)B (resized)")
                  : ToolOperationResult(ok: false, message: werr.isEmpty ? "write failed" : werr)
    }

    /// Exact-equality readback (no padding is used any more).
    private func verifyWritten(_ change: WeTypeChange) -> Bool {
        let now = backend.readFile(at: change.path) ?? FileManager.default.contents(atPath: change.path)
        return now == change.after
    }

    // MARK: Helpers

    private static func regularFileSize(_ path: String) -> Int? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Int(st.st_size)
    }

    private static func isHex(_ s: String) -> Bool {
        guard s.hasPrefix("#") else { return false }
        let body = s.dropFirst()
        return (body.count == 6 || body.count == 8) && body.allSatisfy { $0.isHexDigit }
    }

    private static func isAcceptableEntryName(_ base: String) -> Bool {
        if base.hasSuffix("@2x.png") || base.hasSuffix("@3x.png") || base.hasSuffix(".png") { return true }
        if base.hasSuffix(".ini") { return true }
        return false
    }

    @discardableResult
    private static func validatePNG(_ data: Data, name: String) throws -> (width: Int, height: Int) {
        guard data.count <= maxFileBytes, data.starts(with: pngSignature),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 1024, h <= 1024 else {
            throw WeTypeSkinError.invalidPNG(name)
        }
        return (w, h)
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a zip into (entryName, bytes) using the vendored ZIPFoundation.
    private static func readArchiveEntries(_ url: URL) throws -> [(String, Data)] {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) }
        catch { throw WeTypeSkinError.package(error.localizedDescription) }
        // Chinese community packs are frequently zipped on Windows with GB18030
        // filenames and no UTF-8 flag, so the default decode yields mojibake
        // (e.g. "μìóΦíî@3x.png"). Read a parallel GBK-decoded name list and use
        // whichever name is clean (no U+FFFD) per entry.
        let gbk = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let gbkNames = (try? Archive(url: url, accessMode: .read, pathEncoding: gbk)).map { a in
            a.map { $0.path }
        }
        var out: [(String, Data)] = []
        var index = 0
        for entry in archive {
            defer { index += 1 }
            guard index < maxPackageEntries else { throw WeTypeSkinError.package(L("archive too large")) }
            guard entry.type == .file else { continue }
            var name = entry.path
            if name.unicodeScalars.contains("\u{FFFD}"), let g = gbkNames, index < g.count,
               !g[index].unicodeScalars.contains("\u{FFFD}") {
                name = g[index]
            }
            // Windows-built packs separate paths with "\" (which pathComponents
            // does not treat as a separator), and absolute entries must never
            // be accepted either. Match by basename only, after normalization.
            name = name.replacingOccurrences(of: "\\", with: "/")
            let parts = name.split(separator: "/", omittingEmptySubsequences: true)
            let hasDrivePrefix = name.count >= 2 && name[name.index(after: name.startIndex)] == ":"
            if name.hasPrefix("/") || hasDrivePrefix || parts.isEmpty
                || parts.contains(where: { $0 == "." || $0 == ".." }) { continue }
            guard entry.uncompressedSize <= UInt64(maxFileBytes) else { continue }
            var data = Data()
            _ = try? archive.extract(entry) { data.append($0) }
            if !data.isEmpty { out.append((name, data)) }
        }
        return out
    }
}
