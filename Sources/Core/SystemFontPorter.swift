// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemFontPorter.swift
//  Renames an arbitrary TTF/OTF/TTC so CoreText can use it as the system font.
//
//  CoreText resolves the system UI fonts by PostScript name (.SFUI-Regular,
//  .SFUI-Bold, ...) and looks for them in /System/Library/Fonts/Core/SFUI.ttf
//  (the registry baked into libGSFontCache). A raw third-party font dropped
//  over that file keeps its own names, so the lookup fails and the system
//  falls back. Rewriting the 'name' table in place fixes that without
//  changing the file size, which the sealed volume requires.
//

import Foundation

enum SystemFontPorter {
    static let postScriptNames = [
        ".SFUI-Regular", ".SFUI-Bold", ".SFUI-Italic", ".SFUI-BoldItalic",
        ".SFUI-Medium", ".SFUI-Semibold", ".SFUI-Heavy", ".SFUI-Light",
        ".SFUI-Thin", ".SFUI-UltraLight", ".SFUI-Black",
    ]
    static let styleNames = [
        "Regular", "Bold", "Italic", "BoldItalic",
        "Medium", "Semibold", "Heavy", "Light", "Thin", "UltraLight", "Black",
    ]
    static let family = ".SF UI"

    struct PortOptions {
        var postScriptNames: [String]
        var styleNames: [String]
        var family: String
        var singleFace: Bool
        var matchMetrics: Bool
        var fullName: String? = nil
        var namePrefix: String? = nil
    }

    /// Hidden families used by the system UI; a visible family name does not
    /// resolve the system font on iOS and makes UIKit lay out text with the
    /// wrong metrics.
    static func systemFamily(forPostScriptName postScript: String, fallback: String) -> String {
        if postScript.hasPrefix(".PingFangUITextSC-") { return ".PingFang UI SC" }
        if postScript.hasPrefix(".PingFangUITextTC-") { return ".PingFang UI TC" }
        if postScript.hasPrefix(".PingFangUITextHK-") { return ".PingFang UI HK" }
        if postScript.hasPrefix(".PingFangHK-") { return ".PingFang HK" }
        if postScript.hasPrefix(".PingFangTC-") { return ".PingFang TC" }
        if postScript.hasPrefix(".PingFangSC-") { return ".PingFang SC" }
        if postScript.hasPrefix(".SFUIMono-") { return ".SF UI Mono" }
        if postScript.hasPrefix(".SFUI-") { return ".SF UI" }
        return fallback
    }

    static func postScriptNames(base: String) -> [String] {
        ["Regular", "Bold", "Italic", "BoldItalic", "Medium", "Semibold", "Heavy", "Light", "Thin", "UltraLight", "Black"]
            .map { base + "-" + $0 }
    }

    final class ByteReader {
        let data: Data
        var offset: Int
        init(data: Data, offset: Int) {
            self.data = data
            self.offset = offset
        }
        // Font files are untrusted remote input. Out-of-range reads return 0
        // (the same as a zeroed field) instead of trapping the process.
        func u8() -> Int {
            guard offset >= 0, offset < data.count else {
                if offset >= 0 { offset += 1 }
                return 0
            }
            defer { offset += 1 }
            return Int(data[data.startIndex + offset])
        }
        func u16() -> Int { (u8() << 8) | u8() }
        func u32() -> Int { ((u8() << 24) | (u8() << 16) | (u8() << 8) | u8()) }
    }

    static func u16(_ data: inout Data, _ offset: Int, _ value: Int) {
        let i = data.startIndex + offset
        data[i] = UInt8((value >> 8) & 0xff)
        data[i + 1] = UInt8(value & 0xff)
    }

    static func u32(_ data: inout Data, _ offset: Int, _ value: Int) {
        let i = data.startIndex + offset
        data[i] = UInt8((value >> 24) & 0xff)
        data[i + 1] = UInt8((value >> 16) & 0xff)
        data[i + 2] = UInt8((value >> 8) & 0xff)
        data[i + 3] = UInt8(value & 0xff)
    }

    static func tag(_ data: Data, _ offset: Int) -> String {
        guard offset >= 0, offset <= data.count - 4 else { return "" }
        return String(data: data[data.startIndex + offset..<data.startIndex + offset + 4], encoding: .ascii) ?? ""
    }

    private static func facePostScriptName(_ data: Data, sfntOffset: Int) -> String? {
        guard let name = tableRecord(data, sfntOffset: sfntOffset, "name"), name.length >= 6 else { return nil }
        let count = read16(data, name.offset + 2)
        let stringOffset = read16(data, name.offset + 4)
        var fallback: String?
        for i in 0..<count {
            let rec = name.offset + 6 + i * 12
            guard rec + 12 <= name.offset + name.length else { break }
            let platform = read16(data, rec)
            let nameID = read16(data, rec + 6)
            guard nameID == 6 else { continue }
            let length = read16(data, rec + 8)
            let offset = read16(data, rec + 10)
            let start = name.offset + stringOffset + offset
            guard start + length <= name.offset + name.length else { continue }
            let raw = data.subdata(in: start..<(start + length))
            let value: String?
            switch platform {
            case 3: value = String(data: raw, encoding: .utf16BigEndian)
            case 0: value = String(data: raw, encoding: .utf8)
            default: value = nil
            }
            if let value, !value.isEmpty {
                if platform == 3 { return value }
                fallback = value
            }
        }
        return fallback
    }

    /// Prefer the Simplified Chinese Regular face in a collection (for
    /// example a full PingFang.ttc whose first face is HK). Falls back to the
    /// first face when there is no SC marker.
    static func preferredChineseFaceIndex(_ data: Data) -> Int {
        let count = faceCount(data)
        guard count > 1, count < 256 else { return 0 }
        var best = 0
        var bestScore = -1
        for i in 0..<count {
            let offset = ByteReader(data: data, offset: 12 + i * 4).u32()
            let ps = facePostScriptName(data, sfntOffset: offset) ?? ""
            let upper = ps.uppercased()
            var score = 0
            if upper.contains("SC") { score += 4 }
            if upper.contains("REGULAR") { score += 2 }
            if !upper.hasPrefix(".") { score += 1 }
            if score > bestScore { bestScore = score; best = i }
        }
        return best
    }

    /// Whether a single-font sfnt contains a table with the given tag.
    static func hasTable(_ data: Data, _ wanted: String) -> Bool {
        tableRecord(data, sfntOffset: 0, wanted) != nil
    }

    private static func tableMap(_ data: Data) -> [String: Data]? {
        let numTables = read16(data, 4)
        guard numTables > 0, numTables < 128 else { return nil }
        var result: [String: Data] = [:]
        for i in 0..<numTables {
            let rec = 12 + i * 16
            guard rec + 16 <= data.count else { return nil }
            let t = tag(data, rec)
            let off = ByteReader(data: data, offset: rec + 8).u32()
            let len = ByteReader(data: data, offset: rec + 12).u32()
            guard off >= 0, len >= 0, off + len <= data.count else { return nil }
            result[t] = data.subdata(in: off..<(off + len))
        }
        return result
    }

    /// Rebuilds a single sfnt from a tag-to-data map. A new head table is
    /// checksum-adjusted so the merged font is valid even though most of it
    /// came from a different font.
    private static func rebuildFont(_ sample: Data, tables: [String: Data]) -> Data? {
        let count = tables.count
        guard count > 0, count < 128, sample.count >= 12 else { return nil }
        var finalTables = tables
        if var head = finalTables["head"], head.count >= 12 {
            for i in 8..<12 { head[i] = 0 }
            finalTables["head"] = head
        }
        let sorted = finalTables.sorted { $0.key < $1.key }
        var entrySelector = 0
        var power = 1
        while power * 2 <= count { power *= 2; entrySelector += 1 }
        let searchRange = power * 16
        let rangeShift = count * 16 - searchRange
        var out = Data(count: 12 + count * 16)
        out.replaceSubrange(0..<4, with: sample.prefix(4))
        u16(&out, 4, count)
        u16(&out, 6, searchRange)
        u16(&out, 8, entrySelector)
        u16(&out, 10, rangeShift)
        var headOffset = 0
        var cursor = 12 + count * 16
        for (i, entry) in sorted.enumerated() {
            let rec = 12 + i * 16
            out.replaceSubrange(rec..<rec + 4, with: Data(entry.key.utf8))
            u32(&out, rec + 4, Int(tableChecksum(entry.value)))
            let aligned = (cursor + 3) & ~3
            if aligned > out.count { out.append(Data(repeating: 0, count: aligned - out.count)) }
            u32(&out, rec + 8, aligned)
            u32(&out, rec + 12, entry.value.count)
            if entry.key == "head" { headOffset = aligned }
            out.append(entry.value)
            cursor = aligned + entry.value.count
        }
        let padded = (cursor + 3) & ~3
        if padded > out.count { out.append(Data(repeating: 0, count: padded - out.count)) }
        if headOffset > 0, headOffset + 12 <= out.count {
            let total = tableChecksum(out)
            let adjustment = 0xB1B0AFBA &- total
            u32(&out, headOffset + 8, Int(adjustment))
        }
        return out
    }

