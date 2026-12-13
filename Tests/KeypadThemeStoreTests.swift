// SPDX-License-Identifier: GPL-3.0-only
// Uses synthetic images, an in-memory system filesystem and isolated macOS
// metadata/write fixtures. Never touches iOS caches or the access transport.
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Darwin

@main enum KeypadThemeStoreTests {
    private static let directory = KeypadThemeStore.cacheDirectories[0]
    private static let letters = ["", "", "A B C", "D E F", "G H I", "J K L", "M N O", "P Q R S", "T U V", "W X Y Z"]

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let artwork = try (0...9).map { try png(size: 150, red: CGFloat($0 + 1) / 12, green: 0.7) }
        try filesystemMetadata(artwork: artwork[0])
        try filesystemWriter(artwork: artwork[0])
        try applyAndRestore(in: root.appendingPathComponent("success"), artwork: artwork)
        try blockedTargets(in: root.appendingPathComponent("blocked"), artwork: artwork)
        try partialWriteRecovery(in: root.appendingPathComponent("partial"), artwork: artwork)
        try rollbackFailure(in: root.appendingPathComponent("rollback"), artwork: artwork)
        try restoreFailure(in: root.appendingPathComponent("restore"), artwork: artwork)
        try corruptBackup(in: root.appendingPathComponent("manifest"), artwork: artwork)
        try backupFailure(in: root.appendingPathComponent("storage"), artwork: artwork)
        try noChangeFailure(in: root.appendingPathComponent("nochange"), artwork: artwork)
        try missingRestoreTargets(in: root.appendingPathComponent("evicted"), artwork: artwork)
        try orientation(in: root.appendingPathComponent("orientation"), artwork: artwork)
        print("Keypad filesystem metadata, existing-file writes and artwork transactions passed")
    }

    private static func path(_ digit: Int, locale: String = "en", text: String? = nil) -> String {
        directory + "/\(locale)-\(digit)-\(text ?? letters[digit])--white.png"
    }

    private static func populate(_ io: MemoryIO, locale: String = "en", size: Int = 64) throws {
        io.directories.insert(directory)
        for digit in 0...9 { io.files[path(digit, locale: locale)] = try png(size: size, red: 0.2, green: 0.1) }
    }

    private static func png(size: Int, red: CGFloat, green: CGFloat) throws -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                bytesPerRow: size * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: red, green: green, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size)))
        let bytes = NSMutableData()
        let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private static func size(_ data: Data) -> Int {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        precondition(image.width == image.height)
        return image.width
    }

    private static func failure(_ operation: () throws -> Void) -> Error {
        do { try operation() } catch { return error }
        preconditionFailure("Expected failure")
    }

    private static func filesystemMetadata(artwork: Data) throws {
        let manager = FileManager.default
        // macOS exposes this one temporary fixture via both /private/var and
        // /var. The live adapter uses exactly this metadata implementation.
        let fixture = "/private/var/tmp/FacetKeypadMetadata-\(UUID().uuidString)"
        let library = fixture + "/Library"
        let cache = library + "/Caches/TelephonyUI-10"
        try manager.createDirectory(atPath: cache, withIntermediateDirectories: true)
        defer { try? manager.removeItem(atPath: fixture) }
        let filesystem = KeypadThemeFilesystem(libraryRoot: library)
        let key = cache + "/en-0---white.png"
        try artwork.write(to: URL(fileURLWithPath: key))

        let directoryNode = try filesystem.node(at: cache)
        let aliasDirectoryNode = try filesystem.node(at: String(cache.dropFirst("/private".count)))
        let fileNode = try filesystem.node(at: key)
        let aliasFileNode = try filesystem.node(at: String(key.dropFirst("/private".count)))
        precondition(directoryNode?.kind == .directory && aliasDirectoryNode?.kind == .directory)
        precondition(fileNode?.kind == .regularFile && aliasFileNode?.kind == .regularFile)
        precondition(fileNode?.size == artwork.count && aliasFileNode?.size == artwork.count)
        precondition(directoryNode?.diagnosticDescription.contains("type=directory") == true)
        precondition(fileNode?.diagnosticDescription.contains("type=regularFile") == true)
        let foundationSpelling = URL(fileURLWithPath: cache).resolvingSymlinksInPath().path
        print("Real directory accepted independently of Foundation spelling: \(foundationSpelling)")

        let missingKey = try filesystem.node(at: cache + "/en-9---white.png")
        let missingCache = try filesystem.node(at: library + "/Caches/TelephonyUI-8")
        precondition(missingKey == nil && missingCache == nil)
        for rejected in [library + "/Caches/TelephonyUI-11", cache + "-extra", cache + "/../TelephonyUI-9",
                         cache + "/./en-0---white.png", cache + "//en-0---white.png", key + "\0ignored"] {
            let error = failure { _ = try filesystem.node(at: rejected) }
            guard let issue = error as? KeypadThemeError, case .unavailable = issue else {
                preconditionFailure("A path outside the literal cache allowlist was accepted")
            }
        }

        let leafLink = cache + "/en-1---white.png"
        try manager.createSymbolicLink(atPath: leafLink, withDestinationPath: key)
        let leafNode = try filesystem.node(at: leafLink)
        precondition(leafNode?.kind == .symbolicLink)
        precondition(leafNode?.diagnosticDescription.contains(leafLink) == true)
        let cacheLink = library + "/Caches/TelephonyUI-9"
        try manager.createSymbolicLink(atPath: cacheLink, withDestinationPath: cache)
        let cacheLinkNode = try filesystem.node(at: cacheLink)
        let throughCacheLink = try filesystem.node(at: cacheLink + "/en-0---white.png")
        precondition(cacheLinkNode?.kind == .symbolicLink && throughCacheLink?.kind == .symbolicLink)

        let linkedLibrary = fixture + "/ParentLink/Library"
        try manager.createDirectory(atPath: linkedLibrary, withIntermediateDirectories: true)
        let cachesLink = linkedLibrary + "/Caches"
        try manager.createSymbolicLink(atPath: cachesLink, withDestinationPath: library + "/Caches")
        let parentLinkNode = try KeypadThemeFilesystem(libraryRoot: linkedLibrary)
            .node(at: cachesLink + "/TelephonyUI-10/en-0---white.png")
        precondition(parentLinkNode?.kind == .symbolicLink)
        precondition(parentLinkNode?.diagnosticDescription.contains(cachesLink) == true)

        let anchorLink = fixture + "/LinkedLibrary"
        try manager.createSymbolicLink(atPath: anchorLink, withDestinationPath: library)
        let anchorLinkNode = try KeypadThemeFilesystem(libraryRoot: anchorLink)
            .node(at: anchorLink + "/Caches/TelephonyUI-10")
        precondition(anchorLinkNode?.kind == .symbolicLink)
        precondition(anchorLinkNode?.diagnosticDescription.contains(anchorLink) == true)

        let wrongLibrary = fixture + "/WrongType/Library"
        try manager.createDirectory(atPath: wrongLibrary, withIntermediateDirectories: true)
        try Data([1]).write(to: URL(fileURLWithPath: wrongLibrary + "/Caches"))
        let wrongType = failure {
            _ = try KeypadThemeFilesystem(libraryRoot: wrongLibrary)
                .node(at: wrongLibrary + "/Caches/TelephonyUI-10")
        } as NSError
        precondition(wrongType.domain == NSPOSIXErrorDomain && wrongType.code == Int(ENOTDIR))
        precondition(wrongType.localizedDescription.contains("type=regularFile"))
        precondition(wrongType.localizedDescription.contains(wrongLibrary + "/Caches"))

        let deniedLibrary = fixture + "/Denied/Library"
        try manager.createDirectory(atPath: deniedLibrary + "/Caches/TelephonyUI-10", withIntermediateDirectories: true)
        precondition(chmod(deniedLibrary, 0) == 0)
        defer { _ = chmod(deniedLibrary, mode_t(0o700)) }
        if geteuid() != 0 {
            let denied = failure {
                _ = try KeypadThemeFilesystem(libraryRoot: deniedLibrary)
                    .node(at: deniedLibrary + "/Caches/TelephonyUI-10")
            } as NSError
            precondition(denied.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(denied.code))
            precondition(denied.localizedDescription.contains(deniedLibrary))
            precondition(denied.localizedDescription.contains("errno="))
        } else {
            print("Denied-traversal fixture skipped because the test process runs as root")
        }
        print("Real alias, literal allowlist, leaf/parent symlink, ENOENT, ENOTDIR and permission metadata checks passed")
    }

    private static func filesystemWriter(artwork: Data) throws {
        let manager = FileManager.default
        let fixture = "/private/var/tmp/FacetKeypadWriter-\(UUID().uuidString)"
        let library = fixture + "/Library"
        let cache = library + "/Caches/TelephonyUI-10"
        try manager.createDirectory(atPath: cache, withIntermediateDirectories: true)
        defer { try? manager.removeItem(atPath: fixture) }
        let key = cache + "/other-0---white.png"
        let url = URL(fileURLWithPath: key)
        // A damaged existing image is also a legitimate restore target.
        let original = Data(repeating: 0xa5, count: artwork.count + 512)
        try original.write(to: url)
        let filesystem = KeypadThemeFilesystem(libraryRoot: library)
        let before = try filesystem.node(at: key)

        func checkBytes(_ path: String, _ expected: Data) throws {
            let actual = try Data(contentsOf: URL(fileURLWithPath: path))
            precondition(actual == expected, "Existing-file writer produced unexpected bytes")
        }
        func writer(_ calls: KeypadThemeWriteCalls) -> KeypadThemeFilesystem {
            KeypadThemeFilesystem(libraryRoot: library, writeCalls: calls)
        }

        try filesystem.writeExistingPNG(at: key, data: artwork)
        try checkBytes(key, artwork)
        let after = try filesystem.node(at: key)
        precondition(after?.size == artwork.count && before?.identity == after?.identity,
                     "Shorter replacement left trailing bytes or replaced the inode")
        // Empty before-bytes can occur when rolling back an attempted repair of
        // an already-truncated image. They still require fsync and exact length.
        try filesystem.writeExistingPNG(at: key, data: Data())
        try checkBytes(key, Data())
        try filesystem.writeExistingPNG(at: String(key.dropFirst("/private".count)), data: artwork)
        try checkBytes(key, artwork)

        let missing = cache + "/other-9---white.png"
        _ = failure { try filesystem.writeExistingPNG(at: missing, data: artwork) }
        precondition(!manager.fileExists(atPath: missing), "Writer created a missing native image")
        let missingCache = library + "/Caches/TelephonyUI-8"
        _ = failure { try filesystem.writeExistingPNG(at: missingCache + "/other-9---white.png", data: artwork) }
        precondition(!manager.fileExists(atPath: missingCache), "Writer created a cache directory")
        let directoryKey = cache + "/other-8---white.png"
        try manager.createDirectory(atPath: directoryKey, withIntermediateDirectories: false)
        let outside = fixture + "/other-0---white.png"
        let outsideOriginal = Data(repeating: 0x5a, count: artwork.count)
        let marker = cache + "/_big"
        try outsideOriginal.write(to: URL(fileURLWithPath: outside))
        try original.write(to: URL(fileURLWithPath: marker))
        let leafLink = cache + "/other-1---white.png"
        try manager.createSymbolicLink(atPath: leafLink, withDestinationPath: key)
        let cacheLink = library + "/Caches/TelephonyUI-9"
        try manager.createSymbolicLink(atPath: cacheLink, withDestinationPath: cache)
        for rejected in [cache, directoryKey, outside, marker, leafLink,
                         cacheLink + "/other-0---white.png", cache + "/../TelephonyUI-10/other-0---white.png"] {
            _ = failure { try filesystem.writeExistingPNG(at: rejected, data: artwork) }
        }
        _ = failure { try filesystem.writeExistingPNG(at: key, data: Data(repeating: 1, count: 2 * 1_048_576 + 1)) }
        try checkBytes(key, artwork)
        try checkBytes(outside, outsideOriginal)
        try checkBytes(marker, original)

        // Exercise the real descriptors with interrupted and short syscalls.
        var calls = KeypadThemeWriteCalls()
        var opens = 0, truncates = 0, writes = 0, syncs = 0, closes = 0
        calls.open = { path, flags in
            precondition(flags & (O_CREAT | O_TRUNC) == 0 && flags & O_NOFOLLOW != 0 && flags & O_NONBLOCK != 0)
            opens += 1
            if opens == 1 { errno = EINTR; return -1 }
            return Darwin.open(path, flags)
        }
        calls.truncate = { descriptor, size in
            truncates += 1
            if truncates == 1 { errno = EINTR; return -1 }
            return Darwin.ftruncate(descriptor, size)
        }
        calls.write = { descriptor, bytes, count in
            writes += 1
            if writes == 1 { errno = EINTR; return -1 }
            return Darwin.write(descriptor, bytes, min(count, 11))
        }
        calls.synchronize = { descriptor in
            syncs += 1
            if syncs == 1 { errno = EINTR; return -1 }
            return Darwin.fsync(descriptor)
        }
        calls.close = { descriptor in closes += 1; return Darwin.close(descriptor) }
        try writer(calls).writeExistingPNG(at: key, data: artwork)
        try checkBytes(key, artwork)
        precondition(opens == 2 && truncates == 2 && writes > 2 && syncs == 2 && closes == 1)

        // A different opened inode of the SAME size must be rejected before
        // truncation. This models replacement between inspection and open.
        var mismatched = KeypadThemeWriteCalls()
        var mismatchCloses = 0
        mismatched.open = { _, flags in Darwin.open(outside, flags) }
        mismatched.truncate = { _, _ in preconditionFailure("Mismatched inode was truncated") }
        mismatched.close = { descriptor in mismatchCloses += 1; return Darwin.close(descriptor) }
        let mismatchError = failure { try writer(mismatched).writeExistingPNG(at: key, data: original) }
        guard let issue = mismatchError as? KeypadThemeError, case .changed = issue else {
            preconditionFailure("Opened-descriptor identity was not enforced")
        }
        precondition(mismatchCloses == 1)
        try checkBytes(key, artwork)
        try checkBytes(outside, outsideOriginal)

        var denied = KeypadThemeWriteCalls()
        denied.open = { _, _ in errno = EPERM; return -1 }
        let deniedError = failure { try writer(denied).writeExistingPNG(at: key, data: original) } as NSError
        precondition(deniedError.domain == NSPOSIXErrorDomain && deniedError.code == Int(EPERM))
        precondition(deniedError.localizedDescription.contains("open:") && deniedError.localizedDescription.contains(key))
        try checkBytes(key, artwork)
        var truncateFailure = KeypadThemeWriteCalls()
        truncateFailure.truncate = { _, _ in errno = EIO; return -1 }
        let truncateError = failure { try writer(truncateFailure).writeExistingPNG(at: key, data: original) } as NSError
        precondition(truncateError.code == Int(EIO) && truncateError.localizedDescription.contains("ftruncate:"))
        try checkBytes(key, artwork)

        var partial = KeypadThemeWriteCalls()
        var partialCalls = 0, partialCloses = 0
        partial.write = { descriptor, bytes, count in
            partialCalls += 1
            if partialCalls == 1 { return Darwin.write(descriptor, bytes, min(count, 7)) }
            errno = ENOSPC
            return -1
        }
        partial.close = { descriptor in partialCloses += 1; return Darwin.close(descriptor) }
        let partialError = failure { try writer(partial).writeExistingPNG(at: key, data: artwork) } as NSError
        precondition(partialError.code == Int(ENOSPC) && partialCloses == 1)
        try checkBytes(key, Data(artwork.prefix(7)))
        try filesystem.writeExistingPNG(at: key, data: artwork)

        var zero = KeypadThemeWriteCalls()
        zero.write = { _, _, _ in 0 }
        let zeroError = failure { try writer(zero).writeExistingPNG(at: key, data: artwork) } as NSError
        precondition(zeroError.code == Int(EIO), "A zero-byte write was mistaken for success")
        try checkBytes(key, Data())
        try filesystem.writeExistingPNG(at: key, data: artwork)
        var syncFailure = KeypadThemeWriteCalls()
        var syncFailureCloses = 0
        syncFailure.synchronize = { _ in errno = EIO; return -1 }
        syncFailure.close = { descriptor in syncFailureCloses += 1; return Darwin.close(descriptor) }
        let syncError = failure { try writer(syncFailure).writeExistingPNG(at: key, data: artwork) } as NSError
        precondition(syncError.code == Int(EIO) && syncError.localizedDescription.contains("fsync:") && syncFailureCloses == 1)
        var closeFailure = KeypadThemeWriteCalls()
        var failedCloses = 0
        closeFailure.close = { descriptor in
            failedCloses += 1
            precondition(Darwin.close(descriptor) == 0)
            errno = EINTR
            return -1
        }
        let closeError = failure { try writer(closeFailure).writeExistingPNG(at: key, data: artwork) } as NSError
        precondition(closeError.code == Int(EINTR) && closeError.localizedDescription.contains("close:") && failedCloses == 1)
        try checkBytes(key, artwork)

        if geteuid() != 0 {
            precondition(chmod(key, mode_t(0o444)) == 0)
            defer { _ = chmod(key, mode_t(0o600)) }
            let permission = failure { try filesystem.writeExistingPNG(at: key, data: original) } as NSError
            precondition(permission.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(permission.code))
            try checkBytes(key, artwork)
        }
        print("Real existing-PNG writes: no create, shorter replacement, inode checks, interrupted/short/zero writes, sync/close errors and unchanged failures passed")
    }

    private static func applyAndRestore(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        try populate(io, locale: "other", size: 96)
        // All existing native aliases are legitimate targets for digit 2.
        io.files[path(2, text: "ABC")] = try png(size: 64, red: 0.2, green: 0.1)
        io.files[path(2, text: "")] = try png(size: 64, red: 0.2, green: 0.1)
        io.files[path(0, text: "+")] = try png(size: 64, red: 0.2, green: 0.1)
        io.files[path(0, locale: "other", text: "+")] = try png(size: 96, red: 0.2, green: 0.1)
        io.files[directory + "/_small"] = Data()
        io.files[directory + "/_big"] = Data([1, 2])
        io.files[directory + "/unrelated.png"] = try png(size: 12, red: 0.4, green: 0.1)
        let originals = io.files
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        let snapshot = try store.inspect()
        precondition(snapshot.canApply && snapshot.targetCount == 24 && snapshot.setCount == 2)
        precondition(!snapshot.hasBackup)
        io.beforeWrite = {
            precondition(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Originals.plist").path),
                         "A system write occurred without a persisted backup")
        }
        let applied = try store.apply(digits: artwork)
        precondition(applied.fileCount == 24 && applied.directories == [directory])
        precondition(size(io.files[path(2)]!) == 64 && size(io.files[path(2, locale: "other")]!) == 96)
        precondition(io.files[path(2)] == io.files[path(2, text: "ABC")])
        precondition(io.files[path(2)] == io.files[path(2, text: "")])
        precondition(io.files[path(0)] == io.files[path(0, text: "+")])
        precondition(io.files[path(0, locale: "other")] == io.files[path(0, locale: "other", text: "+")])
        precondition(io.files[directory + "/_small"] == originals[directory + "/_small"])
        precondition(io.files[directory + "/_big"] == originals[directory + "/_big"])
        precondition(io.files[directory + "/unrelated.png"] == originals[directory + "/unrelated.png"])
        let afterApply = try store.inspect()
        precondition(afterApply.hasBackup)
        // Applying another theme must not replace the first originals.
        _ = try store.apply(digits: Array(artwork.reversed()))
        _ = try store.restore()
        precondition(io.files == originals)
        print("Native aliases, other locale, dimensions, durable originals and restore passed")
    }

    private static func blockedTargets(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        var snapshot = try store.inspect()
        precondition(!snapshot.canApply)
        _ = failure { _ = try store.apply(digits: artwork) }
        io.symlinks.insert(directory)
        snapshot = try store.inspect()
        precondition(!snapshot.canApply && snapshot.directories.isEmpty)
        precondition(snapshot.issues.contains { $0.contains("symbolicLink") })
        precondition(!snapshot.issues.contains { $0.contains("No native keypad PNGs were found.") },
                     "A rejected cache must not be described as absent")
        io.symlinks.removeAll()
        try populate(io)
        io.files.removeValue(forKey: path(9))
        snapshot = try store.inspect()
        precondition(!snapshot.canApply)
        _ = failure { _ = try store.apply(digits: artwork) }
        try populate(io)
        io.symlinks.insert(path(9))
        snapshot = try store.inspect()
        precondition(!snapshot.canApply)
        _ = failure { _ = try store.apply(digits: artwork) }
        io.symlinks.removeAll()
        _ = failure { _ = try store.apply(digits: Array(artwork.dropLast())) }
        _ = failure { _ = try store.apply(digits: Array(repeating: Data([1]), count: 10)) }
        precondition(io.writes.isEmpty && !store.hasBackup)
        print("Missing, incomplete, symlinked and invalid-input targets blocked before writes")
    }

    private static func partialWriteRecovery(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let originals = io.files
        io.failWrites = [2]
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        let error = failure { _ = try store.apply(digits: artwork) }
        guard let issue = error as? KeypadThemeError,
              case .transaction(let failedPath, _, let failures) = issue else {
            preconditionFailure("Expected transaction error")
        }
        precondition(failures.isEmpty && failedPath == io.writes[1])
        precondition(io.writes[2] == failedPath, "Failed/truncated file was omitted from rollback")
        precondition(io.files == originals)
        // A successful write followed by a bad readback must also roll back.
        io.writes = []; io.failWrites = []; io.corruptWrites = [2]
        _ = failure { _ = try store.apply(digits: artwork) }
        precondition(io.files == originals)
        print("Partial/truncated writes and readback mismatch roll back every attempted path")
    }

    private static func rollbackFailure(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let originals = io.files
        io.failWrites = [2, 3]
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        let error = failure { _ = try store.apply(digits: artwork) }
        guard let issue = error as? KeypadThemeError,
              case .transaction(let failedPath, _, let failures) = issue else {
            preconditionFailure("Expected transaction error")
        }
        precondition(failures.count == 1 && failures[0].contains(failedPath))
        precondition(store.hasBackup && io.files != originals)
        io.failWrites = []; io.writes = []
        _ = try store.restore()
        precondition(io.files == originals)
        print("Rollback failure identifies damaged path; durable backup repairs it later")
    }

    private static func restoreFailure(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        _ = try store.apply(digits: artwork)
        let beforeRestore = io.files
        io.writes = []; io.failWrites = [2]
        _ = failure { _ = try store.restore() }
        precondition(io.files == beforeRestore, "Failed restore did not roll back to pre-operation bytes")
        print("Failed restore returns to the immediately preceding artwork")
    }

    private static func corruptBackup(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        _ = try store.apply(digits: artwork)
        let manifest = backup.appendingPathComponent("Originals.plist")
        let originalManifest = try Data(contentsOf: manifest)
        var value = try PropertyListSerialization.propertyList(from: originalManifest, format: nil) as! [String: Any]
        var records = value["records"] as! [[String: Any]]
        records[0]["path"] = "/private/var/containers/Shared/SystemGroup/SharedDeviceConfiguration.plist"
        value["records"] = records
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).write(to: manifest)
        io.writes = []
        _ = failure { _ = try store.restore() }
        precondition(io.writes.isEmpty, "An unallowlisted backup path was written")
        try originalManifest.write(to: manifest)
        value = try PropertyListSerialization.propertyList(from: originalManifest, format: nil) as! [String: Any]
        records = value["records"] as! [[String: Any]]
        records[0]["sha256"] = String(repeating: "0", count: 64)
        value["records"] = records
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).write(to: manifest)
        _ = failure { _ = try store.restore() }
        precondition(io.writes.isEmpty)
        print("Unallowlisted and corrupted backup records rejected before restore")
    }

    private static func backupFailure(in backup: URL, artwork: [Data]) throws {
        try Data("not a directory".utf8).write(to: backup)
        let io = MemoryIO()
        try populate(io)
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        _ = failure { _ = try store.apply(digits: artwork) }
        precondition(io.writes.isEmpty)
        print("Backup storage failure prevents all system writes")
    }

    private static func noChangeFailure(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let originals = io.files
        io.failWithoutChanges = [1]
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        let error = failure { _ = try store.apply(digits: artwork) }
        guard let issue = error as? KeypadThemeError,
              case .transaction(_, _, let failures) = issue else { preconditionFailure("Expected transaction error") }
        precondition(failures.isEmpty && io.writes.count == 1 && io.files == originals,
                     "Unchanged failed write should verify original bytes without attempting another write")
        print("Write failures without truncation do not report false rollback failures")
    }

    private static func missingRestoreTargets(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let originals = io.files
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        _ = try store.apply(digits: artwork)
        io.files.removeValue(forKey: path(9))
        io.writes = []
        let report = try store.restore()
        precondition(report.fileCount == 9 && report.skippedPaths == [path(9)] && store.hasBackup)
        precondition(io.files[path(9)] == nil && !io.writes.contains(path(9)))
        precondition(io.files.allSatisfy { originals[$0.key] == $0.value })
        io.files.removeAll(); io.writes = []
        _ = failure { _ = try store.restore() }
        precondition(io.writes.isEmpty && store.hasBackup)
        print("Restore reports evicted targets, never recreates them, and keeps originals")
    }

    private static func orientation(in backup: URL, artwork: [Data]) throws {
        let io = MemoryIO()
        try populate(io)
        let dimension = 64
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                                bytesPerRow: dimension * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 40, y: 48, width: 24, height: 16))
        let bytes = NSMutableData()
        let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        var imported = artwork
        imported[0] = bytes as Data
        let store = KeypadThemeStore(io: io, backupDirectory: backup)
        _ = try store.apply(digits: imported)
        func pixels(_ png: Data) -> Data {
            let source = CGImageSourceCreateWithData(png as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let decoded = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                    bytesPerRow: 64 * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            decoded.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            return Data(bytes: decoded.data!, count: 64 * 64 * 4)
        }
        precondition(pixels(io.files[path(0)]!) == pixels(imported[0]), "Artwork was flipped or rotated")
        print("Asymmetric native-sized artwork preserves orientation and pixels")
    }
}

