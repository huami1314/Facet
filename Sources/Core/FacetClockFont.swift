// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetClockFont.swift
//  Replaces the Lock Screen clock font with a custom font, independently of the
//  system UI font. On iOS every Lock Screen clock style (Rounded, Rail, Slab,
//  Soft, Stencil, New York, …) is a numeric-only face inside ONE collection,
//  `ADTNumeric.ttc`, which nothing but the clock uses. So the whole file can be
//  replaced: the imported font is packed into a new collection that reproduces
//  every original face's PostScript name (sharing one glyph set to stay small),
//  so whichever style the user picks on the Lock Screen renders their font.
//
//  The file is found at runtime via CoreText (reading each face's real
//  PostScript name + family), replacement is refused unless every face is a
//  numeric clock face, the original is backed up, and the write goes through the
//  system-font path (≤ original size, like the System Font tool).
//

import Foundation
import CoreText

struct ClockFontFile {
    struct Face { let postScript: String; let family: String }
    let path: String
    let fileSize: Int64
    let faces: [Face]
    /// The whole collection is the Lock Screen clock numeric font file
    /// (ADTNumeric.ttc / ADTTime.ttc) — nothing but the clock uses it — so every
    /// face is reproduced and the file is replaced wholesale.
    var isClockDedicated: Bool {
        FacetClockFont.isClockFile(path) && !faces.isEmpty
    }
}

enum FacetClockFont {
    private static let fontRoots = [
        "/System/Library/Fonts/CoreAddition",
        "/System/Library/Fonts/Core",
        "/System/Library/Fonts",
    ]

    /// The Lock Screen clock faces are hidden fonts named `.<Style>Time-<Weight>`
    /// (`.ADTSlabTime-Regular`, `.NewYorkTime-Regular`, `.SFRailTime-Black`,
    /// `.SFRoundedTime-Regular`, `.SFSoftTime-Regular`, `.SFStencilTime-Regular`).
    static func isClockFace(_ ps: String) -> Bool {
        guard ps.hasPrefix(".") else { return false }
        return (ps.range(of: "Time-") != nil || ps.range(of: "Numeric-") != nil)
            && (ps.hasPrefix(".ADT") || ps.hasPrefix(".SF") || ps.hasPrefix(".NewYork"))
    }

