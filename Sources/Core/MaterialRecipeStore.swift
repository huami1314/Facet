// SPDX-License-Identifier: GPL-3.0-only
//
//  MaterialRecipeStore.swift
//  Generates .materialrecipe / .visualstyleset binary plists (preserving exact
//  target byte size when available) and holds desktop UI surface presets.
//

import Foundation
import SwiftUI
import UIKit

enum MaterialSurfaceTarget: String, CaseIterable, Identifiable {
    case dock
    case folder
    case folderBlur
    case ccModules
    case ccBackground
    case appSwitcher
    case notifications
    case notificationShadow
    case appLibrary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dock: return L("Dock")
        case .folder: return L("Folder Background")
        case .folderBlur: return L("Folder Expanded Blur")
        case .ccModules: return L("Control Center Modules")
        case .ccBackground: return L("Control Center Background")
        case .appSwitcher: return L("App Switcher Backdrop")
        case .notifications: return L("Notification Banner")
        case .notificationShadow: return L("Notification Shadow")
        case .appLibrary: return L("App Library Pod")
        }
    }

    var systemIcon: String {
        switch self {
        case .dock: return "dock.rectangle"
        case .folder: return "folder"
        case .folderBlur: return "folder.circle"
        case .ccModules: return "switch.2"
        case .ccBackground: return "square.grid.2x2"
        case .appSwitcher: return "apps.iphone"
        case .notifications: return "platter.filled.top.iphone"
        case .notificationShadow: return "shadow"
        case .appLibrary: return "square.stack"
        }
    }

    var alphaMultiplier: Double {
        switch self {
        case .ccModules: return 0.8
        case .ccBackground, .notificationShadow, .notifications, .folder, .folderBlur: return 1.0
        case .dock, .appSwitcher, .appLibrary: return 0.3
        }
    }

    /// Control Center's background uses CoreMaterial's plain tint path;
    /// other surfaces use the color-matrix filtering path.
    var plainTint: Bool { self == .ccBackground }

    var targetPaths: [String] {
        switch self {
        case .dock:
            return [
                "/System/Library/PrivateFrameworks/CoreMaterial.framework/dockDark.materialrecipe",
                "/System/Library/PrivateFrameworks/CoreMaterial.framework/dockLight.materialrecipe",
            ]
        case .folder:
            return [
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderDark.materialrecipe",
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderLight.materialrecipe",
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderDarkSimplified.materialrecipe",
            ]
        case .folderBlur:
            return [
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderExpandedBackgroundHome.materialrecipe",
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderExpandedBackgroundHomeSimplified.materialrecipe",
                // iOS 27 added a distinct recipe (effect==2) for the expanded
                // folder background over an app, consumed by
                // -[SBFolderControllerBackgroundView currentEffectMaterialRecipeNameForHighQualityBlur:].
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/folderExpandedBackgroundApp.materialrecipe",
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/homeScreenOverlay.materialrecipe",
            ]
        case .ccModules:
            return ["/System/Library/PrivateFrameworks/CoreMaterial.framework/modules.materialrecipe"]
        case .ccBackground:
            // modulesBackground.materialrecipe has no consumer on iOS 27
            // (24A446) — the live Control Center background recipe moved to
            // ControlCenterUIKit's overlayBackground. Keep the old path for
            // older builds; the new one is what actually clears on iOS 27.
            return [
                "/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/overlayBackground.materialrecipe",
                "/System/Library/PrivateFrameworks/CoreMaterial.framework/modulesBackground.materialrecipe",
            ]
        case .appSwitcher:
            return [
                "/System/Library/PrivateFrameworks/SpringBoard.framework/homeScreenBackdrop-application.materialrecipe",
                "/System/Library/PrivateFrameworks/SpringBoard.framework/homeScreenBackdrop-switcher.materialrecipe",
            ]
        case .notifications:
            return [
                "/System/Library/PrivateFrameworks/CoreMaterial.framework/plattersDark.materialrecipe",
                "/System/Library/PrivateFrameworks/CoreMaterial.framework/platters.materialrecipe",
            ]
        case .notificationShadow:
            return [
                "/System/Library/PrivateFrameworks/PlatterKit.framework/platterVibrantShadowDark.visualstyleset",
                "/System/Library/PrivateFrameworks/PlatterKit.framework/platterVibrantShadowLight.visualstyleset",
            ]
        case .appLibrary:
            return [
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/podBackgroundViewDark.visualstyleset",
                "/System/Library/PrivateFrameworks/SpringBoardHome.framework/podBackgroundViewLight.visualstyleset",
            ]
        }
    }
}