    /// Lara-style system font patch: keep the original system font as the
    /// skeleton (its name table and variable-font instances, so every weight
    /// still resolves) and inject the imported glyphs and metrics. The
    /// imported face is first uniformly scaled to the cached line box.
    static func laraPort(source: Data, template: Data, targetUPM: Int,
                         cachedAscent: Double, cachedDescent: Double) -> Data? {
        guard tag(template, 0) != "ttcf",
              hasTable(template, "fvar"),
              var face = extractFace(source, index: 0) else { return nil }
        _ = ensureMetricsCoverGlyphs(&face)
        guard fitToCachedLineBox(&face, targetUPM: targetUPM, cachedAscent: cachedAscent,
                                 cachedDescent: cachedDescent, cjkOnly: false) != nil else { return nil }
        guard let sourceTables = tableMap(face), var result = tableMap(template),
              let fvar = result["fvar"], fvar.count > 0 else { return nil }
        let copied = ["glyf", "loca", "hmtx", "head", "hhea", "OS/2", "post", "cmap", "maxp",
                      "prep", "fpgm", "cvt ", "gasp", "VDMX", "LTSH", "hdmx",
                      "GPOS", "GSUB", "GDEF"]
        for key in copied {
            if let data = sourceTables[key] { result[key] = data }
            else { result.removeValue(forKey: key) }
        }
        // The original variable tables describe the original glyphs. Keep the
        // target fvar/name/STAT/avar/trak so all system instances resolve.
        for key in ["gvar", "HVAR", "MVAR", "VVAR", "MERG"] {
            result.removeValue(forKey: key)
        }
        return rebuildFont(template, tables: result)
    }

    /// Returns the ported font, or nil when the file cannot be rewritten
    /// without growing (which the sealed system volume forbids).
    static func port(_ original: Data, options: PortOptions, reference: Data? = nil) -> Data? {
        var data = original
        guard data.count >= 12 else { return nil }
        let systemMetrics = options.matchMetrics ? reference.flatMap { verticalMetrics($0) } : nil
        let magic = tag(data, 0)
        let bytes = [UInt8](data.prefix(4))
        let isTrueType = bytes[0] == 0 && bytes[2] == 0 && bytes[3] == 0 && (bytes[1] == 0 || bytes[1] == 1 || bytes[1] == 2)
        if magic == "ttcf" {
            let count = faceCount(data)
            guard count > 0, count < 256 else { return nil }
            if options.singleFace {
                guard let face = extractFace(data, index: 0) else { return nil }
                data = face
                let name = options.postScriptNames.first ?? ".SFUI-Regular"
                let style = options.styleNames.first ?? "Regular"
                guard portFace(&data, sfntOffset: 0, postScript: name, style: style,
                               family: systemFamily(forPostScriptName: name, fallback: options.family),
                               fullName: options.fullName, namePrefix: options.namePrefix) else { return nil }
                if let systemMetrics { _ = matchSystemMetrics(&data, system: systemMetrics) }
                _ = ensureMetricsCoverGlyphs(&data)
                return data
            }
            for face in 0..<count {
                let faceOffset = ByteReader(data: data, offset: 12 + face * 4).u32()
                let nameIndex = min(face, options.postScriptNames.count - 1)
                let name = options.postScriptNames[nameIndex]
                let style = options.styleNames[min(face, options.styleNames.count - 1)]
                guard portFace(&data, sfntOffset: faceOffset, postScript: name, style: style,
                               family: systemFamily(forPostScriptName: name, fallback: options.family),
                               fullName: options.fullName, namePrefix: options.namePrefix) else { return nil }
                if let systemMetrics { _ = matchSystemMetrics(&data, sfntOffset: faceOffset, system: systemMetrics) }
                _ = ensureMetricsCoverGlyphs(&data, sfntOffset: faceOffset)
            }
            return data
        }
        guard isTrueType || magic == "OTTO" || magic == "true" || magic == "typ1" else { return nil }
        let name = options.postScriptNames.first ?? ".SFUI-Regular"
        let style = options.styleNames.first ?? "Regular"
        guard portFace(&data, sfntOffset: 0, postScript: name, style: style,
                       family: systemFamily(forPostScriptName: name, fallback: options.family),
                       fullName: options.fullName, namePrefix: options.namePrefix) else { return nil }
        if let systemMetrics { _ = matchSystemMetrics(&data, system: systemMetrics) }
        _ = ensureMetricsCoverGlyphs(&data)
        return data
    }

    static func portToSystemUI(_ original: Data, matching systemFont: Data? = nil,
                               postScriptBase: String = ".SFUI", family: String = ".SF UI",
                               styleNames styles: [String]? = nil) -> Data? {
        let styles = styles ?? SystemFontPorter.styleNames
        return port(original, options: PortOptions(
            postScriptNames: styles.map { postScriptBase + "-" + $0 },
            styleNames: styles, family: family, singleFace: false, matchMetrics: false), reference: systemFont)
    }

    static func firstFaceOffset(_ data: Data) -> Int {
        tag(data, 0) == "ttcf" ? ByteReader(data: data, offset: 12).u32() : 0
    }

    static func faceCount(_ data: Data) -> Int {
        guard tag(data, 0) == "ttcf" else { return 1 }
        return ByteReader(data: data, offset: 8).u32()
    }

    /// Copies one face out of a TrueType collection into a standalone font.
    /// The system SFUI loader expects a single-font file; handing it a TTC
    /// makes CoreText read advances/faces inconsistently on iOS 27.
    static func extractFace(_ data: Data, index: Int) -> Data? {
        guard tag(data, 0) == "ttcf" else { return index == 0 ? data : nil }
        let count = faceCount(data)
        guard index >= 0, index < count, count < 256 else { return nil }
        let faceOffset = ByteReader(data: data, offset: 12 + index * 4).u32()
        guard faceOffset + 12 <= data.count else { return nil }
        let numTables = ByteReader(data: data, offset: faceOffset + 4).u16()
        guard numTables > 0, numTables < 64 else { return nil }
        var records: [(tag: Data, checksum: Data, offset: Int, length: Int)] = []
        for i in 0..<numTables {
            let rec = faceOffset + 12 + i * 16
            guard rec + 16 <= data.count else { return nil }
            let tagData = data[data.startIndex + rec..<data.startIndex + rec + 4]
            let checksum = data[data.startIndex + rec + 4..<data.startIndex + rec + 8]
            let off = ByteReader(data: data, offset: rec + 8).u32()
            let len = ByteReader(data: data, offset: rec + 12).u32()
            guard off >= 0, len >= 0, off + len <= data.count else { return nil }
            records.append((tagData, checksum, off, len))
        }
        var out = Data()
        out.append(data[data.startIndex + faceOffset..<data.startIndex + faceOffset + 12])
        var offset = 12 + numTables * 16
        offset = (offset + 3) & ~3
        var body = Data()
        for rec in records {
            var newOffset = offset + body.count
            newOffset = (newOffset + 3) & ~3
            if newOffset != offset + body.count {
                body.append(Data(repeating: 0, count: newOffset - (offset + body.count)))
            }
            out.append(rec.tag)
            out.append(rec.checksum)
            out.append(contentsOf: [UInt8((newOffset >> 24) & 0xff), UInt8((newOffset >> 16) & 0xff),
                                    UInt8((newOffset >> 8) & 0xff), UInt8(newOffset & 0xff)])
            out.append(contentsOf: [UInt8((rec.length >> 24) & 0xff), UInt8((rec.length >> 16) & 0xff),
                                    UInt8((rec.length >> 8) & 0xff), UInt8(rec.length & 0xff)])
            body.append(data[data.startIndex + rec.offset..<data.startIndex + rec.offset + rec.length])
            if rec.length % 4 != 0 { body.append(Data(repeating: 0, count: 4 - rec.length % 4)) }
        }
        out.append(body)
        return out
    }

    private static func portFace(_ data: inout Data, sfntOffset: Int, postScript: String, style: String,
                                 family: String, fullName: String?, namePrefix: String?) -> Bool {
        var r = ByteReader(data: data, offset: sfntOffset + 4)
        let numTables = r.u16()
        guard numTables > 0, numTables < 64 else { return false }
        var nameRecord = -1
        for i in 0..<numTables {
            let rec = sfntOffset + 12 + i * 16
            if tag(data, rec) == "name" { nameRecord = rec; break }
        }
        guard nameRecord >= 0 else { return false }
        let tableOffset = ByteReader(data: data, offset: nameRecord + 8).u32()
        let tableLength = ByteReader(data: data, offset: nameRecord + 12).u32()
        guard tableOffset > 0, tableOffset + tableLength <= data.count else { return false }

        func build(compact: Bool) -> (bytes: Data, length: Int)? {
            let full = fullName ?? (family + " " + style)
            var defs: [(id: Int, text: String)] = [
                (1, family), (2, style), (3, postScript + "; Facet"), (4, full),
                (5, "Version 1.0"), (6, postScript), (16, family), (17, style),
            ]
            if let namePrefix, !namePrefix.isEmpty { defs.append((25, namePrefix)) }
            if !compact {
                defs.append((0, "Copyright Facet font port"))
                defs.sort { $0.id < $1.id }
            } else {
                defs = defs.filter { [1, 2, 4, 6, 25].contains($0.id) }
            }
            struct Rec { let platform: Int; let encoding: Int; let lang: Int; let id: Int; let text: String }
            var recs: [Rec] = []
            for platform in [0, 3] {
                let encoding = platform == 0 ? 3 : 1
                let lang = platform == 0 ? 0 : 0x409
                for d in defs { recs.append(Rec(platform: platform, encoding: encoding, lang: lang, id: d.id, text: d.text)) }
            }
            var strings = Data()
            var table = Data()
            let count = UInt16(recs.count)
            let stringOffset = 6 + recs.count * 12
            table.append(contentsOf: [0, 0])
            table.append(contentsOf: [UInt8(count >> 8), UInt8(count & 0xff)])
            table.append(contentsOf: [UInt8(stringOffset >> 8), UInt8(stringOffset & 0xff)])
            for rec in recs {
                let encoded = rec.text.data(using: .utf16BigEndian) ?? Data()
                table.append(contentsOf: [UInt8(rec.platform >> 8), UInt8(rec.platform & 0xff)])
                table.append(contentsOf: [UInt8(rec.encoding >> 8), UInt8(rec.encoding & 0xff)])
                table.append(contentsOf: [UInt8(rec.lang >> 8), UInt8(rec.lang & 0xff)])
                table.append(contentsOf: [UInt8(rec.id >> 8), UInt8(rec.id & 0xff)])
                table.append(contentsOf: [UInt8(encoded.count >> 8), UInt8(encoded.count & 0xff)])
                table.append(contentsOf: [UInt8(strings.count >> 8), UInt8(strings.count & 0xff)])
                strings.append(encoded)
            }
            table.append(strings)
            return (table, table.count)
        }

        guard let built = (build(compact: false) ?? build(compact: true)) else { return false }
        if built.length <= tableLength {
            return write(built.bytes, into: &data, at: tableOffset, oldLength: tableLength, record: nameRecord)
        }
        // The imported file may have been shrunk by an older build. Append the
        // full name table at EOF and point the directory entry at it; the
        // sealed target has room because the replacement is smaller than the
        // system file (checked by the caller).
        let aligned = (data.count + 3) & ~3
        if aligned > data.count { data.append(Data(repeating: 0, count: aligned - data.count)) }
        let newOffset = data.count
        data.append(built.bytes)
        u32(&data, nameRecord + 8, newOffset)
        u32(&data, nameRecord + 12, built.length)
        return true
    }

