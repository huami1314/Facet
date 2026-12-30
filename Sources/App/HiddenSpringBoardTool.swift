// SPDX-License-Identifier: GPL-3.0-only
//
//  HiddenSpringBoardTool.swift
//  SpringBoard hidden plist browser and quick toggles exposed once
//  Terminus has activated system file access.
//

import SwiftUI

private struct HiddenSpringBoardToggle: Identifiable {
    let id: String
    let title: String
    let detail: String
    let key: String
    let path: String
}

private final class HiddenSpringBoardModel: ObservableObject {
    @Published var values: [String: Bool] = [:]
    @Published var status = ""
    @Published var busy = false

    let toggles: [HiddenSpringBoardToggle] = [
        HiddenSpringBoardToggle(
            id: "touches", title: "Show Touches",
            detail: "Draws a dot wherever you touch the screen.",
            key: "BKDigitizerVisualizeTouches",
            path: "/var/mobile/Library/Preferences/com.apple.backboardd.plist"),
        HiddenSpringBoardToggle(
            id: "build", title: "Show Build Version",
            detail: "Shows the iOS build number in the status bar.",
            key: "UIStatusBarShowBuildVersion",
            path: "/var/mobile/Library/Preferences/.GlobalPreferences.plist"),
        HiddenSpringBoardToggle(
            id: "metalhud", title: "Metal HUD in All Apps",
            detail: "Shows the Metal frame-rate overlay in Metal apps.",
            key: "MetalForceHudEnabled",
            path: "/var/mobile/Library/Preferences/.GlobalPreferences.plist"),
        HiddenSpringBoardToggle(
            id: "lowbatt", title: "Disable Low Battery Alerts",
            detail: "No more 20% / 10% battery pop-ups.",
            key: "SBHideLowPowerAlerts",
            path: "/var/mobile/Library/Preferences/com.apple.springboard.plist"),
        HiddenSpringBoardToggle(
            id: "breadcrumbs", title: "Disable Breadcrumbs",
            detail: "No back-to-app chip in the status bar.",
            key: "SBNeverBreadcrumb",
            path: "/var/mobile/Library/Preferences/com.apple.springboard.plist"),
        HiddenSpringBoardToggle(
            id: "lockafterrespring", title: "Disable Lock After Respring",
            detail: "The device stays unlocked after SpringBoard restarts.",
            key: "SBDontLockAfterCrash",
            path: "/var/mobile/Library/Preferences/com.apple.springboard.plist"),
        HiddenSpringBoardToggle(
            id: "pastesound", title: "Play Sound on Paste",
            detail: "Plays a sound whenever an app reads the clipboard.",
            key: "PlaySoundOnPaste",
            path: "/var/mobile/Library/Preferences/com.apple.Pasteboard.plist"),
        HiddenSpringBoardToggle(
            id: "pastenotify", title: "System Paste Notifications",
            detail: "Shows a banner whenever an app pastes.",
            key: "AnnounceAllPastes",
            path: "/var/mobile/Library/Preferences/com.apple.Pasteboard.plist"),
        HiddenSpringBoardToggle(
            id: "appstoredbg", title: "App Store Debug Gesture",
            detail: "Enables the App Store's hidden debug gesture.",
            key: "debugGestureEnabled",
            path: "/var/mobile/Library/Preferences/com.apple.AppStore.plist"),
        HiddenSpringBoardToggle(
            id: "notesdbg", title: "Notes Debug Mode",
            detail: "Enables Notes' debug mode.",
            key: "DebugModeEnabled",
            path: "/var/mobile/Library/Preferences/com.apple.mobilenotes.plist"),
        HiddenSpringBoardToggle(
            id: "reducemotion", title: "Reduce Motion",
            detail: "Minimize UI motion and animations.",
            key: "ReduceMotionEnabled",
            path: "/var/mobile/Library/Preferences/com.apple.Accessibility.plist"),
    ]

    private let managedRoot = "/var/Managed Preferences/mobile"

    func load() {
        var next: [String: Bool] = [:]
        for toggle in toggles {
            next[toggle.id] = readValue(toggle) ?? false
        }
        values = next
    }

    private func readValue(_ toggle: HiddenSpringBoardToggle) -> Bool? {
        // The source of truth is cfprefsd, not the file on disk: it caches the
        // domain and may rewrite the plist in its own form, so parsing the file
        // shows a stale value even after the setting took effect. Ask
        // CFPreferences first, then fall back to reading the files.
        let name = (toggle.path as NSString).lastPathComponent
        let domain = name.hasSuffix(".plist") ? String(name.dropLast(6)) : name
        let appID: CFString = (domain == ".GlobalPreferences")
            ? kCFPreferencesAnyApplication : domain as CFString
        for user in [kCFPreferencesCurrentUser, kCFPreferencesAnyUser] {
            if let value = CFPreferencesCopyValue(toggle.key as CFString, appID, user, kCFPreferencesAnyHost) {
                if let bool = value as? Bool { return bool }
                if let number = value as? NSNumber { return number.boolValue }
            }
        }
        let direct = ([toggle.path, managedRoot + "/" + name]
            .compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            .first { !$0.isEmpty })
        guard let data = direct,
              let obj = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dict = obj as? [String: Any],
              let value = dict[toggle.key] else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    func set(_ toggle: HiddenSpringBoardToggle, on: Bool) {
        guard !busy else { return }
        busy = true
        status = String(format: L("Writing %@…"), L(toggle.title))
        let snapshot = values
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.write(toggle, on: on)
            DispatchQueue.main.async {
                self.busy = false
                if result.ok {
                    self.values[toggle.id] = on
                    self.status = String(format: L("%@: %@. Refresh SpringBoard to apply."),
                                         L(toggle.title), on ? L("enabled") : L("removed"))
                } else {
                    self.values = snapshot
                    self.status = String(format: L("%@ failed: %@"), L(toggle.title), result.message)
                }
            }
        }
    }

