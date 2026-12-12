// SPDX-License-Identifier: GPL-3.0-only
// Local filesystem fixtures only. The shim and image renderer are test doubles.
import Foundation

let fm = FileManager.default
let suite = "FacetTests." + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suite)!
let fixture = fm.temporaryDirectory.appendingPathComponent(suite)
try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
defer {
    try? fm.removeItem(at: fixture)
    testDefaults.removePersistentDomain(forName: suite)
}

func L(_ value: String) -> String {
    value
}

struct FacetLog {
    static let shared = FacetLog()
    func append(_ value: String) {}
}

enum Hotd0g {
    static var saved: [String: Data] = [:]
    static var removed: [String] = []
    static var mismatch = false
    static func grant(_ path: String) throws {}
    static func isLocked(_ path: String) -> Bool? {
        false
    }
    static func readOptional(_ path: String) throws -> Data? {
        mismatch ? nil : saved[path]
    }
    static func write(_ path: String, _ data: Data) throws {
        saved[path] = data
    }
    static func writeCreating(_ path: String, _ data: Data) throws {
        saved[path] = data
    }
    static func remove(_ path: String) throws {
        removed.append(path)
    }
}

struct WalletCard {
    let id = "card"
    let displayName = "Test"
}

struct UIImage {
    let data: Data
    init?(data: Data) {
        self.data = data
    }
}

enum Skins {
    static func png(from image: UIImage, size: CGSize) -> Data? {
        image.data
    }
    static func pdf(from image: UIImage) -> Data {
        image.data
    }
}

func file(_ name: String) -> URL {
    fixture.appendingPathComponent(name)
}
func put(_ name: String, _ bytes: Data) throws {
    try fm.createDirectory(at: file(name).deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: file(name))
}
func plist(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}
var failures = 0
var checks = 0
func check(_ condition: Bool, _ title: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL", title)
    }
}
func rejects(_ title: String, _ action: () throws -> Void) {
    do {
        try action()
        check(false, title)
    } catch {
        check(true, title)
    }
}

let log: (String) -> Void = { _ in }
let old = Data("old".utf8)
let new = Data("new".utf8)
let prefs = PlistStore.shared
let domain = PlistDomain.springboard
let path = "Preferences/" + domain.fileName
try put(path, old)
rejects("corrupt preferences") {
    try prefs.write(domain, changes: ["one":true], log: log)
}
check(try Data(contentsOf: file(path)) == old, "preserve corrupt file")
try put(path, try plist(["one":false, "other":true]))
try prefs.write(domain, changes: ["one":true, "new":true], log: log)
try prefs.write(domain, changes: ["one":nil], log: log)
try put(path, try plist(["other":false, "new":true]))
try prefs.restore(domain, log: log)
let restored = prefs.dictionary(for: domain)
check(restored["one"] as? Bool == false, "preserve explicit false")
check(restored["other"] as? Bool == false, "preserve external change")
check(restored["new"] == nil && !prefs.hasBackup(domain), "remove new keys")
try put(path, try plist([1,2]))
rejects("array preferences") {
    try prefs.write(domain, changes: ["one":true], log: log)
}

let status = StatusBarStore.shared
let classic = "Facet/StatusBarBackup/statusBarOverrides"
let archive = "Facet/StatusBarBackup/StatusBarOverrides.archive"
let classicPath = file("SpringBoard/statusBarOverrides").path
try put(classic, old)
try put(archive, old)
try status.restore(log: log)
check(Hotd0g.removed == [classicPath, "archive"], "remove both status formats")
check(Hotd0g.saved.isEmpty, "never replay stale status backups")
check(!status.hasBackup, "discard stale backups")

for useArchive in [true, false] {
    status.usesArchive = useArchive
    let active = useArchive ? "archive" : classicPath
    let backup = file(useArchive ? archive : classic)
    try put(useArchive ? archive : classic, old)
    Hotd0g.removed = []
    // Simulate a removal that returned success but left the file in place.
    Hotd0g.saved[active] = new
    rejects("status removal readback mismatch") {
        try status.restoreActiveOverride(log: log)
    }
    check(fm.fileExists(atPath: backup.path), "retain backup on failed removal")
    Hotd0g.saved[active] = nil
    try status.restoreActiveOverride(log: log)
    check(Hotd0g.removed == [active, active], "retry only the active format")
    check(!fm.fileExists(atPath: backup.path), "discard active backup after verification")
}

