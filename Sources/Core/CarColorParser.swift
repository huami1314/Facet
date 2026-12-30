// SPDX-License-Identifier: GPL-3.0-only
//
//  CarColorParser.swift
//  BOMStore (.car) COLORS table parser and fixed-size BGRA in-place patcher.
//

import Foundation
import SwiftUI
import UIKit

struct CarColorEntry: Identifiable, Equatable {
    let id: String
    let name: String
    /// Byte offset inside the `.car` file where the 4-byte BGRA color resides,
    /// or `-1` when using fallback sample entries.
    let colorOffset: Int

    let originalR: UInt8
    let originalG: UInt8
    let originalB: UInt8
    let originalA: UInt8

    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    var isModified: Bool {
        r != originalR || g != originalG || b != originalB || a != originalA
    }

    var swiftUIColor: Color {
        Color(
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }

    var hexString: String {
        if a == 255 {
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        return String(format: "#%02X%02X%02X (%02X)", r, g, b, a)
    }

    mutating func update(from color: Color) {
        let ui = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        r = Self.clampByte(red)
        g = Self.clampByte(green)
        b = Self.clampByte(blue)
        a = Self.clampByte(alpha)
    }

    mutating func reset() {
        r = originalR
        g = originalG
        b = originalB
        a = originalA
    }

    private static func clampByte(_ value: CGFloat) -> UInt8 {
        UInt8(max(0, min(255, Int(round(value * 255.0)))))
    }
}

enum CarColorParserError: LocalizedError {
    case invalidHeader
    case missingColorsBlock
    case invalidTreeBlock
    case nonLeafTree
    case outOfBounds

    var errorDescription: String? {
        switch self {
        case .invalidHeader: return L("Not a valid BOMStore .car archive")
        case .missingColorsBlock: return L("COLORS block not found in .car archive")
        case .invalidTreeBlock: return L("Invalid COLORS tree header")
        case .nonLeafTree: return L("Unsupported multi-level COLORS tree")
        case .outOfBounds: return L("Unexpected end of .car data")
        }
    }
}

enum CarColorParser {
    enum Appearance: String, CaseIterable, Identifiable {
        case dark
        case light

        var id: String { rawValue }

        var title: String {
            switch self {
            case .dark: return L("Dark Mode")
            case .light: return L("Light Mode")
            }
        }

        var systemPath: String {
            switch self {
            case .dark:
                return "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/DarkStandard.car"
            case .light:
                return "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/LightStandard.car"
            }
        }
    }

    static func parse(_ data: Data) throws -> [CarColorEntry] {
        guard data.count >= 0x20 else { throw CarColorParserError.invalidHeader }
        let magic = String(bytes: data[0..<8], encoding: .ascii)
        guard magic == "BOMStore" else { throw CarColorParserError.invalidHeader }

        let indexOffset = Int(readU32BE(data, 0x10))
        let varsOffset = Int(readU32BE(data, 0x18))
        guard indexOffset + 4 <= data.count, varsOffset + 4 <= data.count else {
            throw CarColorParserError.outOfBounds
        }

        let varCount = Int(readU32BE(data, varsOffset))
        var cursor = varsOffset + 4
        var namedBlocks: [String: Int] = [:]

        for _ in 0..<varCount {
            guard cursor + 5 <= data.count else { throw CarColorParserError.outOfBounds }
            let blockID = Int(readU32BE(data, cursor))
            cursor += 4
            let nameLength = Int(data[cursor])
            cursor += 1
            guard cursor + nameLength <= data.count else { throw CarColorParserError.outOfBounds }
            let name = String(bytes: data[cursor..<(cursor + nameLength)], encoding: .ascii) ?? ""
            cursor += nameLength
            namedBlocks[name] = blockID
        }

        guard let colorsBlockID = namedBlocks["COLORS"] else {
            throw CarColorParserError.missingColorsBlock
        }

        let pointerCount = Int(readU32BE(data, indexOffset))
        guard indexOffset + 4 + pointerCount * 8 <= data.count else {
            throw CarColorParserError.outOfBounds
        }

        var pointers: [(offset: Int, length: Int)] = []
        pointers.reserveCapacity(pointerCount)
        for i in 0..<pointerCount {
            let entryPos = indexOffset + 4 + i * 8
            let off = Int(readU32BE(data, entryPos))
            let len = Int(readU32BE(data, entryPos + 4))
            pointers.append((off, len))
        }

        guard colorsBlockID < pointers.count else { throw CarColorParserError.outOfBounds }
        let root = pointers[colorsBlockID]
        guard root.offset + 12 <= data.count else { throw CarColorParserError.outOfBounds }
        let treeMagic = String(bytes: data[root.offset..<(root.offset + 4)], encoding: .ascii)
        guard treeMagic == "tree" else { throw CarColorParserError.invalidTreeBlock }

        let childID = Int(readU32BE(data, root.offset + 8))
        guard childID < pointers.count else { throw CarColorParserError.outOfBounds }
        let child = pointers[childID]
        guard child.offset + 12 <= data.count else { throw CarColorParserError.outOfBounds }

        let isLeaf = readU16BE(data, child.offset)
        let count = Int(readU16BE(data, child.offset + 2))
        guard isLeaf != 0 else { throw CarColorParserError.nonLeafTree }

        var entries: [CarColorEntry] = []
        entries.reserveCapacity(count)

        for i in 0..<count {
            let entryOff = child.offset + 12 + i * 8
            guard entryOff + 8 <= data.count else { throw CarColorParserError.outOfBounds }
            let valBlock = Int(readU32BE(data, entryOff))
            let keyBlock = Int(readU32BE(data, entryOff + 4))
            guard valBlock < pointers.count, keyBlock < pointers.count else {
                throw CarColorParserError.outOfBounds
            }

            let keySpan = pointers[keyBlock]
            let valSpan = pointers[valBlock]
            guard keySpan.offset + keySpan.length <= data.count,
                  valSpan.offset + 12 <= data.count else {
                continue
            }

            var start = keySpan.offset
            let limit = keySpan.offset + keySpan.length
            while start < limit && data[start] == 0 { start += 1 }
            var end = start
            while end < limit && data[end] != 0 { end += 1 }

            let name = String(bytes: data[start..<end], encoding: .ascii) ?? "?"
            let colorOffset = valSpan.offset + 8
            let b = data[colorOffset]
            let g = data[colorOffset + 1]
            let r = data[colorOffset + 2]
            let a = data[colorOffset + 3]

            entries.append(CarColorEntry(
                id: "\(name)#\(colorOffset)",
                name: name,
                colorOffset: colorOffset,
                originalR: r, originalG: g, originalB: b, originalA: a,
                r: r, g: g, b: b, a: a
            ))
        }

        return entries.sorted { lhs, rhs in
            let lPriority = accentSortRank(lhs.name)
            let rPriority = accentSortRank(rhs.name)
            if lPriority != rPriority { return lPriority < rPriority }
            return lhs.name < rhs.name
        }
    }

    /// Patches BGRA bytes in place without altering the file's total length.
    static func patch(_ original: Data, entries: [CarColorEntry]) -> Data {
        var patched = original
        for entry in entries where entry.isModified && entry.colorOffset >= 0 && entry.colorOffset + 3 < patched.count {
            patched[entry.colorOffset] = entry.b
            patched[entry.colorOffset + 1] = entry.g
            patched[entry.colorOffset + 2] = entry.r
            patched[entry.colorOffset + 3] = entry.a
        }
        return patched
    }

    static func sampleEntries(for appearance: Appearance) -> [CarColorEntry] {
        let dark = appearance == .dark
        let specs: [(String, UInt8, UInt8, UInt8)] = [
            ("systemBlueColor", dark ? 0x0A : 0x00, dark ? 0x84 : 0x7A, 0xFF),
            ("systemGreenColor", dark ? 0x30 : 0x34, dark ? 0xD1 : 0xC7, dark ? 0x58 : 0x59),
            ("systemRedColor", 0xFF, dark ? 0x45 : 0x3B, dark ? 0x3A : 0x30),
            ("systemOrangeColor", 0xFF, dark ? 0x9F : 0x95, dark ? 0x0A : 0x00),
            ("systemPurpleColor", dark ? 0xBF : 0xAF, dark ? 0x5A : 0x52, dark ? 0xF2 : 0xDE),
            ("systemPinkColor", 0xFF, dark ? 0x37 : 0x2D, dark ? 0x5F : 0x55),
            ("systemTealColor", dark ? 0x40 : 0x30, dark ? 0xC8 : 0xB0, dark ? 0xE0 : 0xC7),
            ("systemIndigoColor", dark ? 0x5E : 0x58, dark ? 0x5C : 0x56, dark ? 0xE6 : 0xD6),
            ("systemYellowColor", 0xFF, dark ? 0xD6 : 0xCC, dark ? 0x0A : 0x00),
        ]
        return specs.enumerated().map { idx, item in
            CarColorEntry(
                id: "sample-\(appearance.rawValue)-\(idx)",
                name: item.0,
                colorOffset: -1,
                originalR: item.1, originalG: item.2, originalB: item.3, originalA: 0xFF,
                r: item.1, g: item.2, b: item.3, a: 0xFF
            )
        }
    }

    private static func accentSortRank(_ name: String) -> Int {
        let featured = [
            "systemBlueColor",
            "systemGreenColor",
            "systemRedColor",
            "systemOrangeColor",
            "systemPurpleColor",
            "systemPinkColor",
            "systemTealColor",
            "systemIndigoColor",
            "systemYellowColor",
        ]
        return featured.firstIndex(of: name) ?? featured.count
    }

    private static func readU32BE(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func readU16BE(_ data: Data, _ offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }
}
