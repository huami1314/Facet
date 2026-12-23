// SPDX-License-Identifier: GPL-3.0-only
//
//  LiquidGlassTool.swift
//  Pure-hotd0g Liquid Glass customization. UIKit/SwiftUI keys go to
//  .GlobalPreferences.plist; SpringBoard (SB*) keys are bound defaults in the
//  com.apple.springboard domain and are also written there directly, because
//  SpringBoard does not read them from .GlobalPreferences on iOS 27+.
//  Keys verified present in iOS 27.2.1 SpringBoardFoundation, UIKitCore and
//  SwiftUICore, except com.apple.SwiftUI.DisableSolarium, which is absent from
//  both the 26.6.2 and 27.2.1 dyld caches and is likely ineffective on 27+.
//

import SwiftUI

struct LiquidGlassSwitch: Identifiable {
    let key: String
    let companionKeys: [String]
    let titleKey: String
    let detailKey: String
    var warningKey: String? = nil

    var id: String { key }
}

enum LiquidGlassCatalog {
    static let specularSwitches: [LiquidGlassSwitch] = [
        .init(key: "SBDisableDockSpecular", companionKeys: [],
              titleKey: "Remove Dock rim highlight only",
              detailKey: "Strips the bright specular border on the Home Screen Dock while keeping its translucent Liquid Glass refraction."),
        .init(key: "SBDisableFolderSpecular", companionKeys: [],
              titleKey: "Remove folder rim highlight only",
              detailKey: "Strips the specular highlight rim on Home Screen folders while keeping glass blur."),
        .init(key: "SBDisableWidgetSpecular", companionKeys: [],
              titleKey: "Remove widget rim highlight only",
              detailKey: "Strips the specular highlight rim around Home Screen widgets."),
        .init(key: "SBDisableSpecularEverywhere",
              companionKeys: ["SBDisableSpecularEverywhereUsingLSSAssertion"],
              titleKey: "Remove specular highlights everywhere",
              detailKey: "Suppresses Liquid Glass specular shine rims across all SpringBoard surfaces."),
        .init(key: "SBExcludeAllClearGlassShadows", companionKeys: [],
              titleKey: "Remove clear glass drop shadows",
              detailKey: "Removes the dark drop shadows behind clear Liquid Glass elements."),
    ]

    static let surfaceSwitches: [LiquidGlassSwitch] = [
        .init(key: "SBDisableGlassDock", companionKeys: [],
              titleKey: "Disable Liquid Glass Dock",
              detailKey: "Reverts the Home Screen Dock from Liquid Glass back to the classic frosted blur bar."),
        .init(key: "SBUseFlatIconsEverywhere", companionKeys: [],
              titleKey: "Flat Home Screen icons",
              detailKey: "Disables layered glass sheen on app icons across the Home Screen."),
        .init(key: "SBDisallowGlassLockScreen", companionKeys: [],
              titleKey: "Disable glass on Lock Screen",
              detailKey: "Turns off Liquid Glass styling across Lock Screen controls."),
        .init(key: "UISolariumForceFallback", companionKeys: ["SolariumForceFallback"],
              titleKey: "Frosted gray fallback material",
              detailKey: "Replaces refractive Liquid Glass surfaces with a solid translucent gray fallback."),
        .init(key: "com.apple.SwiftUI.DisableSolarium", companionKeys: [],
              titleKey: "Disable SwiftUI Liquid Glass globally",
              detailKey: "Reverts SwiftUI controls toward the iOS 18 non-glass appearance.",
              warningKey: "Likely has no effect on iOS 27+ (key not found in the 27.2.1 system cache; device reports say it no longer works). On iOS 26 it can cause layout glitches in Control Center."),
    ]

    static let appSwitches: [LiquidGlassSwitch] = [
        .init(key: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck", companionKeys: [],
              titleKey: "Force Liquid Glass on older apps",
              detailKey: "Skips the SDK linked-on check so apps built with older Xcode SDKs still get Liquid Glass bars and controls."),
        .init(key: "com.apple.SwiftUI.IgnoreSolariumOptOut", companionKeys: [],
              titleKey: "Override developer Liquid Glass opt-out",
              detailKey: "Forces Liquid Glass even in apps whose developers explicitly opted out via Info.plist."),
        .init(key: "com.apple.SwiftUI.IgnoreSolariumHardwareCheck", companionKeys: [],
              titleKey: "Ignore Liquid Glass hardware check",
              detailKey: "Bypasses device capability gating for SwiftUI Liquid Glass rendering."),
    ]

