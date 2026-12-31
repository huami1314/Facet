// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemFontTool.swift
//  System font & Emoji manager: local import, CoreText live preview, and remote
//  font repository catalog with serialized KRW file writes.
//

import CoreText
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SystemFontTarget: String, CaseIterable, Identifiable {
    case regular
    case chinese
    case japanese
    case korean
    case mono
    case italic
    case battery
    case emoji

    var id: String { rawValue }

    /// The writing system this slot renders; the imported font is subsetted to
    /// it before porting so one multi-script font can fill each slot (and the
    /// Latin subset is small enough for the tiny SFUI slot). nil = write as-is.
    var script: String? {
        switch self {
        case .regular, .mono, .italic, .battery: return "latin"
        case .chinese: return "all"   // full coverage: no symbol the font has goes blank
        case .japanese: return "japanese"
        case .korean: return "all"
        case .emoji: return nil
        }
    }

    /// Slots backed by a many-face TTC (PingFang / Hiragino / Apple SD Gothic):
    /// every system face name is rebuilt around the shared subsetted glyphs.
    var collectionNamesResource: String? {
        switch self {
        case .chinese: return "PingFangUI-names"
        case .japanese: return "CJKSymbolsFallback-names"
        case .korean: return "AppleSDGothicNeo-names"
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .regular: return L("Regular")
        case .chinese: return L("Chinese")
        case .japanese: return L("Japanese")
        case .korean: return L("Korean")
        case .mono: return L("Mono")
        case .italic: return L("Italic")
        case .battery: return L("Battery / Status Bar")
        case .emoji: return L("Emoji")
        }
    }

    var summary: String {
        switch self {
        case .regular:
            return L("One-tap (auto). Splits one font by writing system and applies it to English, Chinese, Japanese and Korean, plus the Lock Screen clock and the battery — whatever the font covers. Pick a specific target below to replace only that one.")
        case .chinese:
            return L("Updates Chinese UI text only while keeping your English font unchanged.")
        case .japanese:
            return L("Updates Japanese UI text (kana and kanji) only.")
        case .korean:
            return L("Updates Korean UI text (Hangul and Hanja) only.")
        case .mono:
            return L("Updates the system monospace font.")
        case .italic:
            return L("Updates the system italic font.")
        case .battery:
            return L("Changes the status-bar battery percentage and the other rounded status-bar numbers.")
        case .emoji:
            return L("Updates the system Emoji font.")
        }
    }

    var systemPath: String {
        switch self {
        case .regular: return "/System/Library/Fonts/Core/SFUI.ttf"
        case .chinese:
            // PingFang is the Chinese system font, not SFUI. The CoreUI copy
            // is the one used by the system UI; CorePrivate is the newer
            // FontServices registry location on some iOS 27 builds.
            let paths = [
                "/System/Library/Fonts/CoreUI/PingFang.ttc",
                "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFangUI.ttc",
            ]
            return paths.first(where: { FileManager.default.fileExists(atPath: $0) }) ?? paths[0]
        case .japanese: return "/System/Library/Fonts/Core/CJKSymbolsFallback.ttc"
        case .korean: return "/System/Library/Fonts/Core/AppleSDGothicNeo.ttc"
        case .battery: return "/System/Library/PrivateFrameworks/UIKitCore.framework/SFProRoundedStatusBar.ttf"
        case .mono: return "/System/Library/Fonts/Core/SFUIMono.ttf"
        case .italic: return "/System/Library/Fonts/Core/SFUIItalic.ttf"
        case .emoji: return "/System/Library/Fonts/CoreAddition/AppleColorEmoji-160px.ttc"
        }
    }

    /// UPM and vertical metrics the system font cache still holds for this
    /// target (measured from the iOS 27.2.1 originals).
    var originalUPM: Double {
        switch self {
        case .chinese: return 1028
        case .japanese: return 2179
        case .korean: return 1000
        case .emoji: return 0
        default: return 2048
        }
    }

    var cachedAscent: Double {
        switch self {
        case .chinese: return 884
        case .japanese: return 2074
        case .korean: return 900
        default: return 1950
        }
    }
    var cachedDescent: Double {
        switch self {
        case .chinese: return 144
        case .japanese: return 525
        case .korean: return 300
        default: return 494
        }
    }

    var postScriptBase: String {
        switch self {
        case .chinese: return ".PingFangUITextSC"
        case .japanese: return "HiraginoSans"
        case .korean: return "AppleSDGothicNeo"
        case .mono: return ".SFUIMono"
        case .emoji: return ".AppleColorEmoji"
        default: return ".SFUI"
        }
    }

    var fontFamily: String {
        switch self {
        case .chinese: return ".PingFang UI SC"
        case .japanese: return "Hiragino Sans"
        case .korean: return "Apple SD Gothic Neo"
        case .mono: return ".SF UI Mono"
        case .emoji: return "Apple Color Emoji"
        default: return ".SF UI"
        }
    }

    /// Build the naming profile for the imported font. SFUI/Mono/Italic are
    /// single-face system files, while PingFangUI.ttc is a collection with
    /// hidden .PingFangSC-<weight> faces.
    func portOptions(for source: Data) -> SystemFontPorter.PortOptions {
        _ = source
        switch self {
        case .regular:
            // The real SFUI.ttf is one variable face (nameID 25 .SystemSFUI),
            // not a collection; iOS computes label widths via that face.
            return .init(postScriptNames: [".SFUI-Regular"], styleNames: ["Regular"],
                         family: ".SF UI", singleFace: true, matchMetrics: false,
                         fullName: "System Font", namePrefix: ".SystemSFUI")
        case .italic:
            return .init(postScriptNames: [".SFUI-RegularItalic"], styleNames: ["Regular Italic"],
                         family: ".SF UI", singleFace: true, matchMetrics: false,
                         fullName: "System Font Regular Italic", namePrefix: ".SystemSFUI")
        case .mono:
            return .init(postScriptNames: [".SFUIMono-Regular"], styleNames: ["Regular"],
                         family: ".SF UI Mono", singleFace: true, matchMetrics: false,
                         fullName: "System Font", namePrefix: ".SystemSFUIMono")
        case .chinese:
            // A single static face behaves correctly in the system UI; a
            // collection here made UIKit compute near-zero advances on iOS 27.
            // Missing weights fall back to this face.
            return .init(postScriptNames: [".PingFangUITextSC-Regular"], styleNames: ["Regular"],
                         family: ".PingFang UI SC", singleFace: true, matchMetrics: false,
                         fullName: ".PingFang UI Text SC", namePrefix: nil)
        case .japanese:
            // Routed through the collection builder; these are only a fallback.
            return .init(postScriptNames: ["HiraginoSans-W4"], styleNames: ["Regular"],
                         family: "Hiragino Sans", singleFace: true, matchMetrics: false,
                         fullName: "Hiragino Sans W4", namePrefix: nil)
        case .korean:
            return .init(postScriptNames: ["AppleSDGothicNeo-Regular"], styleNames: ["Regular"],
                         family: "Apple SD Gothic Neo", singleFace: true, matchMetrics: false,
                         fullName: "Apple SD Gothic Neo", namePrefix: nil)
        case .battery:
            // Routed through the template patcher; this is only a fallback.
            return .init(postScriptNames: ["SFProRoundedStatusBar-Regular"], styleNames: ["Regular"],
                         family: "SF Pro Rounded Status Bar", singleFace: true, matchMetrics: false,
                         fullName: "SF Pro Rounded Status Bar", namePrefix: nil)
        case .emoji:
            return .init(postScriptNames: [], styleNames: [], family: "Apple Color Emoji",
                         singleFace: false, matchMetrics: false)
        }
    }
}