enum MaterialRecipeBuilder {
    enum BuilderError: LocalizedError {
        case serializationFailed
        case sizeMismatch(expected: Int, actual: Int)

        var errorDescription: String? {
            switch self {
            case .serializationFailed:
                return L("Unable to serialize material recipe property list")
            case .sizeMismatch(let expected, let actual):
                return String(format: L("Size mismatch (expected %d bytes, built %d bytes)"), expected, actual)
            }
        }
    }

    static func buildRecipe(
        for target: MaterialSurfaceTarget,
        color: Color,
        blurRadius: Double,
        matchingSize: Int?,
        original: Data? = nil
    ) throws -> Data {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)

        var plist: [String: Any] = [:]
        if let original,
           let object = try? PropertyListSerialization.propertyList(
            from: original, options: [], format: nil),
           let parsed = object as? [String: Any] {
            plist = parsed
        }
        var base = plist["baseMaterial"] as? [String: Any] ?? [:]
        var filtering = base["materialFiltering"] as? [String: Any] ?? [:]
        let clampedBlur = Double(min(max(blurRadius.isFinite ? blurRadius : 0, 0), 100))
        let clampedAlpha = Double(min(max(a * target.alphaMultiplier, 0), 1))
        let rr = Double(min(max(r, 0), 1))
        let gg = Double(min(max(g, 0), 1))
        let bb = Double(min(max(b, 0), 1))

        filtering["blurRadius"] = target.plainTint ? Int(round(clampedBlur)) : clampedBlur
        if target.plainTint {
            base["materialFiltering"] = filtering
            base["tinting"] = [
                "tintAlpha": clampedAlpha,
                "tintColor": [
                    "alpha": 1.0,
                    "red": rr,
                    "green": gg,
                    "blue": bb,
                ],
            ]
        } else {
            let k = 1.0 - clampedAlpha
            filtering["colorMatrix"] = [
                "m11": k, "m12": 0, "m13": 0, "m14": 0, "m15": clampedAlpha * rr,
                "m21": 0, "m22": k, "m23": 0, "m24": 0, "m25": clampedAlpha * gg,
                "m31": 0, "m32": 0, "m33": k, "m34": 0, "m35": clampedAlpha * bb,
                "m41": 0, "m42": 0, "m43": 0, "m44": 1, "m45": 0,
            ]
            base["materialFiltering"] = filtering
            base.removeValue(forKey: "tinting")
        }
        plist["baseMaterial"] = base

        if target == .ccModules {
            plist["styles"] = [
                "fill": "moduleFill",
                "stroke": "moduleStroke",
            ]
            plist["materialSettingsVersion"] = 2
        }