private final class MemoryIO: KeypadThemeIO {
    var files: [String: Data] = [:]
    var directories: Set<String> = []
    var symlinks: Set<String> = []
    var writes: [String] = []
    var failWrites: Set<Int> = []
    var failWithoutChanges: Set<Int> = []
    var corruptWrites: Set<Int> = []
    var beforeWrite: (() -> Void)?

    func prepareAccess() throws {}
    func node(at path: String) throws -> KeypadThemeNode? {
        if symlinks.contains(path) { return KeypadThemeNode(kind: .symbolicLink, size: 0) }
        if directories.contains(path) { return KeypadThemeNode(kind: .directory, size: 0) }
        return files[path].map { KeypadThemeNode(kind: .regularFile, size: $0.count) }
    }
    func children(of directory: String, limit: Int) throws -> [String] {
        let names = files.keys.filter { ($0 as NSString).deletingLastPathComponent == directory }
            .map { ($0 as NSString).lastPathComponent }
        guard names.count <= limit else { throw KeypadThemeError.limits }
        return names
    }
    func read(_ path: String, limit: Int) throws -> Data {
        guard let data = files[path], data.count <= limit else { throw KeypadThemeError.unavailable(path) }
        return data
    }
    func writeExisting(_ path: String, data: Data) throws {
        precondition(files[path] != nil, "Store tried to create a system file")
        beforeWrite?()
        writes.append(path)
        if failWithoutChanges.contains(writes.count) {
            throw NSError(domain: "SyntheticPermissionFailure", code: writes.count)
        }
        if failWrites.contains(writes.count) {
            files[path] = Data() // Simulate open(O_TRUNC) followed by a write error.
            throw NSError(domain: "SyntheticWriteFailure", code: writes.count)
        }
        files[path] = corruptWrites.contains(writes.count) ? Data([0, 1, 2]) : data
    }
}