    private static func write(_ table: Data, into data: inout Data, at offset: Int, oldLength: Int, record: Int) -> Bool {
        let start = data.startIndex
        data.replaceSubrange(start + offset..<start + offset + table.count, with: table)
        if table.count < oldLength {
            data.replaceSubrange(start + offset + table.count..<start + offset + oldLength,
                                 with: Data(repeating: 0, count: oldLength - table.count))
        }
        // Directory entry: checksum left as-is (CoreText does not validate
        // it); length shrinks to the new table.
        u32(&data, record + 12, table.count)
        return true
    }

    // MARK: - PingFangUI collection (232 faces, shared tables)

    struct NameRecordSpec {
        let platformID: Int
        let encodingID: Int
        let langID: Int
        let nameID: Int
        let value: String
    }

    static func loadPingFangNameSets(_ url: URL? = nil) -> [[NameRecordSpec]]? {
        guard let url = url ?? Bundle.main.url(forResource: "PingFangUI-names", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [[[String: Any]]] else { return nil }
        return raw.map { set in
            set.compactMap { rec in
                guard let nameID = rec["nameID"] as? Int,
                      let platform = rec["platformID"] as? Int,
                      let encoding = rec["platEncID"] as? Int,
                      let lang = rec["langID"] as? Int,
                      let value = rec["value"] as? String else { return nil }
                return NameRecordSpec(platformID: platform, encodingID: encoding, langID: lang,
                                      nameID: nameID, value: value)
            }
        }
    }

    private static func makeNameTable(_ records: [NameRecordSpec]) -> Data {
        let sorted = records.sorted {
            if $0.platformID != $1.platformID { return $0.platformID < $1.platformID }
            if $0.encodingID != $1.encodingID { return $0.encodingID < $1.encodingID }
            if $0.langID != $1.langID { return $0.langID < $1.langID }
            return $0.nameID < $1.nameID
        }
        var strings = Data()
        var table = Data()
        let count = UInt16(sorted.count)
        let stringOffset = 6 + sorted.count * 12
        table.append(contentsOf: [0, 0])
        table.append(contentsOf: [UInt8(count >> 8), UInt8(count & 0xff)])
        table.append(contentsOf: [UInt8((stringOffset >> 8) & 0xff), UInt8(stringOffset & 0xff)])
        for rec in sorted {
            let encoded = rec.value.data(using: .utf16BigEndian) ?? Data()
            table.append(contentsOf: [UInt8(rec.platformID >> 8), UInt8(rec.platformID & 0xff)])
            table.append(contentsOf: [UInt8(rec.encodingID >> 8), UInt8(rec.encodingID & 0xff)])
            table.append(contentsOf: [UInt8(rec.langID >> 8), UInt8(rec.langID & 0xff)])
            table.append(contentsOf: [UInt8(rec.nameID >> 8), UInt8(rec.nameID & 0xff)])
            table.append(contentsOf: [UInt8(encoded.count >> 8), UInt8(encoded.count & 0xff)])
            table.append(contentsOf: [UInt8(strings.count >> 8), UInt8(strings.count & 0xff)])
            strings.append(encoded)
        }
        table.append(strings)
        return table
    }

    static func tableChecksum(_ data: Data) -> UInt32 {
        let bytes = [UInt8](data)
        var sum: UInt32 = 0
        var i = 0
        while i < bytes.count {
            var word: UInt32 = 0
            for j in 0..<4 { word = (word << 8) | (i + j < bytes.count ? UInt32(bytes[i + j]) : 0) }
            sum = sum &+ word
            i += 4
        }
        return sum
    }

    /// Build the PingFangUI.ttc replacement the same way the community
    /// PingFangUI_TTCMaker does: every one of the 232 system face names gets
    /// its own name table while all of them share the base font's glyph and
    /// metric tables. A hand-made 6-face collection left UIKit without the
    /// Display/Watch/TC/HK faces it asks for, which collapsed Chinese labels.
    static func pingFangCollection(from original: Data, namesURL: URL? = nil,
                                   advanceScale: Double = 1.0,
                                   reflowBox: (ascent: Double, descent: Double)? = nil,
                                   fitTarget: (upm: Int, ascent: Double, descent: Double)? = nil,
                                   sourceFaceIndex: Int? = nil) -> Data? {
        guard let names = loadPingFangNameSets(namesURL), !names.isEmpty else { return nil }
        guard var face = extractFace(original, index: sourceFaceIndex ?? preferredChineseFaceIndex(original)) else { return nil }
        _ = ensureMetricsCoverGlyphs(&face)
        if let fitTarget {
            guard fitToCachedLineBox(&face, targetUPM: fitTarget.upm, cachedAscent: fitTarget.ascent,
                                     cachedDescent: fitTarget.descent, cjkOnly: false) != nil else { return nil }
        } else if advanceScale != 1.0 {
            _ = scaleAdvances(&face, factor: advanceScale)
        }
        let numTables = ByteReader(data: face, offset: 4).u16()
        guard numTables > 0, numTables < 64 else { return nil }
        struct Table { let tag: String; let tagData: Data; let checksum: UInt32; let bytes: Data }
        var tables: [Table] = []
        for i in 0..<numTables {
            let rec = 12 + i * 16
            guard rec + 16 <= face.count else { return nil }
            let tag = tag(face, rec)
            let off = ByteReader(data: face, offset: rec + 8).u32()
            let len = ByteReader(data: face, offset: rec + 12).u32()
            guard off + len <= face.count else { return nil }
            if tag == "name" { continue }
            let bytes = face[face.startIndex + off..<face.startIndex + off + len]
            tables.append(Table(tag: tag, tagData: Data(tag.utf8), checksum: tableChecksum(bytes), bytes: Data(bytes)))
        }
        tables.sort { $0.tag < $1.tag }
        let nameTables = names.map { makeNameTable($0) }
        let faceCount = names.count
        let headerLen = 12 + 4 * faceCount
        let dirsStart = (headerLen + 3) & ~3
        let faceTableCount = tables.count + 1
        let dirSize = 12 + 16 * faceTableCount
        let dataStart = (dirsStart + faceCount * dirSize + 3) & ~3
        var cursor = dataStart
        var tableOffsets: [Int] = []
        for t in tables { cursor = (cursor + 3) & ~3; tableOffsets.append(cursor); cursor += t.bytes.count }
        var nameOffsets: [Int] = []
        for nt in nameTables { cursor = (cursor + 3) & ~3; nameOffsets.append(cursor); cursor += nt.count }
        var out = Data(count: cursor)
        out.replaceSubrange(0..<4, with: Data("ttcf".utf8))
        u32(&out, 4, 0x00010000)
        u32(&out, 8, faceCount)
        for i in 0..<faceCount { u32(&out, 12 + i * 4, dirsStart + i * dirSize) }
        let baseHeader = face.subdata(in: 0..<12)
        for i in 0..<faceCount {
            let dirOff = dirsStart + i * dirSize
            out.replaceSubrange(dirOff..<dirOff + 12, with: baseHeader)
            u16(&out, dirOff + 4, faceTableCount)
            var recs: [(tagData: Data, checksum: UInt32, offset: Int, length: Int)] = tables.enumerated().map {
                ($0.element.tagData, $0.element.checksum, tableOffsets[$0.offset], $0.element.bytes.count)
            }
            recs.append((Data("name".utf8), tableChecksum(nameTables[i]), nameOffsets[i], nameTables[i].count))
            recs.sort { String(data: $0.tagData, encoding: .ascii) ?? "" < String(data: $1.tagData, encoding: .ascii) ?? "" }
            for (j, r) in recs.enumerated() {
                let rec = dirOff + 12 + j * 16
                out.replaceSubrange(rec..<rec + 4, with: r.tagData)
                u32(&out, rec + 4, Int(r.checksum))
                u32(&out, rec + 8, r.offset)
                u32(&out, rec + 12, r.length)
            }
        }
        for (i, t) in tables.enumerated() {
            out.replaceSubrange(tableOffsets[i]..<tableOffsets[i] + t.bytes.count, with: t.bytes)
        }
        for (i, nt) in nameTables.enumerated() {
            out.replaceSubrange(nameOffsets[i]..<nameOffsets[i] + nt.count, with: nt)
        }
        return out
    }

    // MARK: - Metrics

    struct VerticalMetrics {
        var unitsPerEm: Int
        var ascent: Int      // hhea ascender
        var descent: Int     // hhea descender (negative)
        var lineGap: Int
        var typoAscent: Int
        var typoDescent: Int
        var typoLineGap: Int
        var winAscent: Int
        var winDescent: Int
    }

    private static func tableRecord(_ data: Data, sfntOffset: Int, _ wanted: String) -> (offset: Int, length: Int)? {
        guard sfntOffset >= 0, sfntOffset + 12 <= data.count else { return nil }
        let r = ByteReader(data: data, offset: sfntOffset + 4)
        let numTables = r.u16()
        guard numTables > 0, numTables < 64 else { return nil }
        for i in 0..<numTables {
            let rec = sfntOffset + 12 + i * 16
            guard rec + 16 <= data.count else { return nil }
            if tag(data, rec) == wanted {
                let off = ByteReader(data: data, offset: rec + 8).u32()
                let len = ByteReader(data: data, offset: rec + 12).u32()
                // Callers slice tables directly; never hand back a range that
                // lies outside the file.
                guard off >= 0, len >= 0, off <= data.count, len <= data.count - off else { return nil }
                return (off, len)
            }
        }
        return nil
    }

    static func verticalMetrics(_ data: Data, sfntOffset: Int = 0) -> VerticalMetrics? {
        guard let head = tableRecord(data, sfntOffset: sfntOffset, "head"),
              let hhea = tableRecord(data, sfntOffset: sfntOffset, "hhea") else { return nil }
        let units = ByteReader(data: data, offset: head.offset + 18).u16()
        let hr = ByteReader(data: data, offset: hhea.offset + 4)
        let ascent = hr.u16(), descent = hr.u16(), gap = hr.u16()
        func signed(_ v: Int) -> Int { v >= 0x8000 ? v - 0x10000 : v }
        var m = VerticalMetrics(unitsPerEm: units, ascent: signed(ascent), descent: signed(descent), lineGap: signed(gap),
                                typoAscent: signed(ascent), typoDescent: signed(descent), typoLineGap: signed(gap),
                                winAscent: ascent, winDescent: abs(descent))
        if let os2 = tableRecord(data, sfntOffset: sfntOffset, "OS/2"), os2.length >= 78 {
            let r = ByteReader(data: data, offset: os2.offset + 68)
            m.typoAscent = signed(r.u16())
            m.typoDescent = signed(r.u16())
            m.typoLineGap = signed(r.u16())
            m.winAscent = r.u16()
            m.winDescent = r.u16()
        }
        return m
    }

    /// Rescales a font's vertical metrics (hhea and OS/2) to the system font's
    /// proportions so line heights and baselines stay where SF puts them.
    static func matchSystemMetrics(_ data: inout Data, sfntOffset: Int = 0, system: VerticalMetrics) -> Bool {
        guard let mine = verticalMetrics(data, sfntOffset: sfntOffset), mine.unitsPerEm > 0,
              let hhea = tableRecord(data, sfntOffset: sfntOffset, "hhea") else { return false }
        let scale = Double(mine.unitsPerEm) / Double(system.unitsPerEm)
        func scaled(_ v: Int) -> Int { Int((Double(v) * scale).rounded()) }
        let ascent = scaled(system.ascent), descent = scaled(system.descent), gap = scaled(system.lineGap)
        func put16(_ value: Int, _ at: Int) { u16(&data, at, value & 0xffff) }
        put16(ascent, hhea.offset + 4)
        put16(descent, hhea.offset + 6)
        put16(gap, hhea.offset + 8)
        if let os2 = tableRecord(data, sfntOffset: sfntOffset, "OS/2"), os2.length >= 78 {
            put16(scaled(system.typoAscent), os2.offset + 68)
            put16(scaled(system.typoDescent), os2.offset + 70)
            put16(scaled(system.typoLineGap), os2.offset + 72)
            put16(scaled(system.winAscent), os2.offset + 74)
            put16(scaled(system.winDescent), os2.offset + 76)
        }
        return true
    }

    /// A previous build overwrote the vertical metrics of the imported font
    /// with SF's (much tighter) values. Restore at least the glyph bounding
    /// box so ascenders/pinyin annotations are not clipped.
    static func ensureMetricsCoverGlyphs(_ data: inout Data, sfntOffset: Int = 0) -> Bool {
        guard let head = tableRecord(data, sfntOffset: sfntOffset, "head"),
              let hhea = tableRecord(data, sfntOffset: sfntOffset, "hhea") else { return false }
        func s16(_ at: Int) -> Int {
            let v = ByteReader(data: data, offset: at).u16()
            return v >= 0x8000 ? v - 0x10000 : v
        }
        let yMin = s16(head.offset + 38)
        let yMax = s16(head.offset + 42)
        let asc = s16(hhea.offset + 4), desc = s16(hhea.offset + 6)
        let newAsc = max(asc, yMax), newDesc = min(desc, yMin)
        u16(&data, hhea.offset + 4, newAsc & 0xffff)
        u16(&data, hhea.offset + 6, newDesc & 0xffff)
        if let os2 = tableRecord(data, sfntOffset: sfntOffset, "OS/2"), os2.length >= 78 {
            let typoAsc = s16(os2.offset + 68), typoDesc = s16(os2.offset + 70)
            u16(&data, os2.offset + 68, max(typoAsc, yMax) & 0xffff)
            u16(&data, os2.offset + 70, min(typoDesc, yMin) & 0xffff)
            let winAsc = ByteReader(data: data, offset: os2.offset + 74).u16()
            let winDesc = ByteReader(data: data, offset: os2.offset + 76).u16()
            u16(&data, os2.offset + 74, max(winAsc, yMax) & 0xffff)
            u16(&data, os2.offset + 76, max(winDesc, abs(yMin)) & 0xffff)
        }
        return true
    }

    /// The system font cache keeps the original IFont's UPM/metrics but reads
    /// advance widths from the replacement file. Scale hmtx advances into the
    /// target's original UPM units so those cached metrics produce the intended
    /// width; outlines stay in their own UPM and render at the right size.
    static func scaleAdvances(_ data: inout Data, sfntOffset: Int = 0, factor: Double) -> Bool {
        guard factor > 0, factor != 1,
              let hhea = tableRecord(data, sfntOffset: sfntOffset, "hhea"),
              let hmtx = tableRecord(data, sfntOffset: sfntOffset, "hmtx") else { return false }
        let count = ByteReader(data: data, offset: hhea.offset + 34).u16()
        guard count > 0 else { return false }
        for i in 0..<count {
            let pos = hmtx.offset + i * 4
            guard pos + 4 <= hmtx.offset + hmtx.length else { break }
            let adv = ByteReader(data: data, offset: pos).u16()
            let scaled = min(65535, max(0, Int((Double(adv) * factor).rounded())))
            u16(&data, pos, scaled)
        }
        let maxAdv = ByteReader(data: data, offset: hhea.offset + 10).u16()
        u16(&data, hhea.offset + 10, min(65535, Int((Double(maxAdv) * factor).rounded())))
        if let os2 = tableRecord(data, sfntOffset: sfntOffset, "OS/2"), os2.length >= 4 {
            let avg = ByteReader(data: data, offset: os2.offset + 2).u16()
            u16(&data, os2.offset + 2, min(65535, Int((Double(avg) * factor).rounded())))
        }
        return true
    }

    // MARK: - Coverage

    struct Coverage {
        var latinMissing: [String]
        var cjkSampleMissing: Int
        var latinComplete: Bool { latinMissing.isEmpty }
    }

    private static func covered(_ data: Data, cmapOffset: Int, codepoint: Int) -> Bool {
        guard cmapOffset >= 0, cmapOffset + 4 <= data.count else { return false }
        let r = ByteReader(data: data, offset: cmapOffset)
        _ = r.u16()                        // version (0)
        let numTables = r.u16()
        guard numTables > 0, numTables <= 64, cmapOffset + 4 + numTables * 8 <= data.count else { return false }
        var subtables: [(platform: Int, encoding: Int, offset: Int)] = []
        for _ in 0..<numTables {
            let platform = r.u16(), encoding = r.u16(), offset = r.u32()
            subtables.append((platform, encoding, offset))
        }
        func lookup(_ sub: Int, _ cp: Int) -> Bool {
            let base = cmapOffset + sub
            guard base >= 0, base + 4 <= data.count else { return false }
            let format = ByteReader(data: data, offset: base).u16()
            switch format {
            case 4:
                guard base + 14 <= data.count else { return false }
                let segCountX2 = ByteReader(data: data, offset: base + 6).u16()
                let segCount = segCountX2 / 2
                let endBase = base + 14, startBase = endBase + segCountX2 + 2
                // endCode[] and startCode[] must both lie inside the file.
                guard segCount > 0, endBase + segCountX2 <= data.count,
                      startBase + segCountX2 <= data.count else { return false }
                for i in 0..<segCount {
                    let end = ByteReader(data: data, offset: endBase + i * 2).u16()
                    if cp > end { continue }
                    let start = ByteReader(data: data, offset: startBase + i * 2).u16()
                    return cp >= start
                }
                return false
            case 12:
                guard base + 16 <= data.count else { return false }
                let nGroups = ByteReader(data: data, offset: base + 12).u32()
                guard nGroups > 0, nGroups <= (data.count - base - 16) / 12 else { return false }
                for i in 0..<nGroups {
                    let g = ByteReader(data: data, offset: base + 16 + i * 12)
                    let start = g.u32(), end = g.u32()
                    if cp >= start && cp <= end { return true }
                    if cp < start { return false }
                }
                return false
            default:
                return false
            }
        }
        for sub in subtables {
            if sub.platform == 3 && (sub.encoding == 1 || sub.encoding == 10) {
                return lookup(sub.offset, codepoint)
            }
        }
        for sub in subtables {
            if sub.platform == 0 { return lookup(sub.offset, codepoint) }
        }
        return false
    }

    /// Checks printable ASCII plus a sample of common CJK ideographs.
    static func coverage(_ data: Data) -> Coverage? {
        let sfntOffset = tag(data, 0) == "ttcf" ? ByteReader(data: data, offset: 12).u32() : 0
        guard let cmap = tableRecord(data, sfntOffset: sfntOffset, "cmap") else { return nil }
        var missing: [String] = []
        for cp in 0x21...0x7e where !covered(data, cmapOffset: cmap.offset, codepoint: cp) {
            missing.append(String(UnicodeScalar(cp)!))
        }
        let sample: [Int] = [0x7684, 0x4e00, 0x662f, 0x5728, 0x6211, 0x6709, 0x4eba, 0x4ed6, 0x8fd9, 0x4e2d, 0x5927, 0x6765, 0x4e0a, 0x56fd, 0x5230, 0x8bf4, 0x4eec, 0x4e3a, 0x5b50, 0x548c, 0x5730, 0x4e5f, 0x9053, 0x65f6, 0x8981, 0x5c31, 0x4e0b, 0x4f1a, 0x5bb6, 0x53ef, 0x4ee5, 0x5bf9, 0x5c0f, 0x4e86, 0x5f88, 0x597d, 0x91cd, 0x65b0, 0x8bbe, 0x7f6e, 0x66f4, 0x65b0]
        var cjkMissing = 0
        for cp in sample where !covered(data, cmapOffset: cmap.offset, codepoint: cp) { cjkMissing += 1 }
        return Coverage(latinMissing: missing, cjkSampleMissing: cjkMissing)
    }

    /// Human-readable PostScript names found in the first face, for status.
    static func postScriptName(_ data: Data) -> String? {
        guard let ported = portToSystemUI(data) else { return nil }
        _ = ported
        return postScriptNames[0]
    }
}

// MARK: - Pinyin glyph re-layout

extension SystemFontPorter {
    private struct GlyphInfo {
        var start = 0
        var end = 0
        var contours = 0
        var xMin = 0
        var yMin = 0
        var xMax = 0
        var yMax = 0
        var components: [Int] = []
    }