        if let expectedSize = matchingSize, expectedSize > 0 {
            return try padBinaryPlist(plist, toExactSize: expectedSize)
        }

        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .binary,
            options: 0
        ) else {
            throw BuilderError.serializationFailed
        }
        return data
    }

    private static func numeric(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        return nil
    }

    /// True when a recipe is the transparent/zero-blur state that the
    /// "Disabled" presets write. Used to rehydrate the UI from the real files
    /// instead of guessing from in-memory state.
    static func isTransparentRecipe(_ data: Data) -> Bool {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = object as? [String: Any],
              let base = root["baseMaterial"] as? [String: Any],
              let filtering = base["materialFiltering"] as? [String: Any],
              let blur = numeric(filtering["blurRadius"]) else { return false }
        if blur > 0.001 { return false }
        if let tinting = base["tinting"] as? [String: Any],
           let alpha = numeric(tinting["tintAlpha"]), alpha <= 0.001 {
            return true
        }
        if let matrix = filtering["colorMatrix"] as? [String: Any],
           let r = numeric(matrix["m15"]),
           let g = numeric(matrix["m25"]),
           let b = numeric(matrix["m35"]) {
            return abs(r) <= 0.001 && abs(g) <= 0.001 && abs(b) <= 0.001
        }
        return false
    }

    /// Lara's ColorSwapManager.setColor for visual stylesets. Unlike
    /// dirtyZero, this keeps the original plist structure and replaces its
    /// filtering/tinting values instead of invalidating the whole file.
    static func buildClearedVisualStyleSet(original: Data) throws -> Data {
        guard var plist = try PropertyListSerialization.propertyList(
            from: original, options: [], format: nil) as? [String: Any] else {
            throw BuilderError.serializationFailed
        }
        plist["materialSettingsVersion"] = nil
        plist["visualStyleSetVersion"] = nil
        plist["MdC"] = nil

        // SpringBoard Customizer uses .gray.opacity(0), blur 0.
        let tinting: [String: Any] = [
            "tintAlpha": 0.0,
            "tintColor": [
                "alpha": 0.0,
                "red": 0.5,
                "green": 0.5,
                "blue": 0.5,
            ],
        ]
        let filtering: [String: Any] = [
            "blurRadius": 0,
            "tinting": tinting,
        ]

        func changeValue(_ dict: [String: Any], key: String, newName: String, value: Any) -> [String: Any] {
            var result = dict
            for (name, oldValue) in dict {
                if name == key {
                    result[name] = nil
                    result[newName] = value
                } else if let child = oldValue as? [String: Any] {
                    result[name] = changeValue(child, key: key, newName: newName, value: value)
                }
            }
            return result
        }
        plist = changeValue(plist, key: "blurRadius", newName: "blurRadius", value: 0)
        plist = changeValue(plist, key: "materialFiltering", newName: "materialFiltering", value: filtering)
        plist = changeValue(plist, key: "filtering", newName: "tinting", value: tinting)
        return try padBinaryPlist(plist, toExactSize: original.count)
    }

    static func isClearedVisualStyleSet(_ data: Data) -> Bool {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: Any] else { return false }
        func cleared(_ dict: [String: Any]) -> Bool {
            if let tinting = dict["tinting"] as? [String: Any],
               let alpha = numeric(tinting["tintAlpha"]), alpha <= 0.001,
               let filtering = dict["materialFiltering"] as? [String: Any],
               let blur = numeric(filtering["blurRadius"]), blur <= 0.001 {
                return true
            }
            if let filtering = dict["materialFiltering"] as? [String: Any],
               let nested = filtering["tinting"] as? [String: Any],
               let alpha = numeric(nested["tintAlpha"]), alpha <= 0.001,
               let blur = numeric(filtering["blurRadius"]), blur <= 0.001 {
                return true
            }
            return dict.values.contains { ($0 as? [String: Any]).map(cleared) ?? false }
        }
        return cleared(plist)
    }

    static func padBinaryPlist(_ plist: [String: Any], toExactSize targetSize: Int) throws -> Data {
        var working = plist
        guard var data = try? PropertyListSerialization.data(
            fromPropertyList: working,
            format: .binary,
            options: 0
        ) else {
            throw BuilderError.serializationFailed
        }
        if data.count == targetSize { return data }
        if data.count > targetSize {
            throw BuilderError.sizeMismatch(expected: targetSize, actual: data.count)
        }

        var padLength = max(1, targetSize - data.count)
        for step in 0..<200 {
            working["MdC"] = String(repeating: "#", count: max(1, padLength))
            guard let candidate = try? PropertyListSerialization.data(
                fromPropertyList: working,
                format: .binary,
                options: 0
            ) else {
                throw BuilderError.serializationFailed
            }
            data = candidate
            if data.count == targetSize { return data }
            if step < 6 {
                padLength = max(1, padLength + (targetSize - data.count))
            } else {
                padLength += (data.count < targetSize) ? 1 : -1
                if padLength < 1 { break }
            }
        }
        return data
    }
}

struct UIMaterialPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let paths: [String]
    /// When set, the preset disables the surface by writing a transparent
    /// material recipe of the same byte size (Lara SpringBoard Customizer
    /// behavior) rather than zeroing arbitrary files.
    var surface: MaterialSurfaceTarget? = nil
    /// Lara dirtyZero: invalidate the complete file instead of constructing a
    /// transparent material recipe. These are not interchangeable on iOS 27.
    var dirtyZero: Bool = false
}

struct UIMaterialPresetSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let presets: [UIMaterialPreset]
}