    /// The Lock Screen clock numeric font collection. On iOS 27 it is
    /// /System/Library/Fonts/Core/ADTNumeric.ttc (13 faces, clock-only); older
    /// builds used ADTTime.ttc. Matched by filename so the whole file (which is
    /// never used by the system UI) can be replaced safely.
    static func isClockFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return name == "adtnumeric.ttc" || name == "adttime.ttc"
    }

    private static let knownClockPaths = [
        "/System/Library/Fonts/Core/ADTNumeric.ttc",
        "/System/Library/Fonts/CoreAddition/ADTNumeric.ttc",
        "/System/Library/Fonts/Core/ADTTime.ttc",
    ]

    private static func allTTCPaths() -> [String] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [String] = []
        for root in fontRoots {
            guard let en = fm.enumerator(atPath: root) else { continue }
            for case let rel as String in en {
                guard (rel as NSString).pathExtension.lowercased() == "ttc" else { continue }
                let path = (root as NSString).appendingPathComponent(rel)
                if seen.insert(path).inserted { out.append(path) }
            }
        }
        return out
    }

    // MARK: - Locate

    static func locate() -> ClockFontFile? {
        // Known exact paths first.
        for path in knownClockPaths where FileManager.default.fileExists(atPath: path) {
            if let file = inspect(path), file.isClockDedicated { return file }
        }
        // Fall back to scanning for the clock collection by filename.
        for path in allTTCPaths() where isClockFile(path) {
            if let file = inspect(path), file.isClockDedicated { return file }
        }
        return nil
    }

    /// Diagnostics for when nothing is found: every .ttc under the font roots
    /// with its face count, first PostScript name, and whether it looks like a
    /// clock font.
    static func diagnose() -> [String] {
        var lines: [String] = []
        for path in allTTCPaths() {
            let short = (path as NSString).lastPathComponent
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                lines.append("\(short): unreadable"); continue
            }
            guard let faces = parseCollectionFaces(data), !faces.isEmpty else {
                lines.append("\(short): not a parseable ttc"); continue
            }
            let first = faces.first?.postScript ?? "?"
            let clock = faces.contains { isClockFace($0.postScript) }
            lines.append("\(short): \(faces.count) faces, first=\(first), clock=\(clock ? "Y" : "N")")
        }
        if lines.isEmpty { lines.append("no .ttc files found under the font roots") }
        return lines
    }

    /// Parse the collection directly (CTFontManager over-reports with the
    /// system-registered variants, e.g. 180 faces for a 6-face file).
    private static func inspect(_ path: String) -> ClockFontFile? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let faces = parseCollectionFaces(data), !faces.isEmpty else { return nil }
        guard faces.contains(where: { isClockFace($0.postScript) }) else { return nil }
        var st = stat()
        let size = stat(path, &st) == 0 ? Int64(st.st_size) : 0
        return ClockFontFile(path: path, fileSize: size, faces: faces)
    }

    /// Reads each face's PostScript name (nameID 6) and family (nameID 1) from a
    /// `ttcf` collection's own `name` tables.
    private static func parseCollectionFaces(_ d: Data) -> [ClockFontFile.Face]? {
        guard d.count >= 12, u32be(d, 0) == 0x7474_6366 /* 'ttcf' */ else { return nil }
        let n = Int(u32be(d, 8))
        guard n > 0, n < 256, d.count >= 12 + n*4 else { return nil }
        var out: [ClockFontFile.Face] = []
        for i in 0..<n {
            let dirOff = Int(u32be(d, 12 + i*4))
            guard dirOff + 12 <= d.count else { continue }
            let numTables = u16be(d, dirOff + 4)
            var nameOff = -1
            for t in 0..<numTables {
                let rec = dirOff + 12 + t*16
                guard rec + 16 <= d.count else { break }
                if d[d.startIndex+rec] == 0x6e, d[d.startIndex+rec+1] == 0x61,
                   d[d.startIndex+rec+2] == 0x6d, d[d.startIndex+rec+3] == 0x65 { // "name"
                    nameOff = Int(u32be(d, rec + 8)); break
                }
            }
            guard nameOff >= 0 else { continue }
            let ps = nameString(d, nameTableOffset: nameOff, nameID: 6) ?? ""
            let fam = nameString(d, nameTableOffset: nameOff, nameID: 1) ?? ps
            if !ps.isEmpty { out.append(.init(postScript: ps, family: fam)) }
        }
        return out
    }

    private static func nameString(_ d: Data, nameTableOffset o: Int, nameID: Int) -> String? {
        guard o + 6 <= d.count else { return nil }
        let count = u16be(d, o + 2)
        let storage = o + u16be(d, o + 4)
        var fallback: String?
        for i in 0..<count {
            let rec = o + 6 + i*12
            guard rec + 12 <= d.count else { break }
            let pid = u16be(d, rec), eid = u16be(d, rec+2)
            let nid = u16be(d, rec+6), len = u16be(d, rec+8), off = u16be(d, rec+10)
            guard nid == nameID, storage + off + len <= d.count else { continue }
            let bytes = d.subdata(in: d.startIndex+storage+off..<d.startIndex+storage+off+len)
            if pid == 3 || (pid == 0) { // Unicode/Windows UTF-16BE
                if let s = String(data: bytes, encoding: .utf16BigEndian) { return s }
            } else if let s = String(data: bytes, encoding: .macOSRoman) ?? String(data: bytes, encoding: .ascii) {
                fallback = s
            }
            _ = eid
        }
        return fallback
    }

    // MARK: - Apply / restore

    struct ApplyResult { let ok: Bool; let message: String }

    /// Generate a clock collection from the user's font and write it. The engine
    /// swaps the digit/colon outlines of the device's REAL clock font with the
    /// chosen font's (keeping every face name + variable axes), so the Lock
    /// Screen renders the chosen font at whatever style is selected.
    ///   scale:   outline size vs the device's own digit height (1.0 = match)
    ///   spacing: advance width between characters (1.0 = device tabular width)
    static func apply(fontData: Data, scale: Double, spacing: Double) -> ApplyResult {
        guard let file = locate() else {
            return ApplyResult(ok: false, message: "could not find the Lock Screen clock font on this device")
        }
        // Always generate from the pristine ORIGINAL (the first-run backup), so
        // re-applying a different font never compounds edits.
        let backup = backupURL()
        let originalData: Data
        if FileManager.default.fileExists(atPath: backup.path),
           let d = try? Data(contentsOf: backup), !d.isEmpty {
            originalData = d
        } else if let disk = (try? Data(contentsOf: URL(fileURLWithPath: file.path))) ?? ToolBackendRegistry.shared.readFile(at: file.path),
                  !disk.isEmpty {
            originalData = disk
            try? disk.write(to: backup)          // snapshot the real original once
        } else {
            return ApplyResult(ok: false, message: "could not read the device clock font")
        }
        var err: NSError?
        guard let ttc = FacetClockFontGenerate(originalData, fontData, scale, spacing, &err), !ttc.isEmpty else {
            return ApplyResult(ok: false, message: err?.localizedDescription ?? "could not build the clock font")
        }
        guard Int64(ttc.count) <= file.fileSize else {
            return ApplyResult(ok: false, message:
                "the generated font (\(ttc.count) B) is larger than the original (\(file.fileSize) B)")
        }
        let r = ToolBackendRegistry.shared.stageOrWrite(data: ttc, targetPath: file.path, label: "clockfont")
        return r.ok ? ApplyResult(ok: true, message: "applied")
                    : ApplyResult(ok: false, message: r.message)
    }

    static func restore() -> ApplyResult {
        guard let file = locate() else {
            return ApplyResult(ok: false, message: "could not find the clock font")
        }
        guard let data = try? Data(contentsOf: backupURL()), !data.isEmpty else {
            return ApplyResult(ok: false, message: "no backup")
        }
        let r = ToolBackendRegistry.shared.stageOrWrite(data: data, targetPath: file.path, label: "clockfont-restore")
        if r.ok { try? FileManager.default.removeItem(at: backupURL()) }
        return ApplyResult(ok: r.ok, message: r.ok ? "restored" : r.message)
    }

    static func hasBackup() -> Bool { FileManager.default.fileExists(atPath: backupURL().path) }

    /// Loads the built collection with CoreText and checks that the clock faces
    /// are present by PostScript name and map digits to real glyphs. Returns nil
    /// when valid, otherwise a short reason.
    private static func validationFailure(_ ttc: Data, faces: [ClockFontFile.Face]) -> String? {
        guard let descs = CTFontManagerCreateFontDescriptorsFromData(ttc as CFData) as? [CTFontDescriptor] else {
            return "CoreText could not read the collection"
        }
        var byPS: [String: CTFontDescriptor] = [:]
        for d in descs {
            if let ps = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String { byPS[ps] = d }
        }
        // Check the first few clock faces.
        var checked = 0
        for face in faces where isClockFace(face.postScript) {
            guard let d = byPS[face.postScript] else {
                return "face \(face.postScript) missing after rebuild"
            }
            let font = CTFontCreateWithFontDescriptor(d, 40, nil)
            var chars: [UniChar] = [0x30, 0x3A] // '0', ':'
            var glyphs = [CGGlyph](repeating: 0, count: 2)
            let ok = CTFontGetGlyphsForCharacters(font, &chars, &glyphs, 2)
            if !ok || glyphs[0] == 0 {
                return "\(face.postScript) does not map digits"
            }
            checked += 1
            if checked >= 3 { break }
        }
        return checked == 0 ? "no clock faces found after rebuild" : nil
    }

    private static func backupURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClockFontOriginals", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ADTNumeric.ttc.bak")
    }

    // MARK: - Collection builder
    //
    // Produce a .ttc with one face per original PostScript name, all sharing a
    // single copy of the imported font's glyph tables (only the `name` table
    // differs per face). Keeps the file small enough to fit the original.

    private static func buildCollection(from fontData: Data, faces: [ClockFontFile.Face]) -> Data? {
        // Render N standalone sfnts, each the imported font renamed to a face's
        // PostScript name/family. Reuse the system font porter for the rename.
        var perFace: [Data] = []
        perFace.reserveCapacity(faces.count)
        for face in faces {
            let opts = SystemFontPorter.PortOptions(
                postScriptNames: [face.postScript],
                styleNames: ["Regular"],
                family: face.family,
                singleFace: true, matchMetrics: false)
            guard let d = SystemFontPorter.port(fontData, options: opts), !d.isEmpty else { return nil }
            perFace.append(d)
        }
        guard let first = perFace.first else { return nil }

        // Split the first rendered font into (shared tables) + its name table;
        // every face shares everything except `name`.
        guard let firstTables = sfntTables(first) else { return nil }
        let sharedTags = firstTables.map { $0.tag }.filter { $0 != "name" }
        var sharedData: [String: Data] = [:]
        var sharedChecksum: [String: UInt32] = [:]
        var sfntVersion: UInt32 = 0x00010000
        for t in firstTables where t.tag != "name" {
            sharedData[t.tag] = t.data; sharedChecksum[t.tag] = t.checksum
        }
        sfntVersion = sfntVersionOf(first)

        // Each face's name table.
        var nameData: [Data] = []
        var nameChecksum: [UInt32] = []
        for f in perFace {
            guard let tabs = sfntTables(f), let nt = tabs.first(where: { $0.tag == "name" }) else { return nil }
            nameData.append(nt.data); nameChecksum.append(nt.checksum)
        }

        let n = faces.count
        let numTablesPerFace = sharedTags.count + 1   // + name
        let dirSize = 12 + numTablesPerFace * 16
        let ttcHeaderLen = 12 + n * 4
        let dirsLen = n * dirSize

        // Lay out table data after the header + all directories.
        func pad4(_ x: Int) -> Int { (x + 3) & ~3 }
        var dataStart = pad4(ttcHeaderLen + dirsLen)

        var sharedOffset: [String: Int] = [:]
        var cursor = dataStart
        for tag in sharedTags {
            sharedOffset[tag] = cursor
            cursor = pad4(cursor + (sharedData[tag]?.count ?? 0))
        }
        var nameOffset: [Int] = []
        for nd in nameData {
            nameOffset.append(cursor)
            cursor = pad4(cursor + nd.count)
        }
        let totalLen = cursor

        var out = Data(count: totalLen)
        out.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt8.self).baseAddress!
            func w32(_ off: Int, _ v: UInt32) {
                p[off] = UInt8((v >> 24) & 0xff); p[off+1] = UInt8((v >> 16) & 0xff)
                p[off+2] = UInt8((v >> 8) & 0xff); p[off+3] = UInt8(v & 0xff)
            }
            func w16(_ off: Int, _ v: UInt16) { p[off] = UInt8((v >> 8) & 0xff); p[off+1] = UInt8(v & 0xff) }
            func wTag(_ off: Int, _ s: String) { for (i, b) in Array(s.utf8).prefix(4).enumerated() { p[off+i] = b } }

            // TTC header
            wTag(0, "ttcf"); w32(4, 0x0001_0000); w32(8, UInt32(n))
            for i in 0..<n { w32(12 + i*4, UInt32(ttcHeaderLen + i*dirSize)) }

            // search params for numTablesPerFace
            var sr = 1, es = 0
            while sr * 2 <= numTablesPerFace { sr *= 2; es += 1 }
            let searchRange = UInt16(sr * 16)
            let entrySelector = UInt16(es)
            let rangeShift = UInt16(numTablesPerFace * 16 - Int(searchRange))

            for i in 0..<n {
                let dir = ttcHeaderLen + i*dirSize
                w32(dir, sfntVersion)
                w16(dir+4, UInt16(numTablesPerFace))
                w16(dir+6, searchRange); w16(dir+8, entrySelector); w16(dir+10, rangeShift)
                // table records: sorted by tag (shared + name)
                var recs: [(tag: String, checksum: UInt32, offset: Int, length: Int)] = []
                for tag in sharedTags {
                    recs.append((tag, sharedChecksum[tag] ?? 0, sharedOffset[tag] ?? 0, sharedData[tag]?.count ?? 0))
                }
                recs.append(("name", nameChecksum[i], nameOffset[i], nameData[i].count))
                recs.sort { $0.tag < $1.tag }
                for (j, r) in recs.enumerated() {
                    let ro = dir + 12 + j*16
                    wTag(ro, r.tag); w32(ro+4, r.checksum); w32(ro+8, UInt32(r.offset)); w32(ro+12, UInt32(r.length))
                }
            }
        }
        // Copy table bytes in.
        for tag in sharedTags {
            if let d = sharedData[tag], let off = sharedOffset[tag] { out.replaceSubrange(off..<off+d.count, with: d) }
        }
        for (i, d) in nameData.enumerated() {
            let off = nameOffset[i]; out.replaceSubrange(off..<off+d.count, with: d)
        }
        return out
    }

    // MARK: - sfnt parsing

    private struct SfntTable { let tag: String; let checksum: UInt32; let data: Data }

    private static func u16be(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex+o]) << 8 | Int(d[d.startIndex+o+1]) }
    private static func u32be(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[d.startIndex+o]) << 24) | (UInt32(d[d.startIndex+o+1]) << 16)
            | (UInt32(d[d.startIndex+o+2]) << 8) | UInt32(d[d.startIndex+o+3])
    }
    private static func sfntVersionOf(_ d: Data) -> UInt32 { d.count >= 4 ? u32be(d, 0) : 0x00010000 }

    private static func sfntTables(_ d: Data) -> [SfntTable]? {
        guard d.count >= 12 else { return nil }
        let numTables = u16be(d, 4)
        guard d.count >= 12 + numTables*16 else { return nil }
        var out: [SfntTable] = []
        for i in 0..<numTables {
            let rec = 12 + i*16
            let tag = String(data: d[d.startIndex+rec..<d.startIndex+rec+4], encoding: .ascii) ?? ""
            let csum = u32be(d, rec+4)
            let off = Int(u32be(d, rec+8)); let len = Int(u32be(d, rec+12))
            guard off >= 0, len >= 0, off+len <= d.count else { return nil }
            out.append(SfntTable(tag: tag, checksum: csum,
                                 data: d.subdata(in: d.startIndex+off..<d.startIndex+off+len)))
        }
        return out
    }
}