    private static func s16(_ data: Data, _ offset: Int) -> Int {
        let v = ByteReader(data: data, offset: offset).u16()
        return v >= 0x8000 ? v - 0x10000 : v
    }

    private static func read16(_ data: Data, _ offset: Int) -> Int {
        ByteReader(data: data, offset: offset).u16()
    }

    private static func put32(_ data: inout Data, _ offset: Int, _ value: Int) {
        let v = UInt32(truncatingIfNeeded: value)
        data[data.startIndex + offset] = UInt8((v >> 24) & 0xff)
        data[data.startIndex + offset + 1] = UInt8((v >> 16) & 0xff)
        data[data.startIndex + offset + 2] = UInt8((v >> 8) & 0xff)
        data[data.startIndex + offset + 3] = UInt8(v & 0xff)
    }

    private static func parseComponents(_ face: Data, glyphStart: Int, glyphLength: Int) -> [Int] {
        var comps: [Int] = []
        var pos = glyphStart + 10
        let end = glyphStart + glyphLength
        while pos + 4 <= end {
            let flags = read16(face, pos)
            let gid = read16(face, pos + 2)
            pos += 4
            comps.append(gid)
            pos += (flags & 0x0001) != 0 ? 4 : 2
            if (flags & 0x0008) != 0 { pos += 2 }
            if (flags & 0x0040) != 0 { pos += 4 }
            if (flags & 0x0080) != 0 { pos += 8 }
            if (flags & 0x0020) == 0 { break }
        }
        return comps
    }