/// Persists the first-seen original bytes of every material / UI preset file
/// before Facet modifies it. The backups are what "Restore Defaults" writes
/// back, so they must be created before the first mutation and must never be
/// overwritten by a later modified state.
enum MaterialBackupStore {
    private static var rootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("FacetMaterialBackups", isDirectory: true)
    }

    private static func fileName(for path: String) -> String {
        let encoded = Data(path.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return encoded + ".orig"
    }

    private static func path(from fileName: String) -> String? {
        var encoded = fileName
        if encoded.hasSuffix(".orig") { encoded.removeLast(5) }
        encoded = encoded.replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "-", with: "+")
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func backupURL(for path: String) -> URL {
        rootURL.appendingPathComponent(fileName(for: path))
    }

    static func hasBackup(for path: String) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(for: path).path)
    }

    static func saveOriginalIfNeeded(path: String, data: Data) {
        guard !hasBackup(for: path) else { return }
        let dir = rootURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: backupURL(for: path), options: .atomic)
    }

    static func original(for path: String) -> Data? {
        try? Data(contentsOf: backupURL(for: path))
    }

    static func savedPaths() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) ?? []
        // Only paths belonging to the material catalog may be restored. The
        // backup directory sits in Documents (visible in Files), so a crafted
        // base64 file name must not redirect a restore write to another path.
        var allowed = Set(UIMaterialPresetCatalog.sections.flatMap(\.presets).flatMap(\.paths))
        for target in MaterialSurfaceTarget.allCases { allowed.formUnion(target.targetPaths) }
        return names.compactMap { path(from: $0) }.filter { allowed.contains($0) }.sorted()
    }
}

enum MaterialOperationLog {
    private static let lock = NSLock()
    private static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FacetMaterialOps.log")
    }

    static func append(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let existing = (try? Data(contentsOf: url)) ?? Data()
        try? (existing + data).write(to: url, options: .atomic)
    }
}

/// Reads the live files to reconstruct which "Disabled" presets are
/// currently applied. This is the source of truth when the page is reopened;
/// the in-memory toggle set starts empty and must not pretend an active effect
/// is off (or vice versa).
enum MaterialPresetState {
    static func isDisabled(data: Data, path: String, surface: MaterialSurfaceTarget?) -> Bool {
        guard !data.isEmpty else { return false }
        if data.allSatisfy({ $0 == 0 }) { return true }
        if path.hasSuffix(".materialrecipe"), surface != nil {
            return MaterialRecipeBuilder.isTransparentRecipe(data)
        }
        if path.hasSuffix(".visualstyleset"), surface != nil {
            return MaterialRecipeBuilder.isClearedVisualStyleSet(data)
        }
        return false
    }

    static func isActive(_ preset: UIMaterialPreset) -> Bool {
        var checked = 0
        for path in preset.paths {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { continue }
            checked += 1
            if !isDisabled(data: data, path: path, surface: preset.surface) { return false }
        }
        return checked > 0
    }

    static func activePresetIDs() -> Set<String> {
        var result: Set<String> = []
        for section in UIMaterialPresetCatalog.sections {
            for preset in section.presets where isActive(preset) {
                result.insert(preset.id)
            }
        }
        return result
    }
}

