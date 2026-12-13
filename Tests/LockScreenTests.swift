// SPDX-License-Identifier: GPL-3.0-only
// Standalone macOS checks. Run scripts/test-lock-screen.sh.
import Foundation
import CoreGraphics
import ZIPFoundation

@main enum LockScreenTests {
    @MainActor static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let digits = try imports(in: dir)
        try savedThemes(in: dir, digits: digits)
        errorMessages()
        try await KeypadImportStateTests.run(archiveURL: dir.appendingPathComponent("TelephonyUI.PASSTHM"))
        print("Passcode Theme checks passed")
    }

    private static func expectFailure(_ operation: () throws -> Void) {
        do { try operation(); preconditionFailure("Expected rejection") }
        catch {}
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

    private static func imports(in dir: URL) throws -> [Data] {
        let tile = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8,
                             bytesPerRow: 48 * 4, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        tile.setFillColor(CGColor(red: 0.5, green: 0.2, blue: 0.8, alpha: 1))
        tile.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        let png = try ThemeImages.encoded(tile.makeImage()!)
        let files = (0...9).reversed().map { ("Keys/other-\($0)---white.png", png) }
        let url = dir.appendingPathComponent("test.passthm")
        try archive(files).write(to: url)
        let digits = try ThemeImages.importDigits(from: url)
        precondition(digits.count == 10 && digits.allSatisfy { ThemeImages.image($0)?.width == 48 })
        let simple = (0...9).map { ("\($0).png", png) }
        let plain = try ThemeImages.digits(in: archive(simple))
        precondition(plain == digits)

        // Match real .passthm filenames without bundling anyone's theme artwork.
        let letters = ["", "", "A B C", "D E F", "G H I", "J K L", "M N O", "P Q R S", "T U V", "W X Y Z"]
        let telephony = (0...9).map { ("TelephonyUI-8/en-\($0)-\(letters[$0])--white-bold.png", png) }
        let providerCopy = dir.appendingPathComponent("TelephonyUI.PASSTHM")
        try archive(telephony + [("TelephonyUI-8/_small", Data())]).write(to: providerCopy)
        let importedTelephony = try ThemeImages.importDigits(from: providerCopy)
        precondition(importedTelephony == plain, "TelephonyUI filenames or _small marker rejected")
        let invalidExtension = dir.appendingPathComponent("theme.txt")
        try archive(simple).write(to: invalidExtension)
        expectFailure { _ = try ThemeImages.importDigits(from: invalidExtension) }
        let directory = dir.appendingPathComponent("folder.passthm", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        expectFailure { _ = try ThemeImages.importDigits(from: directory) }
        expectFailure { _ = try ThemeImages.digits(in: archive(Array(files.dropFirst()))) }
        expectFailure { _ = try ThemeImages.digits(in: archive(files + [("1.jpg", png)])) }
        expectFailure { _ = try ThemeImages.digits(in: archive(Array(files.dropLast()) + [("0.png", Data([1]))])) }
        expectFailure { _ = try ThemeImages.digits(in: Data(repeating: 0, count: 16 * 1_048_576 + 1)) }
        expectFailure { _ = try ThemeImages.digits(in: Data("not a ZIP".utf8)) }
        expectFailure { _ = try ThemeImages.thumbnail(Data()) }
        print("Simple and TelephonyUI themes, file types, missing/duplicate/corrupt/oversized imports passed")
        return digits
    }

    private static func savedThemes(in dir: URL, digits: [Data]) throws {
        let theme = LockScreenDesign(digits: digits)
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
        expectFailure { _ = try library.save(LockScreenDesign(), name: "Empty") }
        expectFailure { _ = try library.save(LockScreenDesign(digits: Array(digits.prefix(9))), name: "Incomplete") }
        expectFailure { _ = try library.save(LockScreenDesign(digits: Array(repeating: Data([1]), count: 10)), name: "Corrupt") }

        // Complete older records remain useful, but discarded legacy fields are
        // never decoded into the new model or copied into a newly saved record.
        let legacy = LockScreenLibrary.Item(id: UUID(), name: "Legacy complete theme")
        let legacyDesign: [String: Any] = [
            "digits": digits, "palette": "dusk", "photo": Data("legacy private image".utf8),
            "footnote": "legacy message", "position": 0.815, "bold": true, "smallKeys": true
        ]
        let legacyRecord: [String: Any] = [
            "item": ["id": legacy.id.uuidString, "name": legacy.name], "design": legacyDesign
        ]
        let legacyURL = library.directory.appendingPathComponent(legacy.id.uuidString + ".plist")
        try PropertyListSerialization.data(fromPropertyList: legacyRecord, format: .binary, options: 0).write(to: legacyURL)
        let migrated = try library.load(legacy)
        precondition(migrated.digits == digits)
        let migratedItems = try library.list()
        precondition(migratedItems.contains { $0.id == legacy.id })
        let saved = try library.save(migrated, name: "Migrated keys")
        let newData = try Data(contentsOf: library.directory.appendingPathComponent(saved.id.uuidString + ".plist"))
        let newRecord = try PropertyListSerialization.propertyList(from: newData, format: nil) as! [String: Any]
        let newDesign = newRecord["design"] as! [String: Any]
        precondition(Set(newDesign.keys) == Set(["digits"]), "Legacy fields leaked into a new theme")

        let noKeys = LockScreenLibrary.Item(id: UUID(), name: "Legacy empty theme")
        var emptyLegacy = legacyDesign
        emptyLegacy["digits"] = [Data]()
        let emptyRecord: [String: Any] = [
            "item": ["id": noKeys.id.uuidString, "name": noKeys.name], "design": emptyLegacy
        ]
        try PropertyListSerialization.data(fromPropertyList: emptyRecord, format: .binary, options: 0)
            .write(to: library.directory.appendingPathComponent(noKeys.id.uuidString + ".plist"))
        expectFailure { _ = try library.load(noKeys) }
        let completeItems = try library.list()
        precondition(!completeItems.contains { $0.id == noKeys.id })
        print("Complete-only saves, reload/delete, legacy complete-theme migration and discarded-field exclusion passed")
    }

    private static func errorMessages() {
        precondition(PasscodeThemeErrorText.message(DesignError.theme) == "Choose a ZIP or .passthm with one image per digit, 0–9.")
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError, userInfo: [
            NSLocalizedDescriptionKey: "Không thể đọc tệp",
            NSFilePathErrorKey: "/fixture/theme.passthm",
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 13)
        ])
        let text = PasscodeThemeErrorText.message(error)
        precondition(text.contains("Permission") && text.contains(NSCocoaErrorDomain) && text.contains("257"))
        precondition(text.contains("/fixture/theme.passthm") && text.contains(NSPOSIXErrorDomain) && text.contains("13"))
        precondition(!text.contains("Không thể"), "Feature error used a locale-dependent system sentence")
        let writeError = NSError(domain: NSPOSIXErrorDomain, code: 1, userInfo: [
            NSFilePathErrorKey: "/fixture/TelephonyUI-10/en-0---white.png",
            PasscodeThemeErrorText.operationKey: "open",
            NSLocalizedDescriptionKey: "Không được phép"
        ])
        let writeText = PasscodeThemeErrorText.message(writeError)
        precondition(writeText.contains("Operation: open") && writeText.contains(NSPOSIXErrorDomain))
        precondition(writeText.contains("(1)") && writeText.contains("/fixture/TelephonyUI-10/en-0---white.png"))
        precondition(!writeText.contains("Không được phép"), "Native writer details lost the English formatting")
        print("English feature errors with filesystem domain, code and path details passed")
    }
}