let tones = ToneStore.shared
for spec in tones.files where !spec.optional {
    try put("Facet/ToneBackups/" + spec.name, old)
}
try tones.restore(log: log)
check(Hotd0g.saved[tones.files[0].systemPath] == old, "original tone")
Hotd0g.mismatch = true
rejects("tone readback mismatch") {
    try tones.restore(log: log)
}
Hotd0g.mismatch = false
try fm.removeItem(at: file("Facet/ToneBackups/" + tones.files.last!.name))
rejects("partial tone backup") {
    try tones.restore(log: log)
}

let wallet = CardStore.shared
let front = "card.pkpass/background.png"
let back = "card.pkpass/strip.png"
try put(front, old)
try put(back, old)
try put("card.cache/Preview", old)
let result = try wallet.apply(pngData: new, to: WalletCard(), log: log)
let savedCard = wallet.backups().first!
check(wallet.backupArtwork(savedCard) == old, "preview reads original artwork")
check(try Data(contentsOf: file(front)) == new, "preview leaves current card untouched")
let backup = "CardFace/Backups/" + result.backupID! + "/files/skin__strip.png"
try fm.removeItem(at: file(backup))
rejects("missing second artwork") {
    try wallet.restore(backupID: result.backupID!, log: log)
}
check(try Data(contentsOf: file(front)) == new, "first artwork unchanged")
try put(backup, old)
try wallet.restore(backupID: result.backupID!, log: log)
check(try Data(contentsOf: file(front)) == old, "wallet restore")
check(try Data(contentsOf: file("card.cache/Preview")) == old, "cache restore")
check(!fm.fileExists(atPath: file("card.cache/FrontFace").path), "new cache removed")

let icons = IconThemeStore.shared
let layout = try plist(["iconLists":[["app.test"]]])
try put("SpringBoard/IconState.plist", layout)
let record = try icons.apply(bundleID: "app.test", title: "Test", iconPNG: new, hideOriginal: true, log: log)
let clip = file("WebClips/" + record.webclipID + ".webclip")
let desired = "Facet/IconTheme/Backups/DesiredIconState.plist"
try put(desired, old)
rejects("bad secondary layout") {
    try icons.restoreAll(log: log)
}
check(fm.fileExists(atPath: clip.path), "retain clip")
check(icons.loadRecords().count == 1, "retain records")
try fm.removeItem(at: file(desired))
try icons.restoreAll(log: log)
check(try Data(contentsOf: file("SpringBoard/IconState.plist")) == layout, "layout restore")
check(icons.loadRecords().isEmpty && !fm.fileExists(atPath: clip.path), "clip cleanup")

// Simulate a cache failure after the artwork write. The manifest must already exist.
wallet.deleteBackup(backupID: result.backupID!)
check(wallet.backupArtwork(savedCard) == nil, "deleted backup has no preview")
let initialCount = wallet.backups().count
let blocked = file("card.cache/FrontFace")
var injected = false
rejects("cache write interrupted") {
    _ = try wallet.apply(pngData: new, to: WalletCard()) { message in
        if message.hasPrefix("已写入") {
            do {
                try fm.createDirectory(at: blocked, withIntermediateDirectories: true)
                injected = true
            } catch {
                fatalError("Could not create cache fixture")
            }
        }
    }
}
check(injected, "interruption reached")
check(wallet.backups().count == initialCount + 1, "published manifest survived")
try fm.removeItem(at: blocked)
if let latest = wallet.backups().first {
    try wallet.restore(backupID: latest.id, log: log)
}
check(try Data(contentsOf: file(front)) == old, "restore after partial write")

let single = try icons.apply(bundleID: "app.test", title: "Retry", iconPNG: new, hideOriginal: true, log: log)
let singleClip = file("WebClips/" + single.webclipID + ".webclip")
try put("SpringBoard/DesiredIconState.plist", old)
rejects("corrupt live secondary layout") {
    try icons.restore(single, log: log)
}
check(fm.fileExists(atPath: singleClip.path), "retain single icon")
try fm.removeItem(at: file("SpringBoard/DesiredIconState.plist"))
if fm.fileExists(atPath: singleClip.path) {
    try fm.removeItem(at: singleClip)
}
if let pending = icons.loadRecords().first {
    try icons.restore(pending, log: log)
}
check(icons.loadRecords().isEmpty, "retry cleanup after missing clip")

try put("Facet/IconTheme/records.json", old)
rejects("unreadable icon records") {
    try icons.restoreAll(log: log)
}
check(try Data(contentsOf: file("Facet/IconTheme/records.json")) == old, "preserve icon records")