/// Keeps a pristine copy of the original SFUI variable font, which is the
/// skeleton needed by the Lara-style patch (names, fvar instances and axes).
enum SystemFontTemplateStore {
    private static var docsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private static var sfuiBackupURL: URL {
        docsURL.appendingPathComponent("SFUI-original.ttf")
    }
    private static var pingFangBackupURL: URL {
        docsURL.appendingPathComponent("PingFangUI-original.ttc")
    }
    private static var statusBarRoundedBackupURL: URL {
        docsURL.appendingPathComponent("SFProRoundedStatusBar-original.ttf")
    }

    // The stock status-bar font is a small (~86 KB) variable font with fvar and
    // gvar. Facet's replacement keeps fvar but not gvar, so gvar distinguishes
    // the untouched original from an already-applied one.
    private static func looksLikeOriginalStatusBarRounded(_ data: Data) -> Bool {
        data.count > 40_000 && data.count < 400_000
            && SystemFontPorter.hasTable(data, "fvar")
            && SystemFontPorter.hasTable(data, "gvar")
    }

    private static func looksLikeOriginalSFUI(_ data: Data) -> Bool {
        data.count > 7_000_000
            && SystemFontPorter.hasTable(data, "fvar")
            && SystemFontPorter.hasTable(data, "gvar")
    }

    /// The original PingFang collection is a variable TTC (32 faces on the
    /// builds checked so far). Facet's replacement is a static 232-face TTC.
    /// Size alone is insufficient because the sealed target keeps its original
    /// byte length after page-cache overwrites, so check the face count too.
    private static func looksLikeOriginalPingFang(_ data: Data) -> Bool {
        guard data.count > 50_000_000 else { return false }
        let faces = SystemFontPorter.faceCount(data)
        return faces > 1 && faces <= 64
    }

    static func originalSFUIBackup() -> Data? {
        guard let data = try? Data(contentsOf: sfuiBackupURL), looksLikeOriginalSFUI(data) else { return nil }
        return data
    }

    static func originalPingFangBackup() -> Data? {
        guard let data = try? Data(contentsOf: pingFangBackupURL), looksLikeOriginalPingFang(data) else { return nil }
        return data
    }

    /// Uses a previously captured pristine SFUI. If none exists and the
    /// current system file is still original, captures it now.
    static func originalSFUI() -> Data? {
        if let data = originalSFUIBackup() { return data }
        let systemURL = URL(fileURLWithPath: SystemFontTarget.regular.systemPath)
        guard let data = try? Data(contentsOf: systemURL), looksLikeOriginalSFUI(data) else {
            return nil
        }
        try? data.write(to: sfuiBackupURL, options: .atomic)
        return data
    }

    /// Captures the stock status-bar rounded font before it is first replaced.
    static func originalStatusBarRounded() -> Data? {
        if let data = try? Data(contentsOf: statusBarRoundedBackupURL),
           looksLikeOriginalStatusBarRounded(data) { return data }
        let systemURL = URL(fileURLWithPath: SystemFontTarget.battery.systemPath)
        guard let data = try? Data(contentsOf: systemURL),
              looksLikeOriginalStatusBarRounded(data) else { return nil }
        try? data.write(to: statusBarRoundedBackupURL, options: .atomic)
        return data
    }

    /// Captures the stock PingFangUI.ttc before it is first replaced.
    static func originalPingFangUI() -> Data? {
        if let data = originalPingFangBackup() { return data }
        let systemURL = URL(fileURLWithPath: SystemFontTarget.chinese.systemPath)
        guard let data = try? Data(contentsOf: systemURL), looksLikeOriginalPingFang(data) else {
            return nil
        }
        try? data.write(to: pingFangBackupURL, options: .atomic)
        return data
    }

    private static var cjkSymbolsFallbackBackupURL: URL {
        docsURL.appendingPathComponent("CJKSymbolsFallback-original.ttc")
    }
    // The stock CJKSymbolsFallback is a VARIABLE TTC (fvar/gvar). Facet's
    // FontPatcher replacement keeps fvar but adds a "CYAN" marker table, so an
    // original is one with fvar and WITHOUT that marker. Size can't be used: a
    // page-cache overwrite keeps the sealed file's original byte length.
    private static func looksLikeOriginalCJKSymbolsFallback(_ data: Data) -> Bool {
        SystemFontPorter.hasTable(data, "fvar") && !SystemFontPorter.hasTable(data, "CYAN")
    }
    /// Captures the stock CJKSymbolsFallback.ttc before it is first replaced, so
    /// the Japanese replacement can be adapted onto the original (keeping its
    /// fvar/gvar/STAT identity) — without which the system rejects it.
    static func originalCJKSymbolsFallback() -> Data? {
        if let data = try? Data(contentsOf: cjkSymbolsFallbackBackupURL),
           looksLikeOriginalCJKSymbolsFallback(data) { return data }
        let systemURL = URL(fileURLWithPath: SystemFontTarget.japanese.systemPath)
        guard let data = try? Data(contentsOf: systemURL),
              looksLikeOriginalCJKSymbolsFallback(data) else { return nil }
        try? data.write(to: cjkSymbolsFallbackBackupURL, options: .atomic)
        return data
    }
}

struct ImportedLocalFont: Identifiable, Codable, Equatable {
    var id: String { path }
    let name: String
    let path: String
}

struct LocalFontInspection {
    let fileSize: Int64
    let hasCJK: Bool?
    let latinMissing: [String]
    let cgFont: CGFont?
}

struct FontRepoFeed: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let author: String
    let icon: String?
    let fonts: [FontRepoEntry]
    let emojis: [FontRepoEntry]

    enum CodingKeys: String, CodingKey {
        case name = "repo_name"
        case author = "repo_author"
        case icon = "repo_icon"
        case fonts
        case emojis
        case emoji
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        fonts = try c.decodeIfPresent([FontRepoEntry].self, forKey: .fonts) ?? []
        emojis = try c.decodeIfPresent([FontRepoEntry].self, forKey: .emojis)
            ?? c.decodeIfPresent([FontRepoEntry].self, forKey: .emoji)
            ?? []
    }
}

struct FontRepoEntry: Decodable, Identifiable {
    var id: String { url }
    let name: String
    let url: String
    let format: String?
}

struct FontRepoState: Identifiable {
    let id: String
    let url: String
    var isLoading: Bool
    var error: String?
    var feed: FontRepoFeed?
}

@MainActor
final class SystemFontCatalogStore: ObservableObject {
    static let defaultRepoURL = "https://raw.githubusercontent.com/rooootdev/larafonts/main/fonts.json"
    private static let localFontsKey = "Facet.SystemFonts.local"
    private static let repoURLsKey = "Facet.SystemFonts.repos"

    @Published var localFonts: [ImportedLocalFont] = []
    @Published var repos: [FontRepoState] = []
    @Published var downloadingURLs: Set<String> = []
    @Published private(set) var inspections: [String: LocalFontInspection] = [:]
    @Published private(set) var repoPreviewFonts: [String: CGFont] = [:]

    private var inspectingPaths: Set<String> = []
    private var loadingRepoPreviews: Set<String> = []
    private var repoURLs: [String] = []

    init() {
        localFonts = Self.loadLocalFonts()
        repoURLs = Self.loadRepoURLs()
    }

    func importLocalFont(from url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let filename = url.lastPathComponent
        guard !filename.isEmpty, filename != ".", filename != "..", !filename.contains("/") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // The font is copied and later loaded whole for coverage/preview; refuse
        // absurdly large picks instead of stalling or terminating the app.
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= Self.maxFontFileBytes else { throw CocoaError(.fileReadTooLarge) }

        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("CustomFonts", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let destination = folder.appendingPathComponent(filename)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: url, to: destination)

        // Keep the imported file untouched; it is converted per target right
        // before each write (SFUI and PingFang need different names/metrics).
        let name = url.deletingPathExtension().lastPathComponent
        let item = ImportedLocalFont(name: name, path: destination.path)
        localFonts.removeAll { $0.path == item.path }
        localFonts.insert(item, at: 0)
        inspections.removeValue(forKey: item.path)
        inspectingPaths.remove(item.path)
        Self.saveLocalFonts(localFonts)
        inspectFontIfNeeded(at: item.path)
    }