    private static func decodeSimple(_ bytes: Data) -> (endPts: [Int], flags: [UInt8], points: [(Double, Double)])? {
        guard bytes.count >= 10 else { return nil }
        let nContours = s16(bytes, 0)
        guard nContours > 0 else { return nil }
        var pos = 10
        var endPts: [Int] = []
        for _ in 0..<nContours {
            guard pos + 2 <= bytes.count else { return nil }
            endPts.append(read16(bytes, pos)); pos += 2
        }
        guard let last = endPts.last else { return nil }
        let nPoints = last + 1
        guard pos + 2 <= bytes.count else { return nil }
        let instrLen = read16(bytes, pos); pos += 2
        pos += instrLen
        guard pos <= bytes.count else { return nil }
        var flags: [UInt8] = []
        flags.reserveCapacity(nPoints)
        while flags.count < nPoints && pos < bytes.count {
            let f = bytes[bytes.startIndex + pos]; pos += 1
            flags.append(f)
            if (f & 0x08) != 0 {
                guard pos < bytes.count else { return nil }
                let repeatCount = Int(bytes[bytes.startIndex + pos]); pos += 1
                for _ in 0..<repeatCount { flags.append(f) }
            }
        }
        guard flags.count >= nPoints else { return nil }
        flags = Array(flags.prefix(nPoints))
        var xs = [Double](repeating: 0, count: nPoints)
        var ys = [Double](repeating: 0, count: nPoints)
        var current = 0
        for i in 0..<nPoints {
            let f = flags[i]
            if (f & 0x02) != 0 {
                guard pos < bytes.count else { return nil }
                let v = Int(bytes[bytes.startIndex + pos]); pos += 1
                current += (f & 0x10) != 0 ? v : -v
            } else if (f & 0x10) == 0 {
                guard pos + 2 <= bytes.count else { return nil }
                current += s16(bytes, pos); pos += 2
            }
            xs[i] = Double(current)
        }
        current = 0
        for i in 0..<nPoints {
            let f = flags[i]
            if (f & 0x04) != 0 {
                guard pos < bytes.count else { return nil }
                let v = Int(bytes[bytes.startIndex + pos]); pos += 1
                current += (f & 0x20) != 0 ? v : -v
            } else if (f & 0x20) == 0 {
                guard pos + 2 <= bytes.count else { return nil }
                current += s16(bytes, pos); pos += 2
            }
            ys[i] = Double(current)
        }
        let points = zip(xs, ys).map { ($0, $1) }
        return (endPts, flags, points)
    }

    private static func encodeSimple(endPts: [Int], onCurve: [Bool], points: [(Double, Double)]) -> Data? {
        guard !endPts.isEmpty, onCurve.count == points.count else { return nil }
        var xMin = Int.max, yMin = Int.max, xMax = Int.min, yMax = Int.min
        var intPoints: [(Int, Int)] = []
        intPoints.reserveCapacity(points.count)
        for (x, y) in points {
            let ix = Int(x.rounded()), iy = Int(y.rounded())
            guard ix >= -32768, ix <= 32767, iy >= -32768, iy <= 32767 else { return nil }
            intPoints.append((ix, iy))
            xMin = min(xMin, ix); xMax = max(xMax, ix); yMin = min(yMin, iy); yMax = max(yMax, iy)
        }
        var out = Data()
        out.append(contentsOf: [UInt8((endPts.count >> 8) & 0xff), UInt8(endPts.count & 0xff)])
        // number of contours
        out.replaceSubrange(0..<2, with: Data([UInt8((endPts.count >> 8) & 0xff), UInt8(endPts.count & 0xff)]))
        // Build proper header: contour count, bbox
        var header = Data()
        header.append(contentsOf: [UInt8((endPts.count >> 8) & 0xff), UInt8(endPts.count & 0xff)])
        for v in [xMin, yMin, xMax, yMax] { header.append(contentsOf: [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]) }
        out = header
        for e in endPts { out.append(contentsOf: [UInt8((e >> 8) & 0xff), UInt8(e & 0xff)]) }
        out.append(contentsOf: [0, 0]) // no instructions (prevents stale hints)
        var flags: [UInt8] = []
        var xBytes = Data(); var yBytes = Data()
        var prevX = 0, prevY = 0
        for i in 0..<intPoints.count {
            let (x, y) = intPoints[i]
            let dx = x - prevX, dy = y - prevY
            var f: UInt8 = onCurve[i] ? 0x01 : 0
            if dx == 0 { f |= 0x10 }
            else if dx >= -255 && dx <= 255 {
                f |= 0x02
                if dx > 0 { f |= 0x10 }
                xBytes.append(UInt8(abs(dx)))
            } else {
                xBytes.append(contentsOf: [UInt8((dx >> 8) & 0xff), UInt8(dx & 0xff)])
            }
            if dy == 0 { f |= 0x20 }
            else if dy >= -255 && dy <= 255 {
                f |= 0x04
                if dy > 0 { f |= 0x20 }
                yBytes.append(UInt8(abs(dy)))
            } else {
                yBytes.append(contentsOf: [UInt8((dy >> 8) & 0xff), UInt8(dy & 0xff)])
            }
            flags.append(f)
            prevX = x; prevY = y
        }
        out.append(contentsOf: flags)
        out.append(xBytes)
        out.append(yBytes)
        return out
    }

    private static func repackFace(_ face: Data, replacing: [String: Data]) -> Data? {
        let numTables = read16(face, 4)
        guard numTables > 0, numTables < 64 else { return nil }
        var entries: [(tag: String, tagData: Data, checksum: UInt32, bytes: Data)] = []
        for i in 0..<numTables {
            let rec = 12 + i * 16
            guard rec + 16 <= face.count else { return nil }
            let t = tag(face, rec)
            let off = ByteReader(data: face, offset: rec + 8).u32()
            let len = ByteReader(data: face, offset: rec + 12).u32()
            guard off + len <= face.count else { return nil }
            let bytes: Data
            if let r = replacing[t] { bytes = r }
            else { bytes = face[face.startIndex + off..<face.startIndex + off + len] }
            entries.append((t, Data(t.utf8), tableChecksum(bytes), Data(bytes)))
        }
        entries.sort { $0.tag < $1.tag }
        let header = face.subdata(in: 0..<12)
        var out = Data(count: 12 + numTables * 16)
        out.replaceSubrange(0..<12, with: header)
        var cursor = out.count
        var offsets: [Int] = []
        for e in entries { cursor = (cursor + 3) & ~3; offsets.append(cursor); cursor += e.bytes.count }
        out.append(Data(count: max(0, cursor - out.count)))
        for (i, e) in entries.enumerated() {
            let rec = 12 + i * 16
            out.replaceSubrange(rec..<rec + 4, with: e.tagData)
            put32(&out, rec + 4, Int(e.checksum))
            put32(&out, rec + 8, offsets[i])
            put32(&out, rec + 12, e.bytes.count)
            out.replaceSubrange(offsets[i]..<offsets[i] + e.bytes.count, with: e.bytes)
        }
        return out
    }