    static var allSwitches: [LiquidGlassSwitch] {
        specularSwitches + surfaceSwitches + appSwitches
    }
}

@MainActor
final class LiquidGlassModel: ObservableObject {
    static let specularOpacityKey = "UISolariumFloatingContentViewSpecularHighlightOpacity"
    static let borderOpacityKey = "UISolariumFloatingContentViewUnfocusedBorderOpacity"

    @Published var toggles: [String: Bool] = [:]
    @Published var customSpecularOpacity = false
    @Published var specularOpacity: Double = 0.10
    @Published var customBorderOpacity = false
    @Published var borderOpacity: Double = 0.05

    @Published var hasBackup = false
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var suggestRespring = false

    private var baselineToggles: [String: Bool] = [:]
    private var baselineCustomSpec = false
    private var baselineSpec: Double = 0.10
    private var baselineCustomBorder = false
    private var baselineBorder: Double = 0.05

    var isDirty: Bool {
        toggles != baselineToggles
            || customSpecularOpacity != baselineCustomSpec
            || (customSpecularOpacity && abs(specularOpacity - baselineSpec) > 0.001)
            || customBorderOpacity != baselineCustomBorder
            || (customBorderOpacity && abs(borderOpacity - baselineBorder) > 0.001)
    }

    func load() async {
        let store = PlistStore.shared
        let snap = await Task.detached { () -> ([String: Bool], Bool, Double, Bool, Double, Bool) in
            let dict = store.dictionary(for: .globalPreferences)
            // SB* keys live in com.apple.springboard; seed their state from
            // there too so a value written by an earlier apply (or another
            // tool) shows as on even if the global copy is absent.
            let sbDict = store.dictionary(for: .springboard)
            var map: [String: Bool] = [:]
            for item in LiquidGlassCatalog.allSwitches {
                let inGlobal = (dict[item.key] as? NSNumber)?.boolValue == true
                let inSpringBoard = item.key.hasPrefix("SB")
                    && (sbDict[item.key] as? NSNumber)?.boolValue == true
                map[item.key] = inGlobal || inSpringBoard
            }
            let specNum = dict[Self.specularOpacityKey] as? NSNumber
            let borderNum = dict[Self.borderOpacityKey] as? NSNumber
            let bak = store.hasBackup(.globalPreferences)
            return (
                map,
                specNum != nil,
                specNum?.doubleValue ?? 0.10,
                borderNum != nil,
                borderNum?.doubleValue ?? 0.05,
                bak
            )
        }.value

        toggles = snap.0
        baselineToggles = snap.0
        customSpecularOpacity = snap.1
        baselineCustomSpec = snap.1
        specularOpacity = snap.2
        baselineSpec = snap.2
        customBorderOpacity = snap.3
        baselineCustomBorder = snap.3
        borderOpacity = snap.4
        baselineBorder = snap.4
        hasBackup = snap.5
    }

    func apply() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Applying changes…")
        log = []
        let collector = LineCollector(tag: "liquidglass")
        let desiredToggles = toggles
        let baseToggles = baselineToggles
        let wantSpec = customSpecularOpacity
        let specVal = (specularOpacity * 100).rounded() / 100
        let wantBorder = customBorderOpacity
        let borderVal = (borderOpacity * 100).rounded() / 100
        let baseSpecOn = baselineCustomSpec
        let baseSpecVal = baselineSpec
        let baseBorderOn = baselineCustomBorder
        let baseBorderVal = baselineBorder
        let store = PlistStore.shared

        let result: Result<String?, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var globalChanges: [String: Any?] = [:]
                var sbChanges: [String: Any?] = [:]

