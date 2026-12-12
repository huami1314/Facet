// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

struct LockScreenDesign: Codable, Equatable {
    enum Palette: String, Codable, CaseIterable {
        case dusk = "Dusk", lagoon = "Lagoon", ember = "Ember"
    }

    var palette: Palette = .dusk
    var photo: Data?
    var footnote = ""
    var position = 0.815
    var bold = false
    var smallKeys = false
    var digits: [Data] = []

    static let limit = 90
    var message: String {
        footnote.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // Only the text belongs in Apple's Lock Screen Message payload. Installation
    // and supervision are managed by iOS, independently of Facet's editor.
    func profile() throws -> Data {
        let text = message
        guard !text.isEmpty, footnote.count <= Self.limit, footnote.utf8.count <= 2048,
              !text.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || $0.value == 0xFFFE || $0.value == 0xFFFF
              }) else { throw DesignError.message }
        let identifier = "com.huami.facet.lockscreen"
        let payload: [String: Any] = [
            "PayloadType": "com.apple.shareddeviceconfiguration",
            "PayloadVersion": 1, "PayloadUUID": UUID().uuidString,
            "PayloadIdentifier": identifier + ".message",
            "LockScreenFootnote": text
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration", "PayloadVersion": 1,
            "PayloadUUID": UUID().uuidString, "PayloadIdentifier": identifier,
            "PayloadDisplayName": "Facet – " + L("Lock Screen Footnote"),
            "PayloadContent": [payload]
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}

enum DesignError: LocalizedError {
    case message, photo, theme, size, render, saved
    var errorDescription: String? {
        switch self {
        case .message: return L("Enter a short, printable footnote.")
        case .photo: return L("Choose a valid photo under 32 MB.")
        case .theme: return L("Choose a ZIP or .passthm with one image per digit, 0–9.")
        case .size: return L("This theme is too large. Use up to 16 MB and 256 entries.")
        case .render: return L("Could not render the wallpaper.")
        case .saved: return L("This saved theme cannot be opened.")
        }
    }
}

enum ThemeImages {
    private static let mb = 1_048_576

    static func image(_ bytes: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func encoded(_ image: CGImage, type: UTType = .png) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { throw DesignError.render }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw DesignError.render }
        return output as Data
    }

    // A new image also drops file metadata and normalizes orientation.
    static func thumbnail(_ bytes: Data, digit: Bool = false) throws -> Data {
        let error: DesignError = digit ? .theme : .photo
        guard !bytes.isEmpty, bytes.count <= 32 * mb,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 32_768, h <= 32_768,
              w * h <= (digit ? 16 : 100) * 1_000_000 else { throw error }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: digit ? 384 : 3200
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw error }
        return try encoded(image, type: digit ? .png : .jpeg)
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let result = try file.read(upToCount: limit + 1), result.count <= limit else {
            throw DesignError.size
        }
        return result
    }

    static func importDigits(from url: URL) throws -> [Data] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard ["passthm", "zip"].contains(url.pathExtension.lowercased()) else { throw DesignError.theme }
        return try digits(in: read(url, limit: 16 * mb))
    }

    // Never extract archive paths. Only decode a complete, unambiguous digit set.
    static func digits(in bytes: Data) throws -> [Data] {
        guard bytes.count <= 16 * mb else { throw DesignError.size }
        guard let zip = try? Archive(data: bytes, accessMode: .read, pathEncoding: nil) else { throw DesignError.theme }
        var images: [Int: Data] = [:]
        var remaining = 24 * mb
        for (index, entry) in zip.enumerated() {
            guard index < 256 else { throw DesignError.size }
            guard entry.type != .symlink else { throw DesignError.theme }
            guard entry.type == .file, !entry.path.hasPrefix("__MACOSX/") else { continue }
            let file = entry.path as NSString
            guard ["png", "jpg", "jpeg"].contains(file.pathExtension.lowercased()) else { continue }
            let stem = (file.deletingPathExtension as NSString).lastPathComponent
            guard let digit = digitIndex(stem) else { continue }
            guard images[digit] == nil else { throw DesignError.theme }
            guard entry.uncompressedSize <= UInt64(min(remaining, 4 * mb)) else { throw DesignError.size }
            var data = Data()
            let checksum = try zip.extract(entry) { chunk in
                guard data.count + chunk.count <= Int(entry.uncompressedSize) else { throw DesignError.size }
                data.append(chunk)
            }
            guard checksum == entry.checksum, data.count == Int(entry.uncompressedSize) else {
                throw DesignError.theme
            }
            remaining -= data.count
            images[digit] = try thumbnail(data, digit: true)
        }
        guard images.count == 10 else { throw DesignError.theme }
        return (0...9).compactMap { images[$0] }
    }

    static func digitIndex(_ stem: String) -> Int? {
        // Accept 0.png, 0@2x.png, and a localized prefix such as en-0-…
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        let token = parts.count > 1 ? parts[1] : parts[0]
        let name = token.split(separator: "@", omittingEmptySubsequences: false).first ?? ""
        guard name.utf8.count == 1, let value = Int(name), (0...9).contains(value) else { return nil }
        return value
    }
}

struct LockScreenLibrary {
    struct Item: Codable, Identifiable {
        let id: UUID
        let name: String
    }

    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                    in: .userDomainMask)[0]
        .appendingPathComponent("LockScreenThemes", isDirectory: true)) {
        self.directory = directory
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("plist")
    }

    private struct Record: Codable {
        let item: Item
        let design: LockScreenDesign
    }

    func save(_ design: LockScreenDesign, name: String) throws -> Item {
        let item = Item(id: UUID(), name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)))
        guard !item.name.isEmpty else { throw DesignError.saved }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(Record(item: item, design: design))
        guard data.count <= 32 * 1_048_576 else { throw DesignError.size }
        try data.write(to: url(item.id), options: .atomic)
        return item
    }

    func list() throws -> [Item] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        struct Header: Decodable { let item: Item }
        return files.compactMap { file in
            guard file.pathExtension == "plist",
                  let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let bytes = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let header = try? PropertyListDecoder().decode(Header.self, from: bytes),
                  header.item.id == id else { return nil }
            return header.item
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(_ item: Item) throws -> LockScreenDesign {
        let bytes = try ThemeImages.read(url(item.id), limit: 32 * 1_048_576)
        let record = try PropertyListDecoder().decode(Record.self, from: bytes)
        let design = record.design
        guard record.item.id == item.id, (0.67...0.89).contains(design.position),
              design.footnote.count <= LockScreenDesign.limit,
              design.digits.isEmpty || design.digits.count == 10 else { throw DesignError.saved }
        return design
    }

    func delete(_ item: Item) throws {
        try FileManager.default.removeItem(at: url(item.id))
    }
}