    /// Translates every component of an XY-offset composite by dx. Returns
    /// nil for point-matched composites (which cannot be moved without
    /// changing their anchors). Used to re-center a shrunken CJK composite
    /// inside its new advance width.
    private static func translatedCompositeGlyph(_ data: Data, dx: Double) -> Data? {
        guard data.count >= 10, dx.isFinite else { return nil }
        var out = Data(data.prefix(10))
        for off in [2, 6] {
            let v = Int((Double(s16(data, off)) + dx).rounded())
            u16(&out, off, v & 0xffff)
        }
        var pos = 10
        var lastFlags = 0
        var more = true
        while more {
            guard pos + 4 <= data.count else { return nil }
            let flags = read16(data, pos)
            let gid = read16(data, pos + 2)
            pos += 4
            guard (flags & 0x0002) != 0 else { return nil }
            var newFlags = flags
            var args = Data()
            if (flags & 0x0001) != 0 {
                guard pos + 4 <= data.count else { return nil }
                let rx = read16(data, pos), ry = read16(data, pos + 2)
                pos += 4
                let sx = rx >= 0x8000 ? rx - 0x10000 : rx
                let sy = ry >= 0x8000 ? ry - 0x10000 : ry
                let nx = Int((Double(sx) + dx).rounded())
                guard nx >= -32768, nx <= 32767, sy >= -32768, sy <= 32767 else { return nil }
                newFlags |= 0x0001
                args.append(contentsOf: [UInt8((nx >> 8) & 0xff), UInt8(nx & 0xff),
                                          UInt8((sy >> 8) & 0xff), UInt8(sy & 0xff)])
            } else {
                guard pos + 2 <= data.count else { return nil }
                let b1 = data[data.startIndex + pos], b2 = data[data.startIndex + pos + 1]
                pos += 2
                let sx = Int(Int8(bitPattern: b1)), sy = Int(Int8(bitPattern: b2))
                let nx = Int((Double(sx) + dx).rounded())
                if nx >= -128 && nx <= 127 {
                    args.append(UInt8(bitPattern: Int8(nx)))
                    args.append(UInt8(bitPattern: Int8(sy)))
                } else {
                    newFlags |= 0x0001
                    args.append(contentsOf: [UInt8((nx >> 8) & 0xff), UInt8(nx & 0xff),
                                              UInt8((sy >> 8) & 0xff), UInt8(sy & 0xff)])
                }
            }
            var rec = Data()
            rec.append(contentsOf: [UInt8((newFlags >> 8) & 0xff), UInt8(newFlags & 0xff),
                                     UInt8((gid >> 8) & 0xff), UInt8(gid & 0xff)])
            rec.append(args)
            let transformLengths: [(Int, Int)] = [(0x0008, 2), (0x0040, 4), (0x0080, 8)]
            for (flag, len) in transformLengths where (flags & flag) != 0 {
                guard pos + len <= data.count else { return nil }
                rec.append(data[pos..<pos + len])
                pos += len
            }
            out.append(rec)
            if (flags & 0x0020) == 0 {
                lastFlags = flags
                more = false
            }
        }
        if (lastFlags & 0x0100) != 0 {
            guard pos + 2 <= data.count else { return nil }
            let length = read16(data, pos)
            pos += 2 + length
            guard pos <= data.count else { return nil }
            out.append(contentsOf: [0, 0])
        }
        return out
    }