                for item in LiquidGlassCatalog.allSwitches where desiredToggles[item.key] != baseToggles[item.key] {
                    let isOn = desiredToggles[item.key] == true
                    let val: Any? = isOn ? true : nil
                    globalChanges.updateValue(val, forKey: item.key)
                    for extra in item.companionKeys {
                        globalChanges.updateValue(val, forKey: extra)
                    }
                    if item.key.hasPrefix("SB") {
                        sbChanges.updateValue(val, forKey: item.key)
                        for extra in item.companionKeys where extra.hasPrefix("SB") {
                            sbChanges.updateValue(val, forKey: extra)
                        }
                    }
                }

                if wantSpec != baseSpecOn || (wantSpec && abs(specVal - baseSpecVal) > 0.001) {
                    globalChanges.updateValue(wantSpec ? specVal : nil, forKey: Self.specularOpacityKey)
                }
                if wantBorder != baseBorderOn || (wantBorder && abs(borderVal - baseBorderVal) > 0.001) {
                    globalChanges.updateValue(wantBorder ? borderVal : nil, forKey: Self.borderOpacityKey)
                }

                if !globalChanges.isEmpty {
                    _ = try store.write(.globalPreferences, changes: globalChanges, log: { collector.add($0) })
                }
                // SpringBoard keys must land in com.apple.springboard to take
                // effect on iOS 27+. Always attempt the direct plist write
                // through hotd0g, even sandboxed: whether the file is
                // writable there is exactly what this verifies. A failure
                // here must not lose the global writes above, so report it
                // as a warning instead of failing the whole apply.
                var springBoardWarning: String? = nil
                if !sbChanges.isEmpty {
                    do {
                        _ = try store.write(.springboard, changes: sbChanges, log: { collector.add($0) })
                        let readBack = store.dictionary(for: .springboard)
                        let mismatched = sbChanges.filter { key, value in
                            if let value {
                                return (readBack[key] as? NSNumber)?.boolValue != (value as? NSNumber)?.boolValue
                            }
                            return readBack[key] != nil
                        }.map(\.key).sorted()
                        if mismatched.isEmpty {
                            collector.add("[liquidglass] verified \(sbChanges.count) key(s) in com.apple.springboard.plist")
                        } else {
                            collector.add("[liquidglass] springboard readback mismatch: \(mismatched.joined(separator: ", "))")
                            springBoardWarning = L("SpringBoard-domain keys did not stick in com.apple.springboard.plist, so Home Screen glass changes may not apply. Other settings were written.")
                        }
                    } catch {
                        collector.add("[liquidglass] springboard write failed: \(error.localizedDescription)")
                        springBoardWarning = L("Could not write com.apple.springboard.plist, so Home Screen glass changes may not apply. Other settings were written.")
                    }
                } else if !globalChanges.isEmpty {
                    store.flushPreferencesDaemon(for: .springboard)
                }
                return .success(springBoardWarning)
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value

        busy = false
        log = collector.snapshot
        await load()
        switch result {
        case .success(let springBoardWarning):
            // Don't prompt a respring for SpringBoard changes that didn't land.
            suggestRespring = springBoardWarning == nil
            alertMessage = springBoardWarning
                ?? L("Liquid Glass settings written. Refresh SpringBoard to apply Home Screen & Dock changes (reopen other apps to refresh their controls).")
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func restoreOriginal() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "liquidglass")
        let store = PlistStore.shared
        let result: Result<String?, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var reset: [String: Any?] = [:]
                for item in LiquidGlassCatalog.allSwitches {
                    reset.updateValue(nil, forKey: item.key)
                    for extra in item.companionKeys {
                        reset.updateValue(nil, forKey: extra)
                    }
                }
                reset.updateValue(nil, forKey: Self.specularOpacityKey)
                reset.updateValue(nil, forKey: Self.borderOpacityKey)
                _ = try store.write(.globalPreferences, changes: reset, log: { collector.add($0) })
                let sbReset = reset.filter { $0.key.hasPrefix("SB") }
                var springBoardWarning: String? = nil
                if !sbReset.isEmpty {
                    // Same reasoning as apply(): attempt the springboard-domain
                    // reset even sandboxed on iOS 27+, and surface failure to
                    // the user instead of only logging it.
                    do {
                        _ = try store.write(.springboard, changes: sbReset, log: { collector.add($0) })
                        let readBack = store.dictionary(for: .springboard)
                        let remaining = sbReset.keys.filter { readBack[$0] != nil }.sorted()
                        if remaining.isEmpty {
                            collector.add("[liquidglass] verified \(sbReset.count) key(s) removed from com.apple.springboard.plist")
                        } else {
                            collector.add("[liquidglass] springboard reset readback still present: \(remaining.joined(separator: ", "))")
                            springBoardWarning = L("SpringBoard-domain keys could not be removed from com.apple.springboard.plist, so Home Screen glass changes may stay in effect. Other settings were restored.")
                        }
                    } catch {
                        collector.add("[liquidglass] springboard reset failed: \(error.localizedDescription)")
                        springBoardWarning = L("Could not write com.apple.springboard.plist, so Home Screen glass changes may stay in effect. Other settings were restored.")
                    }
                } else {
                    store.flushPreferencesDaemon(for: .springboard)
                }
                return .success(springBoardWarning)
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        await load()
        switch result {
        case .success(let springBoardWarning):
            suggestRespring = springBoardWarning == nil
            alertMessage = springBoardWarning
                ?? L("Liquid Glass settings restored to defaults. Refresh SpringBoard to apply.")
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }
}