testDefaults.set([domain.rawValue: ["legacy"]], forKey: "Facet.prefs.written.v1")
try put(path, try plist(["legacy":true, "existing":true]))
try prefs.write(domain, changes: ["legacy":false, "existing":nil], log: log)
try prefs.restore(domain, log: log)
let migrated = prefs.dictionary(for: domain)
check(migrated["legacy"] == nil, "legacy removal")
check(migrated["existing"] as? Bool == true, "new snapshot alongside legacy")
try prefs.write(domain, changes: ["existing":nil], log: log)
try put(path, old)
rejects("restore rejected corrupt domain") {
    try prefs.restore(domain, log: log)
}
check(prefs.hasBackup(domain), "preserve snapshot on failure")
try put(path, try plist([String:Bool]()))
try prefs.restore(domain, log: log)
check(prefs.dictionary(for: domain)["existing"] as? Bool == true, "restore retry")

// Reapplying an icon with the opposite mode must not duplicate or lose a slot.
try fm.removeItem(at: file("Facet/IconTheme/records.json"))
let appID = "app.test"
let livePath = "SpringBoard/IconState.plist"
func iconIDs() throws -> [String] {
    let url = file(livePath)
    let value = try StoredFile.dictionary(Data(contentsOf: url), at: url)
    return (value["iconLists"] as! [[String]]).flatMap { $0 }
}

func theme(_ hide: Bool) throws -> ThemedIconRecord {
    try icons.apply(bundleID: appID, title: "Test", iconPNG: new, hideOriginal: hide, log: log)
}

for first in [true, false] {
    try put(livePath, try plist(["iconLists": [[appID, "app.other"]]]))
    let initial = try theme(first)
    let changed = try theme(!first)
    let repeated = try theme(!first)
    check(initial.webclipID == changed.webclipID, "reuse clip")
    let expected = first ? [appID, "app.other", changed.webclipID] : [changed.webclipID, "app.other"]
    check(try iconIDs() == expected, "toggle and reapply")
    try icons.restore(repeated, log: log)
    check(try iconIDs() == [appID, "app.other"], "restore after mode switch")
}

try put(livePath, try plist(["iconLists": [["app.other"]]]))
let libraryOnly = try theme(true)
try icons.restore(libraryOnly, log: log)
check(try iconIDs() == ["app.other"], "App Library only")

var folder: IconLayout.Layout = [
    "buttonBar": ["app.other"],
    "iconLists": [[["displayName": appID, "iconLists": [[appID]]]]],
]
check(IconLayout.update(&folder, bundle: appID, clip: "clip", wasReplaced: false, hideOriginal: true),
      "nested folder")
check(!IconLayout.contains(appID, in: folder), "ignore folder name")
folder["buttonBar"] = ["app.recent"]
_ = IconLayout.update(&folder, bundle: appID, clip: "clip", wasReplaced: true, hideOriginal: nil)
check(IconLayout.contains(appID, in: folder) && IconLayout.contains("app.recent", in: folder),
      "preserve later Dock edits")
check(IconLayout.validBundleID("com.apple.Maps"), "theme filename")
check(!IconLayout.validBundleID("com..invalid") && !IconLayout.validBundleID("no-id"), "invalid theme names")

// Simulate a records commit failure after a successful first batch item.
try put(livePath, try plist(["iconLists": [[appID, "app.other"]]]))
let retained = try theme(true)
let savedRecords = file("Facet/IconTheme/records.json")
let originalRecords = try Data(contentsOf: savedRecords)
let beforeBatch = try iconIDs()
let clipsBefore = try fm.contentsOfDirectory(atPath: file("WebClips").path).sorted()
rejects("record commit failure") {
    _ = try icons.apply(bundleID: "app.other", title: "Next", iconPNG: new, hideOriginal: true) { message in
        if message.contains(".webclip/Info.plist") {
            do {
                try fm.removeItem(at: savedRecords)
                try fm.createDirectory(at: savedRecords, withIntermediateDirectories: true)
            } catch {
                fatalError("Could not inject a record commit failure")
            }
        }
    }
}
check(try iconIDs() == beforeBatch, "restore layout after failed commit")
let clipsAfter = try fm.contentsOfDirectory(atPath: file("WebClips").path).sorted()
check(clipsAfter == clipsBefore, "failed batch item removed")
try fm.removeItem(at: savedRecords)
try originalRecords.write(to: savedRecords)
try icons.restore(retained, log: log)
check(try iconIDs() == [appID, "app.other"], "successful first batch item remains restorable")

print(checks, "checks,", failures, "failures")
if failures > 0 {
    exit(1)
}