    /// Reflow a pinyin font face so its pinyin component stays readable inside
    /// the line box the system font cache applies (which cannot be refreshed on
    /// iOS 27). It finds CJK composites that reference a low Chinese component
    /// and a high pinyin component, then scales/places the two groups separately.
    /// Returns the input unchanged when the font has no such composition.
    static func layoutPinyinFace(_ face: Data, boxAscent: Double, boxDescent: Double,
                                 pinyinScale: Double = 1.05) -> Data? {
        guard let head = tableRecord(face, sfntOffset: 0, "head"),
              let maxp = tableRecord(face, sfntOffset: 0, "maxp"),
              let loca = tableRecord(face, sfntOffset: 0, "loca"),
              let glyf = tableRecord(face, sfntOffset: 0, "glyf"),
              let hhea = tableRecord(face, sfntOffset: 0, "hhea"),
              let hmtx = tableRecord(face, sfntOffset: 0, "hmtx") else { return face }
        let upm = read16(face, head.offset + 18)
        let numGlyphs = read16(face, maxp.offset + 4)
        guard upm > 0, numGlyphs > 0 else { return face }
        let longLoca = s16(face, head.offset + 50) != 0
        var offsets = [Int](repeating: 0, count: numGlyphs + 1)
        for i in 0...numGlyphs {
            if longLoca {
                guard loca.offset + (i + 1) * 4 <= face.count else { return face }
                offsets[i] = ByteReader(data: face, offset: loca.offset + i * 4).u32()
            } else {
                guard loca.offset + (i + 1) * 2 <= face.count else { return face }
                offsets[i] = read16(face, loca.offset + i * 2) * 2
            }
        }
        var glyphs = [GlyphInfo](repeating: GlyphInfo(), count: numGlyphs)
        for i in 0..<numGlyphs {
            let start = offsets[i], end = offsets[i + 1]
            guard start >= 0, end <= glyf.length, end >= start else { return face }
            var info = GlyphInfo()
            info.start = start; info.end = end
            if end > start {
                guard glyf.offset + start + 10 <= face.count else { return face }
                info.contours = s16(face, glyf.offset + start)
                info.xMin = s16(face, glyf.offset + start + 2)
                info.yMin = s16(face, glyf.offset + start + 4)
                info.xMax = s16(face, glyf.offset + start + 6)
                info.yMax = s16(face, glyf.offset + start + 8)
                if info.contours < 0 {
                    info.components = parseComponents(face, glyphStart: glyf.offset + start, glyphLength: end - start)
                }
            }
            glyphs[i] = info
        }
        // classify base components of CJK+pinyin composites
        var pinyinSet = Set<Int>(); var chineseSet = Set<Int>()
        for g in glyphs where g.contours < 0 && g.components.count >= 2 {
            let high = g.components.filter { c in
                c < numGlyphs && glyphs[c].contours >= 0 &&
                Double(glyphs[c].yMin) > 0.75 * Double(upm) && Double(glyphs[c].yMax) > Double(upm)
            }
            let low = g.components.filter { c in
                c < numGlyphs && glyphs[c].contours >= 0 && Double(glyphs[c].yMax) < 0.9 * Double(upm)
            }
            if !high.isEmpty && !low.isEmpty {
                high.forEach { pinyinSet.insert($0) }
                low.forEach { chineseSet.insert($0) }
            }
        }
        guard !pinyinSet.isEmpty, !chineseSet.isEmpty else { return face }
        let pMin = pinyinSet.map { glyphs[$0].yMin }.min()!
        let pMax = pinyinSet.map { glyphs[$0].yMax }.max()!
        let cMin = chineseSet.map { glyphs[$0].yMin }.min()!
        let cMax = chineseSet.map { glyphs[$0].yMax }.max()!
        let pH = Double(pMax - pMin), cH = Double(cMax - cMin)
        guard pH > 0, cH > 0 else { return face }
        let gap = 0.015 * Double(upm)
        let boxH = boxAscent + boxDescent
        var pyScale = pinyinScale
        var cnScale = (boxH - gap - pH * pyScale) / cH
        if cnScale > 1 { cnScale = 1 }
        if cnScale < 0.30 {
            cnScale = 0.30
            pyScale = max(0.8, (boxH - gap - cH * cnScale) / pH)
        }
        let cnBottom = -boxDescent
        let cnTop = cnBottom + cH * cnScale
        let pyBottom = cnTop + gap
        // hmtx advances in source units for pinyin width cap
        let nHM = read16(face, hhea.offset + 34)
        func advance(_ gid: Int) -> Int {
            let idx = min(max(gid, 0), max(0, nHM - 1))
            guard hmtx.offset + idx * 4 + 2 <= face.count else { return upm }
            return read16(face, hmtx.offset + idx * 4)
        }
        var transformedSimple: [Data?] = Array(repeating: nil, count: numGlyphs)
        var scaleX: [Double] = Array(repeating: 1.0, count: numGlyphs)
        var newBBoxes: [(Int, Int, Int, Int)] = Array(repeating: (0, 0, 0, 0), count: numGlyphs)
        for i in 0..<numGlyphs where glyphs[i].contours > 0 {
            let g = glyphs[i]
            let gData = face.subdata(in: (glyf.offset + g.start)..<(glyf.offset + g.end))
            var bbox = (g.xMin, g.yMin, g.xMax, g.yMax)
            if pinyinSet.contains(i) || chineseSet.contains(i) {
                guard let decoded = decodeSimple(gData) else { return nil }
                let width = Double(max(1, g.xMax - g.xMin))
                let isPinyin = pinyinSet.contains(i)
                // Uniform per-part scaling: Chinese shrinks on both axes,
                // pinyin keeps its native shape. The width cap is applied to
                // both axes as well, so no component is ever squashed.
                let pScale = isPinyin
                    ? min(pyScale, max(0.5, (Double(advance(i)) - 4) / width)) : cnScale
                let cx = Double(g.xMin + g.xMax) / 2
                var pts: [(Double, Double)] = []
                pts.reserveCapacity(decoded.points.count)
                for (x, y) in decoded.points {
                    if isPinyin {
                        pts.append((cx + (x - cx) * pScale, pyBottom + (y - Double(pMin)) * pScale))
                    } else {
                        pts.append((cx + (x - cx) * cnScale, cnBottom + (y - Double(cMin)) * cnScale))
                    }
                }
                let onCurve = decoded.flags.map { ($0 & 0x01) != 0 }
                guard let encoded = encodeSimple(endPts: decoded.endPts, onCurve: onCurve, points: pts) else { return nil }
                transformedSimple[i] = encoded
                scaleX[i] = isPinyin ? pScale : cnScale
                bbox = (s16(encoded, 2), s16(encoded, 4), s16(encoded, 6), s16(encoded, 8))
            } else {
                transformedSimple[i] = gData
            }
            newBBoxes[i] = bbox
        }
        // Work out the transformed composite boxes first, and re-center a
        // shrunken composite inside its new, proportionally smaller advance.
        var compositeBoxes = [(Int, Int, Int, Int)?](repeating: nil, count: numGlyphs)
        var translatedComposites = [Data?](repeating: nil, count: numGlyphs)
        var advanceOverrides: [Int: Int] = [:]
        var compositeTouches = [Bool](repeating: false, count: numGlyphs)
        for i in 0..<numGlyphs where glyphs[i].contours < 0 {
            let g = glyphs[i]
            let gData = face.subdata(in: (glyf.offset + g.start)..<(glyf.offset + g.end))
            var box: (Int, Int, Int, Int)?
            for c in g.components {
                guard c < numGlyphs, newBBoxes[c].2 > newBBoxes[c].0 else { continue }
                if box == nil { box = newBBoxes[c] } else {
                    box!.0 = min(box!.0, newBBoxes[c].0); box!.1 = min(box!.1, newBBoxes[c].1)
                    box!.2 = max(box!.2, newBBoxes[c].2); box!.3 = max(box!.3, newBBoxes[c].3)
                }
            }
            guard let originalBox = box else { continue }
            let touches = g.components.contains { c in
                c < numGlyphs && (pinyinSet.contains(c) || chineseSet.contains(c))
            }
            compositeTouches[i] = touches
            var finalBox = originalBox
            if touches, i < nHM {
                let oldW = g.xMax - g.xMin
                let newW = originalBox.2 - originalBox.0
                if oldW > 0, newW > 0 {
                    var newAdv = Int((Double(advance(i)) * Double(newW) / Double(oldW)).rounded())
                    if newAdv < newW + 4 { newAdv = newW + 4 }
                    let dx = Double(newAdv) / 2.0 - Double(originalBox.0 + originalBox.2) / 2.0
                    let dxInt = Int(dx.rounded())
                    if let translated = translatedCompositeGlyph(gData, dx: Double(dxInt)) {
                        translatedComposites[i] = translated
                        finalBox = (originalBox.0 + dxInt, originalBox.1,
                                    originalBox.2 + dxInt, originalBox.3)
                        advanceOverrides[i] = newAdv
                    }
                }
            }
            compositeBoxes[i] = finalBox
            newBBoxes[i] = finalBox
        }
        var newGlyf = Data()
        var newOffsets: [UInt32] = []
        newOffsets.reserveCapacity(numGlyphs + 1)
        for i in 0..<numGlyphs {
            newOffsets.append(UInt32(newGlyf.count))
            let g = glyphs[i]
            var data: Data
            if g.contours > 0 {
                data = transformedSimple[i] ?? Data()
            } else if g.contours < 0 {
                var compData = translatedComposites[i] ??
                    face.subdata(in: (glyf.offset + g.start)..<(glyf.offset + g.end))
                if let b = compositeBoxes[i], compData.count >= 10 {
                    compData.replaceSubrange(2..<10, with: [
                        UInt8((b.0 >> 8) & 0xff), UInt8(b.0 & 0xff), UInt8((b.1 >> 8) & 0xff), UInt8(b.1 & 0xff),
                        UInt8((b.2 >> 8) & 0xff), UInt8(b.2 & 0xff), UInt8((b.3 >> 8) & 0xff), UInt8(b.3 & 0xff)])
                }
                data = compData
            } else {
                data = Data()
            }
            newGlyf.append(data)
            if newGlyf.count % 2 != 0 { newGlyf.append(0) }
        }
        newOffsets.append(UInt32(newGlyf.count))
        var newLoca = Data()
        for off in newOffsets {
            newLoca.append(contentsOf: [UInt8((off >> 24) & 0xff), UInt8((off >> 16) & 0xff),
                                        UInt8((off >> 8) & 0xff), UInt8(off & 0xff)])
        }
        // Keep the CJK composite grid compact, but centered in the new
        // advance so shrinking a component never leaves a large left indent.
        var newHmtx = face.subdata(in: hmtx.offset..<hmtx.offset + hmtx.length)
        for i in 0..<numGlyphs {
            let g = glyphs[i]
            if g.contours > 0 && scaleX[i] != 1.0 {
                if i < nHM { u16(&newHmtx, i * 4, Int((Double(advance(i)) * scaleX[i]).rounded()) & 0xffff) }
                if i < nHM, hmtx.offset + i * 4 + 4 <= face.count {
                    u16(&newHmtx, i * 4 + 2, newBBoxes[i].0 & 0xffff)
                }
            } else if g.contours < 0, i < nHM {
                if let newAdv = advanceOverrides[i] {
                    u16(&newHmtx, i * 4, newAdv & 0xffff)
                    u16(&newHmtx, i * 4 + 2, newBBoxes[i].0 & 0xffff)
                } else if compositeTouches[i] {
                    u16(&newHmtx, i * 4 + 2, newBBoxes[i].0 & 0xffff)
                }
            }
        }
        var newHead = face.subdata(in: head.offset..<head.offset + head.length)
        var globalXMin = Int.max, globalYMin = Int.max, globalXMax = Int.min, globalYMax = Int.min
        for b in newBBoxes where b.2 > b.0 || b.3 > b.1 {
            globalXMin = min(globalXMin, b.0); globalYMin = min(globalYMin, b.1)
            globalXMax = max(globalXMax, b.2); globalYMax = max(globalYMax, b.3)
        }
        if globalXMax > globalXMin {
            u16(&newHead, 36, globalXMin & 0xffff)
            u16(&newHead, 38, globalYMin & 0xffff)
            u16(&newHead, 40, globalXMax & 0xffff)
            u16(&newHead, 42, globalYMax & 0xffff)
        }
        // force long loca
        newHead[50] = 0; newHead[51] = 1
        return repackFace(face, replacing: ["glyf": newGlyf, "loca": newLoca, "head": newHead, "hmtx": newHmtx])
    }
    /// Uniformly scales outlines, advances and all vertical metrics so the
    /// whole font fits inside the line box the system cache applies for a
    /// target face. This mirrors the "uniform font scale" in the community
    /// Lara patcher: at a 1.0 scale every glyph keeps its proportions and is
    /// only shrunk as much as the tighter of the cached ascender/descender
    /// requires. Returns the applied shrink factor (relative to target UPM).
    @discardableResult
    static func fitToCachedLineBox(_ face: inout Data, targetUPM: Int,
                                   cachedAscent: Double, cachedDescent: Double,
                                   cjkOnly: Bool = false,
                                   fitOverride: Double? = nil) -> Double? {
        guard let head = tableRecord(face, sfntOffset: 0, "head"),
              let maxp = tableRecord(face, sfntOffset: 0, "maxp"),
              let loca = tableRecord(face, sfntOffset: 0, "loca"),
              let glyf = tableRecord(face, sfntOffset: 0, "glyf"),
              let hhea = tableRecord(face, sfntOffset: 0, "hhea"),
              let hmtx = tableRecord(face, sfntOffset: 0, "hmtx") else { return nil }
        let upm = read16(face, head.offset + 18)
        let numGlyphs = read16(face, maxp.offset + 4)
        guard upm > 0, numGlyphs > 0, targetUPM > 0 else { return nil }
        let longLoca = s16(face, head.offset + 50) != 0
        var offsets = [Int](repeating: 0, count: numGlyphs + 1)
        for i in 0...numGlyphs {
            if longLoca {
                guard loca.offset + (i + 1) * 4 <= face.count else { return nil }
                offsets[i] = ByteReader(data: face, offset: loca.offset + i * 4).u32()
            } else {
                guard loca.offset + (i + 1) * 2 <= face.count else { return nil }
                offsets[i] = read16(face, loca.offset + i * 2) * 2
            }
        }
        var glyphs = [GlyphInfo](repeating: GlyphInfo(), count: numGlyphs)
        for i in 0..<numGlyphs {
            let start = offsets[i], end = offsets[i + 1]
            guard start >= 0, end <= glyf.length, end >= start else { return nil }
            var info = GlyphInfo()
            info.start = start; info.end = end
            if end > start {
                guard glyf.offset + start + 10 <= face.count else { return nil }
                info.contours = s16(face, glyf.offset + start)
                info.xMin = s16(face, glyf.offset + start + 2)
                info.yMin = s16(face, glyf.offset + start + 4)
                info.xMax = s16(face, glyf.offset + start + 6)
                info.yMax = s16(face, glyf.offset + start + 8)
                if info.contours < 0 {
                    info.components = parseComponents(face, glyphStart: glyf.offset + start, glyphLength: end - start)
                }
            }
            glyphs[i] = info
        }
        // Detect stacked pinyin composites. Only these need the automatic
        // shrink: a normal font such as PingFang or a Latin face is already
        // designed for a system line box and should render at 1.0 scale, like
        // the default slider in Lara's patcher.
        var yMin = s16(face, head.offset + 38)
        var yMax = s16(face, head.offset + 42)
        var hasPinyin = false
        var cjkMin = Int.max, cjkMax = Int.min
        for g in glyphs where g.contours < 0 && g.components.count >= 2 {
            var high = false, low = false
            for c in g.components where c < numGlyphs && glyphs[c].contours >= 0 {
                let cg = glyphs[c]
                if Double(cg.yMin) > 0.75 * Double(upm) && Double(cg.yMax) > Double(upm) { high = true }
                if Double(cg.yMax) < 0.9 * Double(upm) { low = true }
            }
            if high && low {
                hasPinyin = true
                cjkMin = min(cjkMin, g.yMin); cjkMax = max(cjkMax, g.yMax)
            }
        }
        if cjkOnly, hasPinyin { yMin = cjkMin; yMax = cjkMax }
        let upmScale = Double(targetUPM) / Double(upm)
        var fit: Double
        if let fitOverride {
            fit = fitOverride
        } else if hasPinyin {
            fit = 1.0
            if yMax > 0, cachedAscent > 0 {
                fit = min(fit, cachedAscent / (Double(yMax) * upmScale))
            }
            if yMin < 0, cachedDescent > 0 {
                fit = min(fit, cachedDescent / (Double(-yMin) * upmScale))
            }
            fit = min(1.0, fit) * 0.995
        } else {
            fit = 1.0
        }
        guard fit.isFinite, fit > 0.05 else { return nil }
        fit = min(1.0, fit)
        let scale = upmScale * fit
        if scale <= 0 { return nil }
        print("FacetFit upm=\(targetUPM) src=\(upm) y=\(yMin)...\(yMax) pinyin=\(hasPinyin) fit=\(String(format: "%.4f", fit))")

        var newGlyf = Data()
        var newOffsets: [UInt32] = []
        newOffsets.reserveCapacity(numGlyphs + 1)
        for i in 0..<numGlyphs {
            newOffsets.append(UInt32(newGlyf.count))
            let g = glyphs[i]
            let gData = face.subdata(in: (glyf.offset + g.start)..<(glyf.offset + g.end))
            var data: Data
            if g.contours > 0 {
                guard let decoded = decodeSimple(gData) else { return nil }
                let onCurve = decoded.flags.map { ($0 & 0x01) != 0 }
                let points = decoded.points.map { ($0.0 * scale, $0.1 * scale) }
                guard let encoded = encodeSimple(endPts: decoded.endPts, onCurve: onCurve, points: points) else { return nil }
                data = encoded
            } else if g.contours < 0 {
                guard let encoded = scaleCompositeGlyph(gData, scale: scale) else { return nil }
                data = encoded
            } else {
                // Empty glyph, or a header-only glyph. Scale its bbox if present.
                if gData.count >= 10 {
                    var d = gData
                    for off in [2, 4, 6, 8] {
                        let v = Int((Double(s16(gData, off)) * scale).rounded())
                        u16(&d, off, v & 0xffff)
                    }
                    data = d
                } else {
                    data = gData
                }
            }
            newGlyf.append(data)
            if newGlyf.count % 2 != 0 { newGlyf.append(0) }
        }
        newOffsets.append(UInt32(newGlyf.count))
        var newLoca = Data()
        for off in newOffsets {
            newLoca.append(contentsOf: [UInt8((off >> 24) & 0xff), UInt8((off >> 16) & 0xff),
                                        UInt8((off >> 8) & 0xff), UInt8(off & 0xff)])
        }

        var newHead = face.subdata(in: head.offset..<head.offset + head.length)
        guard newHead.count >= 54 else { return nil }
        u16(&newHead, 18, targetUPM)
        for off in [36, 38, 40, 42] {
            let v = Int((Double(s16(face, head.offset + off)) * scale).rounded())
            u16(&newHead, off, v & 0xffff)
        }
        u16(&newHead, 50, 1) // long loca

        var newHhea = face.subdata(in: hhea.offset..<hhea.offset + hhea.length)
        for (off, signed) in [(4, true), (6, true), (8, true), (10, false),
                              (12, true), (14, true), (16, true), (22, true)] {
            if signed {
                let v = Int((Double(s16(face, hhea.offset + off)) * scale).rounded())
                u16(&newHhea, off, v & 0xffff)
            } else {
                let v = Int((Double(read16(face, hhea.offset + off)) * scale).rounded())
                u16(&newHhea, off, v & 0xffff)
            }
        }

        let nHM = read16(face, hhea.offset + 34)
        guard nHM > 0, nHM <= numGlyphs,
              hmtx.length >= nHM * 4 + max(0, numGlyphs - nHM) * 2 else { return nil }
        var newHmtx = face.subdata(in: hmtx.offset..<hmtx.offset + hmtx.length)
        for i in 0..<numGlyphs {
            if i < nHM {
                let base = i * 4
                let adv = Int((Double(read16(face, hmtx.offset + base)) * scale).rounded())
                let lsb = Int((Double(s16(face, hmtx.offset + base + 2)) * scale).rounded())
                u16(&newHmtx, base, adv & 0xffff)
                u16(&newHmtx, base + 2, lsb & 0xffff)
            } else {
                let base = nHM * 4 + (i - nHM) * 2
                let lsb = Int((Double(s16(face, hmtx.offset + base)) * scale).rounded())
                u16(&newHmtx, base, lsb & 0xffff)
            }
        }

        var replacements: [String: Data] = ["glyf": newGlyf, "loca": newLoca, "head": newHead,
                                            "hhea": newHhea, "hmtx": newHmtx]
        if let os2 = tableRecord(face, sfntOffset: 0, "OS/2"), os2.length >= 78,
           os2.offset + os2.length <= face.count {
            var newOS2 = face.subdata(in: os2.offset..<os2.offset + os2.length)
            for off in [2, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 68, 70, 72, 74, 76] {
                let signed = !(off == 2 || off == 26 || off == 74 || off == 76)
                if signed {
                    let v = Int((Double(s16(face, os2.offset + off)) * scale).rounded())
                    u16(&newOS2, off, v & 0xffff)
                } else {
                    let v = Int((Double(read16(face, os2.offset + off)) * scale).rounded())
                    u16(&newOS2, off, v & 0xffff)
                }
            }
            if newOS2.count >= 90 {
                for off in [86, 88] {
                    let v = Int((Double(s16(face, os2.offset + off)) * scale).rounded())
                    u16(&newOS2, off, v & 0xffff)
                }
            }
            replacements["OS/2"] = newOS2
        }
        if let post = tableRecord(face, sfntOffset: 0, "post"), post.length >= 12,
           post.offset + post.length <= face.count {
            var newPost = face.subdata(in: post.offset..<post.offset + post.length)
            for off in [8, 10] {
                let v = Int((Double(s16(face, post.offset + off)) * scale).rounded())
                u16(&newPost, off, v & 0xffff)
            }
            replacements["post"] = newPost
        }
        guard let result = repackFace(face, replacing: replacements) else { return nil }
        face = result
        return fit
    }