enum UIMaterialPresetCatalog {
    static var sections: [UIMaterialPresetSection] {
        [
            UIMaterialPresetSection(
                id: "home",
                title: L("Home Screen"),
                icon: "house",
                presets: [
                    UIMaterialPreset(
                        id: "clear_pod_bg",
                        title: L("Clear Library Pod Background"),
                        icon: "square.stack",
                        paths: MaterialSurfaceTarget.appLibrary.targetPaths,
                        surface: .appLibrary
                    ),
                    UIMaterialPreset(
                        id: "clear_folder_blur",
                        title: L("Clear Folder Expanded Blur"),
                        icon: "folder.circle",
                        paths: MaterialSurfaceTarget.folderBlur.targetPaths,
                        surface: .folderBlur
                    ),
                    UIMaterialPreset(
                        id: "hide_dock_bg",
                        title: L("Hide Dock Background"),
                        icon: "dock.rectangle",
                        paths: MaterialSurfaceTarget.dock.targetPaths,
                        surface: .dock,
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_folder_bg",
                        title: L("Clear Folder Backgrounds"),
                        icon: "folder",
                        paths: MaterialSurfaceTarget.folder.targetPaths,
                        surface: .folder,
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_app_library_bg",
                        title: L("Clear App Library Background"),
                        icon: "square.dashed",
                        paths: ["/System/Library/PrivateFrameworks/SpringBoardHome.framework/coplanarLeadingTrailingBackgroundBlur.materialrecipe"],
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_spotlight_bg",
                        title: L("Clear Spotlight Background"),
                        icon: "magnifyingglass",
                        paths: [
                            "/System/Library/PrivateFrameworks/SpringBoardHome.framework/knowledgeBackgroundDarkZoomed.descendantrecipe",
                            "/System/Library/PrivateFrameworks/SpringBoardHome.framework/knowledgeBackgroundZoomed.descendantrecipe",
                        ],
                        dirtyZero: true
                    ),
                ]
            ),
            UIMaterialPresetSection(
                id: "lock",
                title: L("Lock Screen"),
                icon: "lock",
                presets: [
                    UIMaterialPreset(
                        id: "clear_passcode_bg",
                        title: L("Clear Passcode Background"),
                        icon: "ellipsis.rectangle",
                        paths: ["/System/Library/PrivateFrameworks/CoverSheet.framework/dashBoardPasscodeBackground.materialrecipe"],
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "hide_home_bar",
                        title: L("Hide Home Bar"),
                        icon: "line.3.horizontal",
                        paths: ["/System/Library/PrivateFrameworks/MaterialKit.framework/Assets.car"],
                        dirtyZero: true
                    ),
                ]
            ),
            UIMaterialPresetSection(
                id: "overlays",
                title: L("Alerts & Overlays"),
                icon: "platter.filled.top.iphone",
                presets: [
                    UIMaterialPreset(
                        id: "clear_notif_bg",
                        title: L("Clear Notification & Widget Backgrounds"),
                        icon: "platter.filled.top.iphone",
                        paths: MaterialSurfaceTarget.notifications.targetPaths,
                        surface: .notifications,
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_switcher_bg",
                        title: L("Clear App Switcher Blur"),
                        icon: "switch.programmable",
                        paths: MaterialSurfaceTarget.appSwitcher.targetPaths,
                        surface: .appSwitcher,
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_cc_bg",
                        title: L("Clear Control Center Background"),
                        icon: "square.grid.2x2",
                        paths: MaterialSurfaceTarget.ccBackground.targetPaths,
                        surface: .ccBackground,
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "clear_cc_modules",
                        title: L("Clear Control Center Modules"),
                        icon: "switch.2",
                        paths: MaterialSurfaceTarget.ccModules.targetPaths,
                        surface: .ccModules
                    ),
                    UIMaterialPreset(
                        id: "clear_notif_shadow",
                        title: L("Clear Notification Shadow"),
                        icon: "shadow",
                        paths: MaterialSurfaceTarget.notificationShadow.targetPaths,
                        surface: .notificationShadow
                    ),
                    UIMaterialPreset(
                        id: "disable_shortcut_banner",
                        title: L("Disable Shortcut Banner"),
                        icon: "rectangle.and.text.magnifyingglass",
                        paths: ["/System/Library/PrivateFrameworks/SpringBoard.framework/BannersAuthorizedBundleIDs.plist"],
                        dirtyZero: true
                    ),
                ]
            ),
            UIMaterialPresetSection(
                id: "sounds",
                title: L("Sound Effects"),
                icon: "speaker.wave.2",
                presets: [
                    UIMaterialPreset(
                        id: "mute_charge",
                        title: L("Disable Charge Sound"),
                        icon: "bolt",
                        paths: ["/System/Library/Audio/UISounds/connect_power.caf"],
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "mute_low_battery",
                        title: L("Disable Low Battery Sound"),
                        icon: "battery.25",
                        paths: ["/System/Library/Audio/UISounds/low_power.caf"],
                        dirtyZero: true
                    ),
                    UIMaterialPreset(
                        id: "mute_payment",
                        title: L("Disable Payment Sounds"),
                        icon: "creditcard",
                        paths: [
                            "/System/Library/Audio/UISounds/payment_success.caf",
                            "/System/Library/Audio/UISounds/payment_failure.caf",
                        ],
                        dirtyZero: true
                    ),
                ]
            ),
        ]
    }
}