    /// Kept for call sites from older builds; imported files are now kept in
    /// their original form and converted per target at apply time.
    func portExistingFonts() {}

    func removeLocalFont(_ font: ImportedLocalFont) {
        try? FileManager.default.removeItem(atPath: font.path)
        localFonts.removeAll { $0.id == font.id }
        inspections.removeValue(forKey: font.path)
        inspectingPaths.remove(font.path)
        Self.saveLocalFonts(localFonts)
    }

    func inspectLocalFontsIfNeeded() {
        for font in localFonts {
            inspectFontIfNeeded(at: font.path)
        }
    }

    func inspectFontIfNeeded(at path: String) {
        guard inspections[path] == nil, !inspectingPaths.contains(path) else { return }
        inspectingPaths.insert(path)
        Task.detached(priority: .userInitiated) {
            let inspection = Self.computeInspection(at: path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inspectingPaths.remove(path)
                if let inspection {
                    self.inspections[path] = inspection
                }
            }
        }
    }

    func ensureRepoPreviewLoaded(at path: String) {
        guard repoPreviewFonts[path] == nil, !loadingRepoPreviews.contains(path) else { return }
        loadingRepoPreviews.insert(path)
        Task.detached(priority: .utility) {
            let cgFont = Self.loadCGFont(at: path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.loadingRepoPreviews.remove(path)
                if let cgFont {
                    self.repoPreviewFonts[path] = cgFont
                }
            }
        }
    }

    func previewFont(forPath path: String, size: CGFloat = 17) -> Font {
        if let cgFont = inspections[path]?.cgFont ?? repoPreviewFonts[path] {
            let ctFont = CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
            return Font(ctFont as UIFont)
        }
        return .system(size: size)
    }

    func fileSize(at path: String) -> Int64 {
        if let cached = inspections[path] { return cached.fileSize }
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
    }

    nonisolated private static func loadCGFont(at path: String) -> CGFont? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) as CFData,
              let provider = CGDataProvider(data: data) else { return nil }
        return CGFont(provider)
    }

    nonisolated private static func computeInspection(at path: String) -> LocalFontInspection? {
        let url = URL(fileURLWithPath: path)
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
        guard let raw = try? Data(contentsOf: url) else {
            return LocalFontInspection(fileSize: size, hasCJK: nil, latinMissing: [], cgFont: nil)
        }
        let cov = SystemFontPorter.coverage(raw)
        let cgFont: CGFont? = {
            guard let provider = CGDataProvider(data: raw as CFData) else { return nil }
            return CGFont(provider)
        }()
        return LocalFontInspection(
            fileSize: Int64(raw.count),
            hasCJK: cov.map { $0.cjkSampleMissing == 0 },
            latinMissing: cov?.latinComplete == false ? (cov?.latinMissing ?? []) : [],
            cgFont: cgFont
        )
    }

    /// Custom and repository fonts are copied into Documents and loaded whole;
    /// cap a single font file at 128 MB.
    private static let maxFontFileBytes: Int64 = 128 * 1024 * 1024

    /// Remote font feed and files must be plain web URLs. Without this a
    /// `file://` or other scheme would be handed to URLSession and could pull
    /// local files into the Documents cache.
    nonisolated private static func validatedRemoteURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// fonts.json is a small index. Stop reading once the response exceeds the
    /// cap so a custom/compromised repo cannot make the app buffer a huge body.
    nonisolated private static func fetchFeed(from url: URL) async throws -> FontRepoFeed {
        let limit = 4 * 1024 * 1024
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        var data = Data()
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        if response.expectedContentLength > Int64(limit) { throw URLError(.dataLengthExceedsMaximum) }
        for try await line in bytes.lines {
            data.append(contentsOf: line.utf8)
            data.append(0x0A)
            if data.count > limit { throw URLError(.dataLengthExceedsMaximum) }
        }
        return try JSONDecoder().decode(FontRepoFeed.self, from: data)
    }

    func refreshRepos() async {
        let urls = repoURLs
        repos = urls.map { FontRepoState(id: $0, url: $0, isLoading: true, error: nil, feed: nil) }

        await withTaskGroup(of: (String, Result<FontRepoFeed, Error>).self) { group in
            for urlString in urls {
                group.addTask {
                    do {
                        guard let url = Self.validatedRemoteURL(urlString) else { throw URLError(.badURL) }
                        let feed = try await Self.fetchFeed(from: url)
                        return (urlString, .success(feed))
                    } catch {
                        return (urlString, .failure(error))
                    }
                }
            }

            for await (urlString, result) in group {
                guard let idx = repos.firstIndex(where: { $0.url == urlString }) else { continue }
                repos[idx].isLoading = false
                switch result {
                case .success(let feed):
                    repos[idx].feed = feed
                    repos[idx].error = nil
                case .failure(let error):
                    repos[idx].feed = nil
                    repos[idx].error = error.localizedDescription
                }
            }
        }
    }

    func addRepo(_ urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.validatedRemoteURL(trimmed) != nil, !repoURLs.contains(trimmed) else { return }
        repoURLs.append(trimmed)
        Self.saveRepoURLs(repoURLs)
        await refreshRepos()
    }

    func removeRepo(_ urlString: String) {
        guard urlString != Self.defaultRepoURL else { return }
        repoURLs.removeAll { $0 == urlString }
        if repoURLs.isEmpty { repoURLs = [Self.defaultRepoURL] }
        Self.saveRepoURLs(repoURLs)
        Task { await refreshRepos() }
    }

    func localCacheURL(for entry: FontRepoEntry, repoName: String, isEmoji: Bool) -> URL? {
        guard let remoteURL = Self.validatedRemoteURL(entry.url) else { return nil }
        // feed.name comes from the remote fonts.json and lastPathComponent from
        // its entry URLs. Neither may resolve to "." / ".." or escape the cache.
        let rawName = remoteURL.lastPathComponent
        guard !rawName.isEmpty, rawName != ".", rawName != "..", !rawName.contains("/") else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let reposRoot = docs.appendingPathComponent(isEmoji ? "EmojiRepos" : "FontRepos", isDirectory: true)
        let root = reposRoot.appendingPathComponent(Self.sanitize(repoName), isDirectory: true)
        let dest = root.appendingPathComponent(Self.sanitize(rawName))
        let rootPath = root.standardizedFileURL.path
        let destPath = dest.standardizedFileURL.path
        guard destPath.hasPrefix(rootPath + "/"), destPath != rootPath else { return nil }
        return dest
    }

    func download(_ entry: FontRepoEntry, repoName: String, isEmoji: Bool) async throws -> URL {
        guard let remoteURL = URL(string: entry.url),
              let destURL = localCacheURL(for: entry, repoName: repoName, isEmoji: isEmoji) else {
            throw URLError(.badURL)
        }
        if FileManager.default.fileExists(atPath: destURL.path) {
            if !isEmoji { ensureRepoPreviewLoaded(at: destURL.path) }
            return destURL
        }
        downloadingURLs.insert(entry.url)
        defer { downloadingURLs.remove(entry.url) }

        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 60
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let fm = FileManager.default
        let attributes = try? fm.attributesOfItem(atPath: tempURL.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        // Reject error pages / empty bodies before they are cached as a font,
        // and cap the size so a remote file cannot fill the app container.
        guard size > 0, size <= Self.maxFontFileBytes else {
            throw URLError(size == 0 ? .fileDoesNotExist : .dataLengthExceedsMaximum)
        }
        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.moveItem(at: tempURL, to: destURL)
        if !isEmoji { ensureRepoPreviewLoaded(at: destURL.path) }
        return destURL
    }

    nonisolated private static func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        // A component made only of dots ("", ".", "..", "...") would either
        // vanish or resolve to a parent directory when appended to a URL.
        if cleaned.isEmpty || cleaned.allSatisfy({ $0 == "." }) { return "_" }
        return cleaned
    }

    private static func loadLocalFonts() -> [ImportedLocalFont] {
        guard let data = UserDefaults.standard.data(forKey: localFontsKey),
              let items = try? JSONDecoder().decode([ImportedLocalFont].self, from: data) else {
            return []
        }
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.count != items.count { saveLocalFonts(existing) }
        return existing
    }

    private static func saveLocalFonts(_ items: [ImportedLocalFont]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: localFontsKey)
        }
    }

    private static func loadRepoURLs() -> [String] {
        if let data = UserDefaults.standard.data(forKey: repoURLsKey),
           let urls = try? JSONDecoder().decode([String].self, from: data),
           !urls.isEmpty {
            return urls
        }
        return [defaultRepoURL]
    }

    private static func saveRepoURLs(_ urls: [String]) {
        if let data = try? JSONEncoder().encode(urls) {
            UserDefaults.standard.set(data, forKey: repoURLsKey)
        }
    }
}

