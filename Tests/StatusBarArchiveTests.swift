// SPDX-License-Identifier: GPL-3.0-only
// Standalone Foundation regression checks. Run scripts/test-status-bar.sh on macOS.
import Foundation

@main
enum StatusBarArchiveTests {
    static func main() throws {
        try checkHiddenIcons()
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

        try checkCellularDisplay()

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
            \.hideVPN, \.hideLocation, \.hideRotationLock, \.hideAlarm, \.hideRingerSilence, \.hideQuietMode,
        ]
        let empty = StatusBarConfig()
        precondition(!empty.removesLastOverride(from: empty))
        for icon in icons {
            var saved = StatusBarConfig()
            saved[keyPath: icon] = true
            let previous = try JSONDecoder().decode(StatusBarConfig.self, from: JSONEncoder().encode(saved))
            precondition(empty.removesLastOverride(from: previous))
            precondition(!saved.removesLastOverride(from: previous))
            for remaining in icons where remaining != icon {
                var desired = empty
                desired[keyPath: remaining] = true
                precondition(!desired.removesLastOverride(from: previous))
            }
        }

        var previous = StatusBarConfig()
        previous.hideVPN = true
        var desired = StatusBarConfig()
        desired.carrierOn = true
        precondition(!desired.removesLastOverride(from: previous))
        desired.carrier = "Primary"
        desired.gsmOn = true
        desired.gsmBars = 0
        previous = desired
        previous.hideVPN = true
        precondition(!desired.removesLastOverride(from: previous))
        let data = StatusBarArchive.data(from: desired)!
        check(data, primary: "Primary", secondary: nil)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        let objects = plist["$objects"] as! [Any]
        let entries = objects.compactMap { $0 as? [String: Any] }
        precondition(!entries.contains { $0["vpnEntry"] != nil })
        precondition(entries.contains { $0["displayValue"] as? Int == 0 })
    }

    private static func checkCellularDisplay() throws {
        let legacy = Data(#"{"carrierOn":true,"carrier":"Primary"}"#.utf8)
        var config = try JSONDecoder().decode(StatusBarConfig.self, from: legacy)
        precondition(config.needsNetworkChoice && !config.hideVPN)
        precondition(StatusBarConfig().removesLastOverride(from: config))
        config.primaryNetwork = 10
        config.primaryBadge = "主"
        config.gsmBars = 2
        precondition(!config.needsNetworkChoice)
        config.secondaryCarrierOn = true
        config.secondaryCarrier = "Secondary"
        precondition(config.needsNetworkChoice)
        config.secondaryNetwork = 9
        config.secondaryBadge = "副"
        config.secondaryGsmBars = 3
        let saved = try JSONEncoder().encode(config)
        let restored = try JSONDecoder().decode(StatusBarConfig.self, from: saved)
        precondition(restored == config && !restored.needsNetworkChoice)

        let dual = StatusBarArchive.data(from: restored)!
        let plist = try PropertyListSerialization.propertyList(from: dual, format: nil) as! [String: Any]
        let objects = plist["$objects"] as! [Any]
        let entries = objects.compactMap { $0 as? [String: Any] }.filter { $0["badgeString"] != nil }
        precondition(entries.count == 2)
        precondition(entries.map { $0["type"] as! Int } == [10, 9])
        precondition(entries.map { $0["displayValue"] as! Int } == [2, 3])
        precondition(objects.compactMap { $0 as? String }.contains("主"))
        precondition(objects.compactMap { $0 as? String }.contains("副"))

        // An inactive SIM's saved choices must never create its own override.
        config.secondaryCarrierOn = false
        config.primaryNetwork = 0
        precondition(!config.needsNetworkChoice)
        let single = StatusBarArchive.data(from: config)!
        let decoded = try PropertyListSerialization.propertyList(from: single, format: nil) as! [String: Any]
        let items = decoded["$objects"] as! [Any]
        precondition(!items.compactMap { $0 as? [String: Any] }.contains { $0["secondaryCellularEntry"] != nil })

        for mask in 0..<256 {
            config.carrierOn = mask & 1 != 0
            config.secondaryCarrierOn = mask & 2 != 0
            config.hideVPN = mask & 4 != 0
            config.hideLocation = mask & 8 != 0
            config.hideRotationLock = mask & 16 != 0
            config.hideAlarm = mask & 32 != 0
            config.hideRingerSilence = mask & 64 != 0
            config.hideQuietMode = mask & 128 != 0
            let data = StatusBarArchive.data(from: config)!
            precondition(StatusBarArchive.summary(from: data)?.hasVPNEntry == config.hideVPN)
        }
    }

    private static func check(_ data: Data, primary: String?, secondary: String?) {
        guard let actual = StatusBarArchive.carrierNames(from: data) else {
            fatalError("Could not decode a valid status bar archive")
        }
        precondition(actual.primary == primary.map { String($0.prefix(64)) })
        precondition(actual.secondary == secondary.map { String($0.prefix(64)) })
    }
}
