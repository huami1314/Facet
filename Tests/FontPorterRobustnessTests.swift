// SPDX-License-Identifier: GPL-3.0-only
// Standalone macOS checks for SystemFontPorter on malformed / untrusted fonts.
// Run scripts/test-font-porter.sh.
import Foundation

@main enum FontPorterRobustnessTests {
    private static func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    private static func be32(_ v: Int) -> [UInt8] {
        [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    }

    private static func sfnt(tables: [(String, [UInt8])]) -> Data {
        var bytes = be32(0x00010000) + be16(tables.count) + be16(0) + be16(0) + be16(0)
        let dirSize = 12 + tables.count * 16
        var body: [UInt8] = []
        for (tag, data) in tables {
            bytes += Array(tag.utf8) + be32(0) + be32(dirSize + body.count) + be32(data.count)
            body += data
        }
        return Data(bytes + body)
    }

    private static let options = SystemFontPorter.PortOptions(
        postScriptNames: [".SFUI-Regular"], styleNames: ["Regular"], family: ".SF UI",
        singleFace: false, matchMetrics: false)

    /// Small deterministic generator so a regression is reproducible.
    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func bytes(_ count: Int) -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(count)
            while out.count < count { out.append(UInt8(truncatingIfNeeded: next())) }
            return out
        }
    }

    private static func exercise(_ data: Data) {
        _ = SystemFontPorter.coverage(data)
        _ = SystemFontPorter.preferredChineseFaceIndex(data)
        _ = SystemFontPorter.extractFace(data, index: 0)
        _ = SystemFontPorter.faceCount(data)
        _ = SystemFontPorter.firstFaceOffset(data)
        _ = SystemFontPorter.layoutPinyinFace(data, boxAscent: 800, boxDescent: 200)
        _ = SystemFontPorter.port(data, options: options)
    }

    static func main() {
        // Empty and shorter-than-header inputs.
        exercise(Data())
        exercise(Data([0, 1, 2]))
        exercise(Data("ttcf".utf8))

        // TTC with an absurd face count / face offsets.
        var huge = Data("ttcf".utf8)
        huge.append(contentsOf: be32(0x10000) + be32(0xFFFF_FFFF) + be32(0x4141_4141))
        huge.append(Data(repeating: 0x41, count: 64))
        _ = SystemFontPorter.preferredChineseFaceIndex(huge)
        _ = SystemFontPorter.extractFace(huge, index: 0)
        _ = SystemFontPorter.firstFaceOffset(huge)
        _ = SystemFontPorter.coverage(huge)

        // sfnt whose first table record points beyond EOF.
        var beyond = [UInt8](sfnt(tables: [("head", Array(repeating: 0, count: 54))]))
        let offField = 12 + 8
        beyond[offField] = 0xff; beyond[offField + 1] = 0xff
        beyond[offField + 2] = 0xff; beyond[offField + 3] = 0x00
        exercise(Data(beyond))

        // cmap format 12 claiming 0xFFFFFFFF groups.
        var cmap12: [UInt8] = be16(0) + be16(1) + be16(3) + be16(10) + be32(12 + 4)
        cmap12 += be16(12) + be16(0) + be32(0) + be32(0xFFFF_FFFF) + Array(repeating: 0, count: 8)
        exercise(sfnt(tables: [("cmap", cmap12)]))

        // cmap format 4 claiming 0xFFFE segments.
        var cmap4: [UInt8] = be16(0) + be16(1) + be16(3) + be16(1) + be32(12 + 4)
        cmap4 += be16(4) + be16(0) + be16(0) + be16(0xFFFE) + be16(0) + be16(0) + be16(0)
        cmap4 += Array(repeating: 0, count: 8)
        exercise(sfnt(tables: [("cmap", cmap4)]))

        // Truncated sfnt at every byte offset.
        let full = sfnt(tables: [
            ("head", Array(repeating: 1, count: 54)),
            ("maxp", Array(repeating: 2, count: 32)),
            ("cmap", Array(repeating: 3, count: 64)),
            ("name", Array(repeating: 4, count: 20)),
        ])
        for cut in 0..<full.count {
            exercise(full.prefix(cut))
        }

        // Deterministic random buffers of assorted sizes.
        var rng = SplitMix64(state: 0xFACE_FEED)
        for size in [0, 1, 2, 3, 4, 8, 11, 12, 13, 16, 64, 256, 1024] {
            for _ in 0..<30 { exercise(Data(rng.bytes(size))) }
        }

        print("Font porter robustness checks passed")
    }
}