struct SystemFontTool: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var registry = ToolBackendRegistry.shared
    @ObservedObject private var krwAccess = KRWAccessManager.shared
    @StateObject private var catalog = SystemFontCatalogStore()

    @State private var target: SystemFontTarget = .regular
    @State private var showingImporter = false
    @State private var showingCustomFontPicker = false
    @AppStorage("facet.font.customReplacePath") private var customReplacePath = ""
    @AppStorage("facet.font.glyphScale") private var fontGlyphScale = 1.0
    @AppStorage("facet.font.lineGap") private var fontLineGap = 1.0
    @State private var showingRepoSheet = false
    @State private var feedback: ToolOperationFeedback?
    @State private var isApplying = false
    @State private var applyingItemID: String?
    @State private var progressTitle = ""
    @State private var progressSubtitle: String?
    @State private var targetSizes: [SystemFontTarget: Int64] = [:]
    @State private var showingTargetDetails = false
    @State private var showingRestoreFontsConfirm = false
    @State private var needsSpringBoardRefresh = false
    @State private var refreshSummaryTitle = ""
    // Font library: live preview text (rendered in each font's own glyphs) and
    // a search filter for large imported libraries.
    @State private var previewText = SystemFontTool.defaultPreviewText
    @State private var fontSearch = ""

    /// Default per-font preview string (WCPulse's): one line covering a Chinese
    /// word, full-width punctuation, lowercase Latin and digits.
    static let defaultPreviewText = "一个我爱的字体小预览：（abc123）"

    private var currentTargetSize: Int64 {
        targetSizes[target] ?? 0
    }

    private var isBusy: Bool {
        isApplying || krwAccess.busy
    }

    private var filteredLocalFonts: [ImportedLocalFont] {
        let q = fontSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return catalog.localFonts }
        return catalog.localFonts.filter { $0.name.lowercased().contains(q) }
    }

    private var bottomBarMode: ToolActionBottomBar.Mode {
        guard krwAccess.isActive else { return .hidden }
        if isBusy {
            return .busy(
                title: progressTitle.isEmpty ? L("Applying…") : progressTitle,
                subtitle: progressSubtitle
            )
        }
        if needsSpringBoardRefresh {
            return .refreshReady(
                title: refreshSummaryTitle.isEmpty ? L("Font updated") : refreshSummaryTitle,
                subtitle: L("Refresh SpringBoard to apply the font across the system."),
                actionTitle: L("Refresh"),
                onRefresh: {
                    needsSpringBoardRefresh = false
                    model.respring()
                }
            )
        }
        return .hidden
    }

    static let fontTypes: [UTType] = {
        var types: [UTType] = [.font]
        if let ttc = UTType(filenameExtension: "ttc") { types.append(ttc) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        return types
    }()

    var body: some View {
        KRWAccessGate {
            List {
                Section {
                    Picker(L("Target"), selection: $target) {
                        ForEach(SystemFontTarget.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)

                    Text(target.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if currentTargetSize > 0 && target == .emoji {
                        LabeledContent(
                            L("Maximum size"),
                            value: ByteCountFormatter.string(fromByteCount: currentTargetSize, countStyle: .file)
                        )
                    }

                    DisclosureGroup(L("Details"), isExpanded: $showingTargetDetails) {
                        Text(target.systemPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                } header: {
                    Text(L("Target Font"))
                } footer: {
                    Text(L("The font is automatically split by writing system and each piece is fit to its slot, so a large multi-language font is fine. Changes revert after a reboot."))
                }

                Section {
                    percentRow(L("Character size"), value: $fontGlyphScale, range: 0.7...1.3)
                    percentRow(L("Line spacing"), value: $fontLineGap, range: 0.8...2.0)
                    if fontGlyphScale != 1.0 || fontLineGap != 1.0 {
                        Button(L("Reset adjustments")) { fontGlyphScale = 1.0; fontLineGap = 1.0 }
                    }
                } header: {
                    Text(L("Adjust (built-in editor)"))
                } footer: {
                    Text(L("Character size resizes the glyphs within their spacing (the “字面”), keeping layout; line spacing loosens or tightens line height. Applied to the next font you apply. Emoji is not affected."))
                }

                if let feedback {
                    Section {
                        ToolFeedbackRow(feedback: feedback)
                    }
                }

                Section {
                    Button {
                        showingImporter = true
                    } label: {
                        Label(L("Import Local Fonts (.ttf / .ttc / .otf)"), systemImage: "plus.circle.fill")
                    }
                    .disabled(isBusy)

                    if !catalog.localFonts.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "character.cursor.ibeam").foregroundStyle(.secondary)
                            TextField(L("Preview text"), text: $previewText)
                                .autocorrectionDisabled()
                            if !previewText.isEmpty {
                                Button { previewText = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                            }
                        }
                        if catalog.localFonts.count > 6 {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                                TextField(L("Search fonts"), text: $fontSearch)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }
                    }

                    if catalog.localFonts.isEmpty {
                        Text(L("Import font files to preview and apply them. You can import many at once."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredLocalFonts) { font in
                            localFontRow(font)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        catalog.removeLocalFont(font)
                                    } label: {
                                        Label(L("Delete"), systemImage: "trash")
                                    }
                                    .disabled(isBusy)
                                }
                        }
                    }
                } header: {
                    Text(catalog.localFonts.isEmpty
                         ? L("Local Fonts")
                         : L("Local Fonts") + " (\(filteredLocalFonts.count)/\(catalog.localFonts.count))")
                } footer: {
                    Text(L("Each row renders the preview text in that font. Select a target above, then tap Apply on any font. Swipe left to delete."))
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .foregroundStyle(.secondary)
                        TextField("/System/Library/Fonts/Core/SFUIRounded.ttf",
                                  text: $customReplacePath)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote.monospaced())
                        if !customReplacePath.isEmpty {
                            Button { customReplacePath = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                    if let size = customTargetSize {
                        Text(String(format: L("Target file: %@ · original %@"),
                                    (customReplacePath as NSString).lastPathComponent,
                                    ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        showingCustomFontPicker = true
                    } label: {
                        Label(L("Pick a font and replace this path"), systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(isBusy || !customPathIsValidTarget)
                } header: {
                    Text(L("Custom Path Replacement (Advanced)"))
                } footer: {
                    Text(L("Replace the font at any system path with a font you pick — the bytes are written as-is, so pick a complete font that fits. The replacement cannot exceed the original file size. Reverts after reboot."))
                }

                ForEach(catalog.repos) { repo in
                    Section {
                        if repo.isLoading {
                            HStack {
                                Text(L("Loading font source…"))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                ProgressView()
                            }
                        } else if let error = repo.error {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("Failed to load font source"))
                                    .font(.subheadline)
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        } else if let feed = repo.feed {
                            let items = target == .emoji ? feed.emojis : feed.fonts
                            if items.isEmpty {
                                Text(L("No matching entries in this source"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(items) { entry in
                                    repoRow(entry: entry, repoName: feed.name, isEmoji: target == .emoji)
                                }
                            }
                        }
                    } header: {
                        Text(repo.feed?.name ?? repo.url)
                            .textCase(nil)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        showingRestoreFontsConfirm = true
                    } label: {
                        Label(L("Restore Default Fonts"), systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(isBusy || !krwAccess.isActive)
                } header: {
                    Text(L("Restore & Reset"))
                } footer: {
                    Text(L("Restores the original system fonts backed up before your first change. Rebooting your device also restores defaults."))
                }

                Section {
                    Button {
                        needsSpringBoardRefresh = false
                        model.respring()
                    } label: {
                        Label(L("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                    }
                    .disabled(isBusy)
                }
            }
            .safeAreaInset(edge: .bottom) {
                ToolActionBottomBar(mode: bottomBarMode)
            }
        }
        .navigationTitle(L("System Font Replacement"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showingRepoSheet = true
                } label: {
                    Image(systemName: "shippingbox")
                }
                .accessibilityLabel(L("Font Repositories"))
            }
        }
        .task {
            refreshTargetSizes()
            catalog.inspectLocalFontsIfNeeded()
            if catalog.repos.isEmpty {
                await catalog.refreshRepos()
            }
        }
        .onChange(of: target) { _ in
            refreshTargetSizes()
        }
        .onReceive(KRWAccessManager.shared.$state) { state in
            if case .sandboxEscaped = state {
                refreshTargetSizes()
            }
        }
        .sheet(isPresented: $showingImporter) {
            // asCopy picker: iOS copies the chosen files into a container Facet
            // owns, so their bytes are readable without a security-scoped
            // bookmark. The plain SwiftUI `.fileImporter` greys out non-owned
            // font files and its security-scoped copy fails for them.
            FontCopyDocumentPicker(types: Self.fontTypes) { urls in
                showingImporter = false
                guard !urls.isEmpty else { return }
                var ok = 0
                var lastError: String?
                for url in urls {
                    do { try catalog.importLocalFont(from: url); ok += 1 }
                    catch { lastError = error.localizedDescription }
                }
                if ok > 0 {
                    // Auto-select the matching target so a Chinese font doesn't
                    // land on the small English (SFUI) slot and look "too large".
                    // Read the imported copy: importLocalFont already released the
                    // picker's security scope, so the original URL may be unreadable.
                    if let imported = catalog.localFonts.first?.path,
                       let data = try? Data(contentsOf: URL(fileURLWithPath: imported)),
                       let detected = Self.detectTarget(fromData: data) {
                        target = detected
                    }
                    feedback = ToolOperationFeedback(
                        kind: .info,
                        title: urls.count == 1
                            ? String(format: L("Imported font: %@"), urls[0].lastPathComponent)
                            : String(format: L("Imported %d fonts"), ok),
                        detail: lastError)
                } else {
                    feedback = ToolOperationFeedback(
                        kind: .error,
                        title: L("Could not import font"),
                        detail: lastError)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingCustomFontPicker) {
            FontCopyDocumentPicker(types: Self.fontTypes) { urls in
                showingCustomFontPicker = false
                guard let url = urls.first else { return }
                Task { await applyRawToCustomPath(url: url) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingRepoSheet) {
            FontRepoManagerSheet(catalog: catalog)
        }
        .alert(L("Restore Default Fonts"), isPresented: $showingRestoreFontsConfirm) {
            Button(L("Restore"), role: .destructive) {
                Task { await restoreDefaultFonts() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Original system fonts will be written back. Refresh SpringBoard afterward to apply."))
        }
    }

    private func refreshTargetSizes() {
        var sizes: [SystemFontTarget: Int64] = [:]
        for item in SystemFontTarget.allCases {
            sizes[item] = Self.targetFileSize(item)
        }
        targetSizes = sizes
    }

    nonisolated private static func targetFileSize(_ target: SystemFontTarget) -> Int64 {
        var st = stat()
        return stat(target.systemPath, &st) == 0 ? Int64(st.st_size) : 0
    }

    private static func fileSize(atPath path: String) -> Int64 {
        var st = stat()
        return stat(path, &st) == 0 ? Int64(st.st_size) : 0
    }

    /// Pick the target an imported font actually fits, so users don't land on
    /// English (SFUI) with a Chinese font and see a misleading "too large".
    /// A PingFang / CJK font belongs in the Chinese slot (the only one large
    /// enough); SFUI / Latin-only fonts belong in Regular.
    nonisolated private static func detectTarget(fromData data: Data) -> SystemFontTarget? {
        let ps = (SystemFontPorter.postScriptName(data) ?? "").lowercased()
        if ps.contains("pingfang") { return .chinese }
        if ps.contains("sfui") || ps.contains("sfpro") || ps.contains("sf-pro") || ps.contains(".sf") {
            return .regular
        }
        if let coverage = SystemFontPorter.coverage(data), coverage.cjkSampleMissing == 0 {
            return .chinese
        }
        return .regular
    }

    /// A custom replacement target is valid when the user typed an absolute path
    /// to an existing, non-empty file (an existing system font to overwrite).
    private var customPathIsValidTarget: Bool {
        let p = customReplacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.hasPrefix("/") && Self.fileSize(atPath: p) > 0
    }

    private var customTargetSize: Int64? {
        let p = customReplacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.hasPrefix("/") else { return nil }
        let size = Self.fileSize(atPath: p)
        return size > 0 ? size : nil
    }

    /// Raw-replace the font at a user-specified system path with the picked
    /// font. No per-target metric/name rewriting: the bytes are written as-is,
    /// so the user must pick a complete, fitting font. Size-validated against
    /// the original (in-place writes cannot grow the file).
    private func applyRawToCustomPath(url: URL) async {
        let path = customReplacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { return }
        guard !isBusy else { return }
        guard krwAccess.isActive else {
            krwAccess.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active."))
            return
        }
        let original = Self.fileSize(atPath: path)
        guard original > 0 else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not import font"),
                detail: String(format: L("No file exists at %@."), path))
            return
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            feedback = ToolOperationFeedback(
                kind: .error, title: L("Could not read font file"),
                technicalDetails: url.lastPathComponent)
            return
        }
        guard Int64(data.count) <= original else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Replacement is too large"),
                detail: String(format: L("The chosen font (%@) is larger than the original (%@) and cannot be written in place."),
                               ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file),
                               ByteCountFormatter.string(fromByteCount: original, countStyle: .file)))
            return
        }

        isApplying = true
        progressTitle = String(format: L("Applying %@…"), url.lastPathComponent)
        defer { isApplying = false; progressTitle = ""; progressSubtitle = nil }

        let result = await registry.stageOrWriteAsync(
            data: data, targetPath: path, label: "font:custom")
        if result.ok {
            feedback = ToolOperationFeedback(
                kind: .info,
                title: String(format: L("Replaced %@"), (path as NSString).lastPathComponent),
                detail: L("Refresh SpringBoard or reboot to see the change."))
            needsSpringBoardRefresh = true
        } else {
            feedback = ToolOperationFeedback(
                kind: .error, title: L("Could not apply font"),
                technicalDetails: result.message)
        }
    }

    private enum FontFitEvaluation {
        case ready
        case missingChineseForTarget
        case exceedsSize(limit: Int64)
    }

    private func evaluateFit(fontSize: Int64, hasCJK: Bool?) -> FontFitEvaluation {
        // The Chinese target still needs Chinese glyphs to do anything.
        if target == .chinese && hasCJK == false { return .missingChineseForTarget }
        // Every target except Emoji is subsetted per writing system before it is
        // written, so one big multi-script font no longer has to fit the slot —
        // only its (small) per-script subset does, which prepareFontData checks
        // and fails gracefully on. So the raw file size is not a blocker here.
        // Emoji is written as-is, so it still has to fit.
        if target == .emoji {
            let limit = targetSizes[.emoji] ?? Self.targetFileSize(.emoji)
            if limit > 0 && fontSize > limit { return .exceedsSize(limit: limit) }
        }
        return .ready
    }

    @ViewBuilder
    private func percentRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: "\(Int((value.wrappedValue * 100).rounded()))%")
            Slider(value: value, in: range, step: 0.01)
        }
    }

    @ViewBuilder
    private func localFontRow(_ font: ImportedLocalFont) -> some View {
        let inspection = catalog.inspections[font.path]
        let fontSize = inspection?.fileSize ?? catalog.fileSize(at: font.path)
        let fit = evaluateFit(fontSize: fontSize, hasCJK: inspection?.hasCJK)
        let isThisApplying = applyingItemID == font.id
        let canApply: Bool = {
            guard krwAccess.isActive, !isBusy else { return false }
            if case .ready = fit { return true }
            return false
        }()

        let sizeText = ByteCountFormatter.string(fromByteCount: fontSize, countStyle: .file)
        let coverageText: String? = {
            guard target != .emoji, let hasCJK = inspection?.hasCJK else { return nil }
            return hasCJK ? L("Latin & Chinese") : L("Latin only")
        }()
        let metaLine = coverageText.map { "\(sizeText) · \($0)" } ?? sizeText

        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(font.name)
                    .font(catalog.previewFont(forPath: font.path, size: 17))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(previewText.isEmpty ? Self.defaultPreviewText : previewText)
                    .font(catalog.previewFont(forPath: font.path, size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)

                Text(metaLine)
                    .font(.caption)
                    .foregroundStyle(isExceedingSize(fit) ? Color.red : Color.secondary)
                    .lineLimit(1)

                switch fit {
                case .missingChineseForTarget:
                    Text(L("No Chinese glyphs for Chinese target"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                case .exceedsSize(let limit):
                    Text(String(format: L("Exceeds %@ limit"),
                                ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)))
                        .font(.caption2)
                        .foregroundStyle(.red)
                case .ready:
                    if let missing = inspection?.latinMissing, !missing.isEmpty {
                        Text(L("Missing characters") + ": " + missing.joined())
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isThisApplying {
                ProgressView()
                    .controlSize(.small)
                    .frame(minWidth: 58)
            } else {
                Button {
                    Task {
                        await applyFont(
                            itemID: font.id,
                            url: URL(fileURLWithPath: font.path),
                            name: font.name,
                            forcedTarget: nil
                        )
                    }
                } label: {
                    Text(L("Apply"))
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.accentColor)
                .controlSize(.small)
                .fixedSize()
                .disabled(!canApply)
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            catalog.inspectFontIfNeeded(at: font.path)
        }
    }

    private func isExceedingSize(_ fit: FontFitEvaluation) -> Bool {
        if case .exceedsSize = fit { return true }
        return false
    }

    @ViewBuilder
    private func repoRow(entry: FontRepoEntry, repoName: String, isEmoji: Bool) -> some View {
        let localURL = catalog.localCacheURL(for: entry, repoName: repoName, isEmoji: isEmoji)
        let isCached = localURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let isDownloading = catalog.downloadingURLs.contains(entry.url)
        let isThisApplying = applyingItemID == entry.id

        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(isCached && !isEmoji && localURL != nil
                        ? catalog.previewFont(forPath: localURL!.path, size: 17)
                        : .body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(isCached ? L("Downloaded") : L("Available to download"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isDownloading || isThisApplying {
                ProgressView()
                    .controlSize(.small)
                    .frame(minWidth: 58)
            } else if isCached, let localURL {
                Button {
                    Task {
                        await applyFont(
                            itemID: entry.id,
                            url: localURL,
                            name: entry.name,
                            forcedTarget: isEmoji ? .emoji : nil
                        )
                    }
                } label: {
                    Text(L("Apply"))
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.accentColor)
                .controlSize(.small)
                .fixedSize()
                .disabled(isBusy || !krwAccess.isActive)
            } else {
                Button {
                    Task {
                        do {
                            let downloaded = try await catalog.download(entry, repoName: repoName, isEmoji: isEmoji)
                            feedback = ToolOperationFeedback(
                                kind: .info,
                                title: String(format: L("Downloaded %@"), downloaded.lastPathComponent)
                            )
                        } catch {
                            feedback = ToolOperationFeedback(
                                kind: .error,
                                title: L("Download failed"),
                                detail: error.localizedDescription
                            )
                        }
                    }
                } label: {
                    Text(L("Download"))
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .fixedSize()
                .disabled(isBusy)
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            if isCached, !isEmoji, let localURL {
                catalog.ensureRepoPreviewLoaded(at: localURL.path)
            }
        }
    }

    /// A CJK font must go to both SFUI (Latin) and PingFang (Chinese)
    /// because iOS renders Chinese UI text from PingFang, not from SFUI.
    // Which system slots a font should fill. The Regular slot is the "auto"
    // entry: a font is routed to every writing system it actually covers
    // (English always; Chinese / Japanese / Korean when their glyphs are
    // present), each from the same source via per-script subsetting.
    nonisolated private static func coveredTargets(for raw: Data) -> [SystemFontTarget] {
        var out: [SystemFontTarget] = []
        if FacetFontScriptCoverage(raw, "latin") > 0 { out.append(.regular) }
        if FacetFontScriptCoverage(raw, "han") >= 2000 { out.append(.chinese) }
        if FacetFontScriptCoverage(raw, "kana") >= 40 { out.append(.japanese) }
        if FacetFontScriptCoverage(raw, "hangul") >= 1000 { out.append(.korean) }
        if out.isEmpty { out.append(.regular) }
        return out
    }

    private static func resolveTargets(
        selectedTarget: SystemFontTarget,
        forcedTarget: SystemFontTarget?,
        raw: Data,
        hasCJK: Bool
    ) -> [SystemFontTarget] {
        if let forced = forcedTarget { return [forced] }
        if selectedTarget == .regular { return coveredTargets(for: raw) }
        if selectedTarget == .chinese { return hasCJK ? [.chinese] : [] }
        return [selectedTarget]
    }

    // Keep only the glyphs a slot's writing system needs, so one multi-script
    // font can fill every slot. Falls back to the whole font if it is not
    // TrueType-outline or the subset came out empty.
    nonisolated private static func subsetForScript(_ raw: Data, _ script: String) -> Data {
        var count = 0
        let cps = (script == "all") ? FacetFontAllCodepoints(raw, &count)
                                    : FacetFontScriptCodepoints(script, &count)
        guard let cps, count > 0 else { return raw }
        defer { free(cps) }
        var err: NSError?
        if let sub = FacetFontSubsetTTF(raw, 0, cps, count, &err), sub.count > 1024 {
            return sub
        }
        return raw
    }

    private func applyFont(itemID: String, url: URL, name: String, forcedTarget: SystemFontTarget?) async {
        guard !isBusy else { return }
        guard krwAccess.isActive else {
            krwAccess.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active.")
            )
            return
        }

        isApplying = true
        applyingItemID = itemID
        progressTitle = String(format: L("Preparing %@…"), name)
        progressSubtitle = nil
        feedback = nil

        defer {
            isApplying = false
            applyingItemID = nil
            progressTitle = ""
            progressSubtitle = nil
        }

        let selectedTarget = self.target
        let readResult: (raw: Data?, hasCJK: Bool) = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return (nil, false) }
            let hasCJK = SystemFontPorter.coverage(data)?.cjkSampleMissing == 0
            return (data, hasCJK)
        }.value

        guard let raw = readResult.raw else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not read font file"),
                technicalDetails: url.lastPathComponent
            )
            return
        }

        let targets = Self.resolveTargets(
            selectedTarget: selectedTarget,
            forcedTarget: forcedTarget,
            raw: raw,
            hasCJK: readResult.hasCJK
        )
        guard !targets.isEmpty else {
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("No Chinese glyphs found"),
                detail: L("This font has no Chinese glyphs. Choose a font with Chinese coverage to replace Chinese.")
            )
            return
        }

        var succeededTargets: [SystemFontTarget] = []
        var failureReasons: [String] = []
        var technicalLines: [String] = []

        for (idx, t) in targets.enumerated() {
            progressTitle = String(format: L("Applying %@…"), name)
            progressSubtitle = targets.count > 1
                ? String(format: L("%@ (%d of %d)"), t.title, idx + 1, targets.count)
                : t.title

            let prepared: Result<Data, FontPrepareError> = await Task.detached(priority: .userInitiated) {
                Self.prepareFontData(raw: raw, for: t)
            }.value

            let payload: Data
            switch prepared {
            case .success(let data):
                payload = data
            case .failure(let error):
                failureReasons.append("\(t.title): \(error.userMessage)")
                technicalLines.append("[\(t.title)] \(error.userMessage)")
                continue
            }

            let result = await registry.stageOrWriteAsync(
                data: payload,
                targetPath: t.systemPath,
                label: "font-\(name)-\(t.rawValue)"
            )
            technicalLines.append("[\(t.title)] \(result.message)")
            if result.ok {
                succeededTargets.append(t)
                reloadFontDaemons()
            } else {
                failureReasons.append("\(t.title): \(L("Write failed"))")
            }
        }

        // One-tap: the Regular (auto) slot also restyles the Lock Screen clock
        // and the status-bar battery from the same font, so a single Apply does
        // English, Chinese, Japanese, Korean, the clock and the battery at once.
        // Picking a specific target instead replaces only that one file.
        if selectedTarget == .regular && forcedTarget == nil {
            let extra: [(title: String, ok: Bool)] = await Task.detached(priority: .userInitiated) {
                var out: [(String, Bool)] = []
                let clock = FacetClockFont.apply(fontData: raw, scale: 1.0, spacing: 1.0)
                out.append((L("Clock"), clock.ok))
                if let battery = try? Self.prepareFontData(raw: raw, for: .battery).get() {
                    let w = ToolBackendRegistry.shared.stageOrWrite(
                        data: battery, targetPath: SystemFontTarget.battery.systemPath,
                        label: "font-\(name)-battery")
                    out.append((L("Battery / Status Bar"), w.ok))
                }
                return out
            }.value
            for item in extra {
                technicalLines.append("[\(item.title)] \(item.ok ? "ok" : L("Write failed"))")
                if item.ok { needsSpringBoardRefresh = true; reloadFontDaemons() }
            }
        }

        refreshTargetSizes()

        let latinOnlyNote: String? = (selectedTarget == .regular && forcedTarget == nil && !readResult.hasCJK)
            ? L("This font has no Chinese glyphs; Chinese stays on its current font.")
            : nil

        if !succeededTargets.isEmpty && failureReasons.isEmpty {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = String(format: L("Applied “%@”"), name)
            if let latinOnlyNote {
                feedback = ToolOperationFeedback(
                    kind: .info,
                    title: String(format: L("Applied “%@” to %@"), name, succeededTargets.map(\.title).joined(separator: " & ")),
                    detail: latinOnlyNote
                )
            } else {
                feedback = nil
            }
        } else if !succeededTargets.isEmpty {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = L("Partially applied")
            let partialTitle = failureReasons.count == 1
                ? String(format: L("Updated %@, but 1 target failed"),
                         succeededTargets.map(\.title).joined(separator: " & "))
                : String(format: L("Updated %@, but %d targets failed"),
                         succeededTargets.map(\.title).joined(separator: " & "),
                         failureReasons.count)
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: partialTitle,
                detail: failureReasons.joined(separator: " · "),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not apply font"),
                detail: failureReasons.first,
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        }
    }

    enum FontPrepareError: Error {
        case message(String)
        var userMessage: String {
            switch self { case .message(let m): return m }
        }
    }

    /// The UPM and cached line-box metrics to fit the imported font to. These
    /// are read from the actual on-device original font when it is available,
    /// so the fit stays correct across iOS 27.x builds instead of relying on
    /// constants measured from a single build; the per-target constants are
    /// only a fallback when the original cannot be read.
    nonisolated private static func effectiveMetrics(for target: SystemFontTarget)
        -> (upm: Double, ascent: Double, descent: Double) {
        let fallback = (upm: target.originalUPM, ascent: target.cachedAscent, descent: target.cachedDescent)
        let original: Data?
        switch target {
        case .regular, .mono, .italic: original = SystemFontTemplateStore.originalSFUI()
        case .chinese: original = SystemFontTemplateStore.originalPingFangUI()
        case .japanese, .korean: original = nil  // use the per-target constants
        case .battery: original = SystemFontTemplateStore.originalStatusBarRounded()
        case .emoji: return fallback
        }
        guard let original else { return fallback }
        let sfnt = SystemFontPorter.tag(original, 0) == "ttcf"
            ? SystemFontPorter.ByteReader(data: original, offset: 12).u32() : 0
        guard let m = SystemFontPorter.verticalMetrics(original, sfntOffset: sfnt),
              m.unitsPerEm > 0, m.ascent > 0, m.descent < 0 else { return fallback }
        return (upm: Double(m.unitsPerEm), ascent: Double(m.ascent), descent: Double(abs(m.descent)))
    }

    nonisolated static func prepareFontData(raw: Data, for target: SystemFontTarget) -> Result<Data, FontPrepareError> {
        if target == .regular { _ = SystemFontTemplateStore.originalSFUI() }
        if target == .chinese { _ = SystemFontTemplateStore.originalPingFangUI() }
        if target == .battery { _ = SystemFontTemplateStore.originalStatusBarRounded() }
        if target == .japanese { _ = SystemFontTemplateStore.originalCJKSymbolsFallback() }

        let metrics = effectiveMetrics(for: target)
        let limit = targetFileSize(target)
        if target == .emoji {
            if limit > 0, Int64(raw.count) > limit {
                return .failure(.message(String(
                    format: L("Font is %@; target only has %@"),
                    ByteCountFormatter.string(fromByteCount: Int64(raw.count), countStyle: .file),
                    ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
                )))
            }
            return .success(raw)
        }

        // Split one multi-script font per writing system: keep only this slot's
        // script before porting, so the Latin subset fits the small SFUI slot
        // and each CJK slot gets exactly its own glyphs.
        var work = raw
        if let script = target.script {
            work = subsetForScript(raw, script)
            // Font-editor adjustments: character size ("字面") and line spacing.
            let gs = UserDefaults.standard.object(forKey: "facet.font.glyphScale") as? Double ?? 1.0
            let lg = UserDefaults.standard.object(forKey: "facet.font.lineGap") as? Double ?? 1.0
            if gs != 1.0 || lg != 1.0 {
                var editErr: NSError?
                if let edited = FacetFontEdit(work, gs, lg, &editErr), edited.count > 1024 {
                    work = edited
                }
            }
        }

        var candidate: Data?

        // Japanese (CJKSymbolsFallback): the stock file is a VARIABLE TTC whose
        // kana faces the system instantiates through fvar axes; a freshly rebuilt
        // collection drops fvar and the system rejects it (why kana never applied
        // before). OVERLAY the imported kana onto the original — keeping EVERY
        // original glyph (the slot also carries ①②③ + fullwidth forms that would
        // otherwise go blank/tofu) and theming only what the imported font
        // provides — then run FontPatcher so fvar/gvar/STAT and the face names are
        // preserved, exactly like the lara-style tools. Falls through to the
        // fresh-collection path if the pristine original was never captured.
        if target == .japanese, let original = SystemFontTemplateStore.originalCJKSymbolsFallback() {
            if let overlaid = FacetFontOverlayGlyphs(original, raw, nil), !overlaid.isEmpty {
                var patchError: NSString?
                var patchNote: NSString?
                if let adapted = fontpatch_adapt(original, overlaid, &patchError, &patchNote),
                   !adapted.isEmpty {
                    candidate = adapted
                }
            }
        }

        if candidate == nil, let namesResource = target.collectionNamesResource {
            // Chinese / Korean (or Japanese fallback): rebuild the many-face system
            // TTC (PingFang / Apple SD Gothic) around the shared subset.
            let namesURL = Bundle.main.url(forResource: namesResource, withExtension: "json")
            candidate = SystemFontPorter.pingFangCollection(
                from: work, namesURL: namesURL,
                fitTarget: (upm: Int(metrics.upm), ascent: metrics.ascent, descent: metrics.descent)
            )
        } else if candidate == nil, target == .regular || target == .battery {
            // Use the original variable font as the skeleton so names, all fvar
            // instances and weights resolve; inject the imported glyphs. The
            // status-bar font uses the same patcher with its own original.
            let template = target == .battery
                ? SystemFontTemplateStore.originalStatusBarRounded()
                : SystemFontTemplateStore.originalSFUI()
            guard let template else {
                return .failure(.message(L("Original system font backup is unavailable; reboot once and try again.")))
            }
            // Prefer the vendored lara-compatible font patcher (FontPatcher):
            // it keeps SFUI's fvar/STAT identity and names, scales the imported
            // glyphs/metrics to the system UPM, and drops hinting / glyph-index
            // tables that would corrupt rendering — robust for old or unusual
            // source fonts. Fall back to the in-tree laraPort if it cannot adapt
            // this source.
            // Regular (SFUI): overlay the imported glyphs ONTO the original SFUI
            // instead of replacing it wholesale, so the thousands of symbols only
            // SFUI carries (Roman numerals, math, ★①②○→ …) survive — a wholesale
            // replacement blanks every symbol the imported font lacks. Glyphs are
            // scaled linearly about the origin so the baseline is preserved (no
            // digit sink). Still run through FontPatcher for SFUI's fvar identity
            // and an empty gvar. Battery keeps the plain subset (digits only).
            var patchSource = work
            if target == .regular,
               let overlaid = FacetFontOverlayGlyphs(template, raw, nil), !overlaid.isEmpty {
                patchSource = overlaid
            }
            var patchError: NSString?
            var patchNote: NSString?
            if let adapted = fontpatch_adapt(template, patchSource, &patchError, &patchNote),
               !adapted.isEmpty {
                candidate = adapted
            } else if let patched = SystemFontPorter.laraPort(
                        source: patchSource, template: template, targetUPM: Int(metrics.upm),
                        cachedAscent: metrics.ascent, cachedDescent: metrics.descent) {
                candidate = patched
            } else {
                return .failure(.message(
                    (patchError as String?) ?? String(format: L("Could not prepare font for %@"), target.title)))
            }
        } else if var ported = SystemFontPorter.port(work, options: target.portOptions(for: work)) {
            if SystemFontPorter.fitToCachedLineBox(
                &ported, targetUPM: Int(metrics.upm), cachedAscent: metrics.ascent,
                cachedDescent: metrics.descent, cjkOnly: false
            ) != nil {
                candidate = ported
            }
        }

        guard let ported = candidate else {
            return .failure(.message(String(format: L("Could not prepare font for %@"), target.title)))
        }
        if limit > 0, Int64(ported.count) > limit {
            return .failure(.message(String(
                format: L("Font is %@; target only has %@"),
                ByteCountFormatter.string(fromByteCount: Int64(ported.count), countStyle: .file),
                ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            )))
        }
        return .success(ported)
    }

    private func restoreDefaultFonts() async {
        guard !isBusy else { return }
        guard krwAccess.isActive else {
            krwAccess.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active.")
            )
            return
        }

        isApplying = true
        progressTitle = L("Restoring default fonts…")
        progressSubtitle = nil
        feedback = nil

        defer {
            isApplying = false
            progressTitle = ""
            progressSubtitle = nil
        }

        let items: [(SystemFontTarget, Data)] = await Task.detached(priority: .userInitiated) {
            var found: [(SystemFontTarget, Data)] = []
            if let data = SystemFontTemplateStore.originalSFUIBackup() {
                found.append((.regular, data))
            }
            if let data = SystemFontTemplateStore.originalPingFangBackup() {
                found.append((.chinese, data))
            }
            return found
        }.value

        guard !items.isEmpty else {
            feedback = ToolOperationFeedback(
                kind: .info,
                title: L("No font backups found"),
                detail: L("No original font backups found. A reboot also restores default fonts.")
            )
            return
        }

        var restoredCount = 0
        var failedCount = 0
        var technicalLines: [String] = []

        for (idx, (t, data)) in items.enumerated() {
            progressSubtitle = items.count > 1
                ? String(format: L("%@ (%d of %d)"), t.title, idx + 1, items.count)
                : t.title

            let result = await registry.stageOrWriteAsync(
                data: data,
                targetPath: t.systemPath,
                label: "font-restore-\(t.rawValue)"
            )
            technicalLines.append("[\(t.title)] \(result.message)")
            if result.ok {
                restoredCount += 1
                reloadFontDaemons()
            } else {
                failedCount += 1
            }
        }

        refreshTargetSizes()

        if restoredCount > 0 && failedCount == 0 {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = L("Default fonts restored")
            feedback = nil
        } else if restoredCount > 0 {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = L("Partially restored")
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("Some default fonts could not be restored"),
                detail: L("Rebooting your device will restore any remaining system fonts."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not restore default fonts"),
                detail: L("Rebooting your device also restores defaults."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        }
    }

    private func reloadFontDaemons() {
        // Cyanide's font overwrite also restarts the lock-screen clock
        // owners. A SpringBoard respring alone leaves chronod/PosterBoard and
        // widget processes holding the previous font.
        for daemon in ["fontd", "com.apple.fontd", "CoreTextServicesD", "chronod", "PosterBoard"] {
            let rc = SystemOTATool.runCommand("/usr/bin/killall", [daemon])
            if rc == 0 {
                FacetLog.shared.append("[font] reloaded \(daemon)")
            }
        }
    }
}

private struct FontRepoManagerSheet: View {
    @ObservedObject var catalog: SystemFontCatalogStore
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddAlert = false
    @State private var newURL = ""

    var body: some View {
        NavigationStack {
            List {
                Section(L("Font Repositories")) {
                    ForEach(catalog.repos) { repo in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.feed?.name ?? repo.url)
                                    .font(.headline)
                                if let author = repo.feed?.author, !author.isEmpty {
                                    Text(author)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(repo.url)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if repo.isLoading {
                                ProgressView()
                            }
                        }
                        .swipeActions {
                            if repo.url != SystemFontCatalogStore.defaultRepoURL {
                                Button(role: .destructive) {
                                    catalog.removeRepo(repo.url)
                                } label: {
                                    Label(L("Delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Font Repositories"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Done")) { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        Task { await catalog.refreshRepos() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button {
                        newURL = ""
                        showingAddAlert = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert(L("Add Font Repository"), isPresented: $showingAddAlert) {
                TextField("https://…/fonts.json", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Button(L("Add")) {
                    Task { await catalog.addRepo(newURL) }
                }
                Button(L("Cancel"), role: .cancel) {}
            }
        }
    }
}

// MARK: - asCopy document picker (multi-select, for font import)

/// Multi-select `UIDocumentPickerViewController` in copy mode. `asCopy: true`
/// makes iOS copy each chosen file into a container Facet owns, so the bytes are
/// readable without a security-scoped bookmark — the plain SwiftUI
/// `.fileImporter` leaves non-owned font files unselectable (greyed out) and its
/// security-scoped copy fails for them.
struct FontCopyDocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private var done = false
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !done else { return }
            done = true
            onPick(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !done else { return }
            done = true
            onPick([])
        }
    }
}