struct LiquidGlassTool: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model = LiquidGlassModel()
    @State private var confirmRestore = false

    private var anyWrittenSwitch: Bool {
        model.toggles.values.contains(true) || model.customSpecularOpacity || model.customBorderOpacity
    }

    var body: some View {
        List {
            Section {
                LiquidGlassLivePreview(
                    disabled: model.toggles["com.apple.SwiftUI.DisableSolarium"] ?? false,
                    fallbackGray: model.toggles["UISolariumForceFallback"] ?? false,
                    dockGlassOff: model.toggles["SBDisableGlassDock"] ?? false,
                    dockSpecularOff: (model.toggles["SBDisableDockSpecular"] ?? false)
                        || (model.toggles["SBDisableSpecularEverywhere"] ?? false),
                    globalSpecularOff: model.toggles["SBDisableSpecularEverywhere"] ?? false,
                    shadowsOff: model.toggles["SBExcludeAllClearGlassShadows"] ?? false,
                    rimAlpha: model.customSpecularOpacity ? model.specularOpacity : 0.38
                )
                .listRowInsets(EdgeInsets())
            } header: {
                Text(L("Live Preview"))
            }

            Section {
                ForEach(LiquidGlassCatalog.specularSwitches) { item in
                    switchRow(item)
                }
            } header: {
                Text(L("Per-Surface Rim Highlights"))
            } footer: {
                Text(L("Verified in iOS 27 SpringBoardFoundation: strip bright specular edges per surface without losing glass refraction."))
            }

            Section {
                ForEach(LiquidGlassCatalog.surfaceSwitches) { item in
                    switchRow(item)
                }
            } header: {
                Text(L("System Glass Surfaces"))
            }

            Section {
                ForEach(LiquidGlassCatalog.appSwitches) { item in
                    switchRow(item)
                }
            } header: {
                Text(L("Third-Party & Legacy Apps"))
            }

            Section {
                Toggle(L("Custom highlight intensity"), isOn: $model.customSpecularOpacity)
                if model.customSpecularOpacity {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(L("Specular highlight opacity"))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.2f", model.specularOpacity))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Slider(value: $model.specularOpacity, in: 0...1, step: 0.02)
                    }
                }

                Toggle(L("Custom unfocused border"), isOn: $model.customBorderOpacity)
                if model.customBorderOpacity {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(L("Unfocused border opacity"))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.2f", model.borderOpacity))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Slider(value: $model.borderOpacity, in: 0...1, step: 0.01)
                    }
                }
            } header: {
                Text(L("Fine-Tuning"))
            } footer: {
                Text(L("Tap Apply, then Refresh SpringBoard to apply Home Screen and Dock changes immediately (force-quit and reopen other apps to refresh their controls)."))
            }

            if anyWrittenSwitch || model.hasBackup {
                Section {
                    Button(role: .destructive) {
                        confirmRestore = true
                    } label: {
                        Label(L("Reset Liquid Glass switches"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(model.busy)
                    .confirmationDialog(L("Reset all Liquid Glass switches to system defaults?"),
                                        isPresented: $confirmRestore,
                                        titleVisibility: .visible) {
                        Button(L("Restore"), role: .destructive) {
                            Task { await model.restoreOriginal() }
                        }
                        Button(L("Cancel"), role: .cancel) {}
                    }
                }
            }
        }
        .navigationTitle(L("Liquid Glass"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) {
                    Task { await model.apply() }
                }
                .fontWeight(.semibold)
                .disabled(model.busy || !model.isDirty)
            }
        }
        .task { await model.load() }
        .safeAreaInset(edge: .bottom) {
            PendingApplyBar(isVisible: model.isDirty && !model.busy) {
                Task { await model.apply() }
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil; model.suggestRespring = false } }
        )) {
            if model.suggestRespring {
                Button(L("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    model.suggestRespring = false
                    app.respring()
                }
                Button(L("Later"), role: .cancel) {
                    model.alertMessage = nil
                    model.suggestRespring = false
                }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    @ViewBuilder
    private func switchRow(_ item: LiquidGlassSwitch) -> some View {
        Toggle(isOn: Binding(
            get: { model.toggles[item.key] ?? false },
            set: { model.toggles[item.key] = $0 }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(item.titleKey))
                Text(L(item.detailKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let warn = item.warningKey {
                    Text(L(warn))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

private struct LiquidGlassLivePreview: View {
    let disabled: Bool
    let fallbackGray: Bool
    let dockGlassOff: Bool
    let dockSpecularOff: Bool
    let globalSpecularOff: Bool
    let shadowsOff: Bool
    let rimAlpha: Double

    private var bannerRim: Double {
        (disabled || fallbackGray || globalSpecularOff) ? 0 : max(0.08, min(0.85, rimAlpha))
    }

    private var dockRim: Double {
        (disabled || fallbackGray || dockGlassOff || dockSpecularOff) ? 0 : max(0.08, min(0.85, rimAlpha))
    }

    var body: some View {
        VStack(spacing: 16) {
            // Simulated notification banner
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(Brand.name).font(.subheadline.weight(.semibold))
                    Text(L("Liquid Glass refraction & rim preview"))
                        .font(.caption)
                        .opacity(0.9)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .background {
                surfaceFill(isDock: false, cornerRadius: 22, rimOpacity: bannerRim)
            }
            .shadow(color: .black.opacity(shadowsOff ? 0 : 0.22), radius: 10, y: 5)

            // Simulated Home Screen Dock
            HStack(spacing: 18) {
                ForEach(["phone.fill", "safari.fill", "message.fill", "music.note"], id: \.self) { icon in
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background {
                surfaceFill(isDock: true, cornerRadius: 26, rimOpacity: dockRim)
            }
            .shadow(color: .black.opacity(shadowsOff ? 0 : 0.22), radius: 10, y: 5)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.34, blue: 0.78),
                    Color(red: 0.52, green: 0.22, blue: 0.68),
                    Color(red: 0.90, green: 0.42, blue: 0.28),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .animation(.easeInOut(duration: 0.2), value: disabled)
        .animation(.easeInOut(duration: 0.2), value: fallbackGray)
        .animation(.easeInOut(duration: 0.2), value: dockGlassOff)
        .animation(.easeInOut(duration: 0.2), value: dockSpecularOff)
        .animation(.easeInOut(duration: 0.2), value: globalSpecularOff)
        .animation(.easeInOut(duration: 0.2), value: shadowsOff)
    }

    @ViewBuilder
    private func surfaceFill(isDock: Bool, cornerRadius: CGFloat, rimOpacity: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if fallbackGray {
            shape.fill(Color(uiColor: .systemGray).opacity(0.88))
        } else if disabled || (isDock && dockGlassOff) {
            shape.fill(.ultraThinMaterial)
        } else {
            shape
                .fill(.ultraThinMaterial.opacity(0.75))
                .overlay(
                    shape.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.22), .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(rimOpacity * 1.4),
                                .white.opacity(rimOpacity * 0.25),
                                .white.opacity(rimOpacity * 0.9),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: rimOpacity > 0 ? 1.25 : 0
                    )
                )
        }
    }
}