    /// Scales a composite glyph, including explicit XY component offsets when
    /// present, and drops its hinting program. Point-matching components need
    /// no change because their base outlines are scaled too.
    private static func scaleCompositeGlyph(_ data: Data, scale: Double) -> Data? {
        guard data.count >= 10 else { return nil }
        var out = Data()
        var header = Data(data.prefix(10))
        for off in [2, 4, 6, 8] {
            let v = Int((Double(s16(data, off)) * scale).rounded())
            u16(&header, off, v & 0xffff)
        }
        out.append(header)
        var pos = 10
        var lastFlags = 0
        var more = true
        while more {
            guard pos + 4 <= data.count else { return nil }
            let flags = read16(data, pos)
            let gid = read16(data, pos + 2)
            pos += 4
            var rec = Data()
            rec.append(contentsOf: [UInt8((flags >> 8) & 0xff), UInt8(flags & 0xff),
                                     UInt8((gid >> 8) & 0xff), UInt8(gid & 0xff)])
            if (flags & 0x0001) != 0 {
                guard pos + 4 <= data.count else { return nil }
                let raw1 = read16(data, pos), raw2 = read16(data, pos + 2)
                pos += 4
                if (flags & 0x0002) != 0 {
                    let v1 = raw1 >= 0x8000 ? raw1 - 0x10000 : raw1
                    let v2 = raw2 >= 0x8000 ? raw2 - 0x10000 : raw2
                    let s1 = Int((Double(v1) * scale).rounded()), s2 = Int((Double(v2) * scale).rounded())
                    guard s1 >= -32768, s1 <= 32767, s2 >= -32768, s2 <= 32767 else { return nil }
                    rec.append(contentsOf: [UInt8((s1 >> 8) & 0xff), UInt8(s1 & 0xff),
                                             UInt8((s2 >> 8) & 0xff), UInt8(s2 & 0xff)])
                } else {
                    rec.append(contentsOf: [UInt8((raw1 >> 8) & 0xff), UInt8(raw1 & 0xff),
                                             UInt8((raw2 >> 8) & 0xff), UInt8(raw2 & 0xff)])
                }
            } else {
                guard pos + 2 <= data.count else { return nil }
                let b1 = data[data.startIndex + pos], b2 = data[data.startIndex + pos + 1]
                pos += 2
                if (flags & 0x0002) != 0 {
                    let v1 = Int(Int8(bitPattern: b1)), v2 = Int(Int8(bitPattern: b2))
                    let s1 = Int((Double(v1) * scale).rounded()), s2 = Int((Double(v2) * scale).rounded())
                    guard s1 >= -128, s1 <= 127, s2 >= -128, s2 <= 127 else { return nil }
                    rec.append(UInt8(bitPattern: Int8(s1)))
                    rec.append(UInt8(bitPattern: Int8(s2)))
                } else {
                    rec.append(b1); rec.append(b2)
                }
            }
            if (flags & 0x0008) != 0 {
                guard pos + 2 <= data.count else { return nil }
                rec.append(data[pos..<pos + 2]); pos += 2
            }
            if (flags & 0x0040) != 0 {
                guard pos + 4 <= data.count else { return nil }
                rec.append(data[pos..<pos + 4]); pos += 4
            }
            if (flags & 0x0080) != 0 {
                guard pos + 8 <= data.count else { return nil }
                rec.append(data[pos..<pos + 8]); pos += 8
            }
            out.append(rec)
            if (flags & 0x0020) == 0 {
                lastFlags = flags
                more = false
            }
        }
        if (lastFlags & 0x0100) != 0 {
            guard pos + 2 <= data.count else { return nil }
            let len = read16(data, pos)
            pos += 2 + len
            guard pos <= data.count else { return nil }
            out.append(contentsOf: [0, 0]) // strip the now-unscaled instructions
        }
        return out
    }

}
