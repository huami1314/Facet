// SPDX-License-Identifier: GPL-3.0-only
// Standalone Foundation regression checks. Run scripts/test-status-bar.sh on macOS.
import Foundation

@main
enum StatusBarArchiveTests {
    static func main() throws {
        try checkHiddenIcons()
        try checkCellularBadges()
        let names: [String?] = ["Primary", "电信🌏", String(repeating: "星", count: 70), nil]
        let bars: [Int?] = [nil, 0, 4]
        for primary in names {
            for secondary in names {
                for count in bars {
                    let data = StatusBarArchive.data(
                        primaryCarrier: primary,
                        secondaryCarrier: secondary,
                        primaryBars: count,
                        secondaryBars: count
                    )!
                    check(data, primary: primary, secondary: secondary)
                }
            }
        }

        // Mixed archives should not require unarchiving unrelated system classes.
        var config = StatusBarConfig()
        config.secondaryCarrierOn = true
        config.secondaryCarrier = "Secondary"
        config.batteryOn = true
        config.wifiOn = true
        config.timeOn = true
        config.time = "12:34"
        let mixed = StatusBarArchive.data(from: config)!
        check(mixed, primary: nil, secondary: config.secondaryCarrier)

        let plist = try PropertyListSerialization.propertyList(from: mixed, format: nil)
        let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        check(xml, primary: nil, secondary: config.secondaryCarrier)
        precondition(StatusBarArchive.carrierNames(from: Data("invalid".utf8)) == nil)
        print("Status bar archive checks passed")
    }