    private func write(_ toggle: HiddenSpringBoardToggle,
                       on: Bool) -> ToolOperationResult {
        let candidates = [toggle.path,
                          managedRoot + "/" + (toggle.path as NSString).lastPathComponent,
                          "/private" + toggle.path]
        let existing = candidates.first(where: {
            FileManager.default.fileExists(atPath: $0)
        })
        // When the preference file does not exist yet, create it in the
        // writable mobile preference domain. Managed Preferences is root-owned
        // and cannot be created without root, so it is only used when it is
        // already present.
        let target = existing ?? toggle.path
        var dict: [String: Any] = [:]
        if let existing,
           let data = try? Data(contentsOf: URL(fileURLWithPath: existing)), !data.isEmpty {
            guard let obj = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil),
                  let parsed = obj as? [String: Any] else {
                return ToolOperationResult(ok: false,
                    message: String(format: L("%@ is not a dictionary plist"), existing))
            }
            dict = parsed
        }
        if on {
            dict[toggle.key] = true
        } else {
            if dict[toggle.key] == nil {
                return ToolOperationResult(ok: true,
                    message: String(format: L("%@ is already at its default."), toggle.key))
            }
            dict.removeValue(forKey: toggle.key)
        }
        guard let output = try? PropertyListSerialization.data(
            fromPropertyList: dict, format: .binary, options: 0),
            // Never hand a daemon a plist we cannot read back: a malformed
            // com.apple.springboard or .GlobalPreferences file is exactly what
            // keeps SpringBoard from launching (the white-Apple boot loop).
            (try? PropertyListSerialization.propertyList(
                from: output, options: [], format: nil)) is [String: Any] else {
            return ToolOperationResult(ok: false,
                message: String(format: L("could not encode %@"), toggle.key))
        }
        return KRWSystemToolBackend.createOrWrite(output, to: target)
    }
}

struct HiddenSpringBoardTool: View {
    @StateObject private var model = HiddenSpringBoardModel()
    @ObservedObject private var access = KRWAccessManager.shared

    private let directories: [(title: String, path: String, icon: String)] = [
        ("SpringBoard", "/private/var/mobile/Library/SpringBoard", "sparkles.rectangle.stack"),
        ("SpringBoard Preferences", "/private/var/mobile/Library/Preferences", "slider.horizontal.3"),
        ("Managed Preferences", "/var/Managed Preferences/mobile", "doc.badge.gearshape"),
        ("SpringBoardHome", "/private/var/mobile/Library/SpringBoardHome", "square.grid.2x2"),
        ("SpringBoard Cache", "/private/var/mobile/Library/Caches/com.apple.springboard", "internaldrive"),
        ("BackBoard", "/private/var/mobile/Library/BackBoard", "keyboard"),
    ]

    var body: some View {
        KRWAccessGate {
            List {
                Section {
                    ForEach(directories, id: \.path) { dir in
                        NavigationLink {
                            RootFileBrowserTool(initialPath: dir.path)
                        } label: {
                            Label(L(dir.title), systemImage: dir.icon)
                        }
                    }
                } header: {
                    Text(L("Hidden SpringBoard Plists"))
                } footer: {
                    Text(L("System file access is already active on this page, so these normally sandboxed SpringBoard and Managed Preferences locations can be opened read-only in the browser. Edits use Facet's verified in-place writer."))
                }

                Section {
                    Button {
                        model.load()
                    } label: {
                        Label(L("Refresh Values"), systemImage: "arrow.clockwise")
                    }
                    .disabled(model.busy)
                    if model.busy {
                        ProgressView()
                    }
                    if !model.status.isEmpty {
                        Text(model.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("Hidden Preference Toggles"))
                }

                Section {
                    ForEach(model.toggles) { toggle in
                        Toggle(isOn: Binding(
                            get: { model.values[toggle.id] ?? false },
                            set: { model.set(toggle, on: $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L(toggle.title))
                                Text(L(toggle.detail))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(model.busy || !access.isActive)
                    }
                } header: {
                    Text(L("SpringBoard & System Switches"))
                } footer: {
                    Text(L("Off removes the key so iOS returns to its default. Most switches need Refresh SpringBoard or a daemon restart to take effect."))
                }
            }
        }
        .navigationTitle(L("SpringBoard Plists & Hidden Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.load() }
    }
}
