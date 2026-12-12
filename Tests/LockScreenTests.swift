// SPDX-License-Identifier: GPL-3.0-only
// Standalone macOS checks. Run scripts/test-lock-screen.sh.
import Foundation
import SwiftUI
import ZIPFoundation

@main enum LockScreenTests {
    @MainActor static func main() throws {
        try profiles()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try previews(in: dir)
        print("Lock Screen checks passed")
    }

    private static func expectFailure(_ operation: () throws -> Void) {
        do { try operation(); preconditionFailure("Expected rejection") }
        catch {}
    }

    private static func profiles() throws {
        var theme = LockScreenDesign()
        for invalid in ["", " \t\n", "hi\u{1}", String(repeating: "a", count: 91)] {
            theme.footnote = invalid
            expectFailure { _ = try theme.profile() }
        }
        theme.footnote = "  Xin chào 👋\n<ĐT> & \"Mây\" "
        theme.photo = Data("private photo".utf8)
        let plist = try PropertyListSerialization.propertyList(from: theme.profile(), format: nil) as! [String: Any]
        let content = plist["PayloadContent"] as! [[String: Any]]
        precondition(plist["PayloadType"] as? String == "Configuration")
        precondition(plist["PayloadRemovalDisallowed"] == nil && content.count == 1)
        precondition(content[0]["PayloadType"] as? String == "com.apple.shareddeviceconfiguration")
        precondition(content[0]["LockScreenFootnote"] as? String == "Xin chào 👋 <ĐT> & \"Mây\"")
        precondition(content[0].keys.filter { !$0.hasPrefix("Payload") } == ["LockScreenFootnote"])
        precondition(plist["PayloadUUID"] as? String != content[0]["PayloadUUID"] as? String)
        print("Profile validation, Unicode and single footnote payload passed")
    }

    private static func archive(_ files: [(String, Data)]) throws -> Data {
        let zip = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        for (name, data) in files {
            try zip.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count),
                             compressionMethod: .deflate) { offset, count in
                data.subdata(in: Int(offset)..<min(Int(offset) + count, data.count))
            }
        }
        return zip.data!
    }

    @MainActor private static func previews(in dir: URL) throws {
        var theme = LockScreenDesign()
        theme.footnote = "Xin chào"
        let tile = ImageRenderer(content: Color.purple.frame(width: 48, height: 48))
        let png = try ThemeImages.encoded(tile.cgImage!)
        let files = (0...9).reversed().map { ("Keys/other-\($0)---white.png", png) }
        let url = dir.appendingPathComponent("test.passthm")
        try archive(files).write(to: url)
        let digits = try ThemeImages.importDigits(from: url)
        precondition(digits.count == 10 && digits.allSatisfy { ThemeImages.image($0)?.width == 48 })
        let simple = (0...9).map { ("\($0).png", png) }
        let plain = try ThemeImages.digits(in: archive(simple))
        precondition(plain == digits)
        expectFailure { _ = try ThemeImages.digits(in: archive(Array(files.dropFirst()))) }
        expectFailure { _ = try ThemeImages.digits(in: archive(files + [("1.jpg", png)])) }
        expectFailure { _ = try ThemeImages.digits(in: archive(Array(files.dropLast()) + [("0.png", Data([1]))])) }
        expectFailure { _ = try ThemeImages.digits(in: Data(repeating: 0, count: 16 * 1_048_576 + 1)) }
        expectFailure { _ = try ThemeImages.digits(in: Data("not a ZIP".utf8)) }
        expectFailure { _ = try ThemeImages.thumbnail(Data()) }
        print("Simple and prefixed themes, missing/duplicate/corrupt/oversized imports passed")

        let pixels = CGSize(width: 1206, height: 2622)
        let pngWithMessage = try LockScreenArtwork.wallpaper(theme, pixels: pixels)
        let output = ThemeImages.image(pngWithMessage)!
        precondition(output.width == 1206 && output.height == 2622)
        theme.digits = digits
        theme.smallKeys = true
        let afterImport = try LockScreenArtwork.wallpaper(theme, pixels: pixels)
        precondition(afterImport == pngWithMessage, "Preview keys leaked into the wallpaper")
        theme.footnote = ""
        let plainWallpaper = try LockScreenArtwork.wallpaper(theme, pixels: pixels)
        precondition(plainWallpaper != pngWithMessage)
        theme.photo = try ThemeImages.thumbnail(png)
        let custom = try LockScreenArtwork.wallpaper(theme, pixels: CGSize(width: 1334, height: 750))
        precondition(ThemeImages.image(custom)?.height == 1334)
        print("Portrait export, custom image, wallpaper text and keypad separation passed")

        let library = LockScreenLibrary(directory: dir.appendingPathComponent("Library"))
        let first = try library.save(theme, name: "  My Theme  ")
        let other = try library.save(theme, name: "My Theme")
        let loaded = try library.load(first)
        precondition(first.name == "My Theme" && loaded == theme && other.id != first.id)
        let items = try library.list()
        precondition(items.count == 2)
        try library.delete(first)
        let remaining = try library.list()
        precondition(remaining.map(\.id) == [other.id])
        expectFailure { _ = try library.load(first) }
        expectFailure { _ = try library.save(theme, name: "   ") }
        print("Independent theme saves, reload and deletion passed")
    }
}