    private static func checkHiddenIcons() throws {
        let icons: [WritableKeyPath<StatusBarConfig, Bool>] = [
            \.hideVPN, \.hideLocation, \.hideRotationLock, \.hideAlarm, \.hideRingerSilence, \.hideQuietMode, \.hideBluetooth,
        ]
        let empty = StatusBarConfig()
        precondition(!empty.restoresLastHiddenIcon(from: empty))
        for icon in icons {
            var saved = StatusBarConfig()
            saved[keyPath: icon] = true
            let previous = try JSONDecoder().decode(StatusBarConfig.self, from: JSONEncoder().encode(saved))
            precondition(empty.restoresLastHiddenIcon(from: previous))
            precondition(!saved.restoresLastHiddenIcon(from: previous))
            for remaining in icons where remaining != icon {
                var desired = empty
                desired[keyPath: remaining] = true
                precondition(!desired.restoresLastHiddenIcon(from: previous))
            }
        }

        var previous = StatusBarConfig()
        previous.hideVPN = true
        var desired = StatusBarConfig()
        desired.carrierOn = true
        precondition(!desired.restoresLastHiddenIcon(from: previous))
        desired.carrier = "Primary"
        desired.gsmOn = true
        desired.gsmBars = 0
        previous = desired
        previous.hideVPN = true
        precondition(!desired.restoresLastHiddenIcon(from: previous))
        let data = StatusBarArchive.data(from: desired)!
        check(data, primary: "Primary", secondary: nil)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        let objects = plist["$objects"] as! [Any]
        let entries = objects.compactMap { $0 as? [String: Any] }
        precondition(!entries.contains { $0["vpnEntry"] != nil })
        precondition(entries.contains { $0["displayValue"] as? Int == 0 })
        precondition(entries.contains { $0["type"] as? Int == 10 })

        // Verify cellular network type encoding and clamping (0...15).
        for (raw, expected) in [(-1, 0), (0, 0), (5, 5), (10, 10), (15, 15), (99, 15)] {
            var cfg = StatusBarConfig()
            cfg.carrierOn = true
            cfg.carrier = "Facet"
            cfg.cellularType = raw
            let d = StatusBarArchive.data(from: cfg)!
            let p = try PropertyListSerialization.propertyList(from: d, format: nil) as! [String: Any]
            let objs = (p["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
            precondition(objs.contains { $0["type"] as? Int == expected && $0["displayValue"] != nil })
        }

        // Verify Bluetooth entry encodes exact STStatusBarDataBluetoothEntry subclass.
        var bt = StatusBarConfig()
        bt.hideBluetooth = true
        let btData = StatusBarArchive.data(from: bt)!
        let btPlist = try PropertyListSerialization.propertyList(from: btData, format: nil) as! [String: Any]
        let btObjs = (btPlist["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
        precondition(btObjs.contains { $0["$classname"] as? String == "STStatusBarDataBluetoothEntry" })
        precondition(btObjs.contains { $0["bluetoothEntry"] != nil })
        precondition(btObjs.contains { $0["state"] as? Int == 0 && $0["batteryEntry"] != nil && $0["enabled"] as? Bool == false })
    }

    private static func checkCellularBadges() throws {
        // Primary & secondary custom labels + 64-char truncation round-trip.
        let longBadge = String(repeating: "B", count: 70)
        var dual = StatusBarConfig()
        dual.carrierOn = true
        dual.carrier = "遠傳電信"
        dual.carrierBadgeOn = true
        dual.carrierBadge = "T"
        dual.secondaryCarrierOn = true
        dual.secondaryCarrier = "中国联通"
        dual.secondaryCarrierBadgeOn = true
        dual.secondaryCarrierBadge = longBadge
        let dualData = StatusBarArchive.data(from: dual)!
        let dualNames = StatusBarArchive.carrierNames(from: dualData)!
        let dualBadges = StatusBarArchive.cellularBadges(from: dualData)!
        precondition(dualNames.primary == "遠傳電信")
        precondition(dualNames.secondary == "中国联通")
        precondition(dualBadges.primary == "T")
        precondition(dualBadges.secondary == String(longBadge.prefix(64)))

        // Non-ASCII SIM badge round-trip.
        var cjk = StatusBarConfig()
        cjk.carrierBadgeOn = true
        cjk.carrierBadge = "主"
        let cjkData = StatusBarArchive.data(from: cjk)!
        precondition(cjk.hasAnyArchiveOverride)
        precondition(StatusBarArchive.cellularBadges(from: cjkData)?.primary == "主")
        precondition(StatusBarArchive.carrierNames(from: cjkData)?.primary == nil)

        // Empty badge with badge toggle enabled hides the label and still counts as an archive override.
        var hideBadge = StatusBarConfig()
        hideBadge.carrierBadgeOn = true
        hideBadge.carrierBadge = ""
        precondition(hideBadge.hasAnyArchiveOverride)
        let hideData = StatusBarArchive.data(from: hideBadge)!
        let hidePlist = try PropertyListSerialization.propertyList(from: hideData, format: nil) as! [String: Any]
        let hideObjs = (hidePlist["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
        precondition(hideObjs.contains { $0["cellularEntry"] != nil })
        precondition(!hideObjs.contains { $0["secondaryCellularEntry"] != nil })
        precondition(StatusBarArchive.cellularBadges(from: hideData)?.primary == nil)

        // Backwards compatibility: carrierOn without carrierBadgeOn leaves badgeString nil.
        var carrierOnly = StatusBarConfig()
        carrierOnly.carrierOn = true
        carrierOnly.carrier = "Primary"
        let carrierOnlyData = StatusBarArchive.data(from: carrierOnly)!
        let carrierOnlyPlist = try PropertyListSerialization.propertyList(from: carrierOnlyData, format: nil) as! [String: Any]
        let carrierOnlyObjs = (carrierOnlyPlist["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
        precondition(!carrierOnlyObjs.contains { $0["secondaryCellularEntry"] != nil })
        precondition(StatusBarArchive.cellularBadges(from: carrierOnlyData)?.primary == nil)

        // Codable round-trip and legacy `{}` JSON decoding.
        let encoded = try JSONEncoder().encode(dual)
        let decoded = try JSONDecoder().decode(StatusBarConfig.self, from: encoded)
        precondition(decoded == dual)
        let legacyDecoded = try JSONDecoder().decode(StatusBarConfig.self, from: Data("{}".utf8))
        precondition(legacyDecoded == StatusBarConfig())

        // Badge overrides must prevent restoresLastHiddenIcon from deleting the archive.
        var prevHidden = StatusBarConfig()
        prevHidden.hideVPN = true
        precondition(!hideBadge.restoresLastHiddenIcon(from: prevHidden))
        var secBadge = StatusBarConfig()
        secBadge.secondaryCarrierBadgeOn = true
        secBadge.secondaryCarrierBadge = "H"
        precondition(!secBadge.restoresLastHiddenIcon(from: prevHidden))
    }

    private static func check(_ data: Data, primary: String?, secondary: String?) {
        guard let actual = StatusBarArchive.carrierNames(from: data) else {
            fatalError("Could not decode a valid status bar archive")
        }
        precondition(actual.primary == primary.map { String($0.prefix(64)) })
        precondition(actual.secondary == secondary.map { String($0.prefix(64)) })
    }
}
