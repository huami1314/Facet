// SPDX-License-Identifier: GPL-3.0-only
// Standalone Foundation regression checks. Run scripts/test-status-bar.sh on macOS.
import Foundation

@main
enum StatusBarArchiveTests {
    static func main() throws {
        try checkHiddenIcons()
        try checkTransfer()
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

    private static func checkTransfer() throws {
        let empty = StatusBarConfig()
        for (_, key) in StatusBarConfig.items {
            var saved = StatusBarConfig()
            saved.carrier = "Primary"
            saved.secondaryCarrier = "Secondary"
            saved.time = "12:00"
            saved[keyPath: key] = true
            var reset = saved
            reset[keyPath: key] = false
            precondition(reset.removesLastOverride(from: saved))
            precondition(!saved.removesLastOverride(from: empty))
        }

        var config = StatusBarConfig()
        config.carrier = "示例📱"
        config.carrierOn = true
        config.hideVPN = true
        let preset = StatusPreset(name: "日常", config: config)
        let settings = PortableSettings(version: 1, status: config, presets: [preset],
                                        preferences: ["known": false, "unknown": true])
        let data = try JSONEncoder().encode(settings)
        let imported = try PortableSettings.decode(data, archive: true, allowed: ["known"])
        precondition(imported.preferences == ["known": false])
        precondition(imported.status == config && imported.presets == [preset])
        let classic = try PortableSettings.decode(data, archive: false, allowed: [])
        precondition(!classic.status.hideVPN && !classic.presets[0].config.hideVPN)
        precondition(classic.status.carrier == config.carrier)
        let duplicate = try? PortableSettings.validated([preset, preset], archive: true)
        precondition(duplicate == nil)
        config.battery = 101
        precondition((try? config.validated(archive: true)) == nil)
        let oversized = Data(count: PortableSettings.byteLimit + 1)
        precondition((try? PortableSettings.decode(oversized, archive: true, allowed: [])) == nil)
        let unknown = PortableSettings(version: 2, status: empty, presets: [], preferences: [:])
        let newer = try JSONEncoder().encode(unknown)
        precondition((try? PortableSettings.decode(newer, archive: true, allowed: [])) == nil)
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

    private static func check(_ data: Data, primary: String?, secondary: String?) {
        guard let actual = StatusBarArchive.carrierNames(from: data) else {
            fatalError("Could not decode a valid status bar archive")
        }
        precondition(actual.primary == primary.map { String($0.prefix(64)) })
        precondition(actual.secondary == secondary.map { String($0.prefix(64)) })
    }
}
