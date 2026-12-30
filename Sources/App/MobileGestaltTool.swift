// SPDX-License-Identifier: GPL-3.0-only
//
//  MobileGestaltTool.swift
//  MobileGestalt CacheExtra plist editor with strict binary-plist validation,
//  device artwork presets, feature toggles, and custom key-value management.
//

import SwiftUI
import UniformTypeIdentifiers

struct GestaltPresetFlag: Identifiable {
    let id: String
    let title: String
    let icon: String
    let keys: [String]
}

struct GestaltCustomEntry: Identifiable, Equatable {
    enum ValueKind: String, CaseIterable, Identifiable {
        case bool = "Bool"
        case integer = "Int"
        case string = "String"
        var id: String { rawValue }
    }

    let id = UUID()
    var key: String
    var kind: ValueKind
    var boolValue: Bool = true
    var intValue: Int = 1
    var stringValue: String = ""

    var plistValue: Any {
        switch kind {
        case .bool: return boolValue
        case .integer: return intValue
        case .string: return stringValue
        }
    }

    var displayValue: String {
        switch kind {
        case .bool: return boolValue ? "true" : "false"
        case .integer: return "\(intValue)"
        case .string: return stringValue
        }
    }
}

struct MobileGestaltTool: View {
    static let systemPath = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"

    private static let featureFlags: [GestaltPresetFlag] = [
        GestaltPresetFlag(id: "di", title: L("Dynamic Island"), icon: "platter.filled.top.iphone", keys: ["YlEtTtHlNesRBMal1CqRaA"]),
        GestaltPresetFlag(id: "aod", title: L("Always On Display"), icon: "sun.max", keys: ["j8/Omm6s1lsmTDFsXjsBfA", "2OOJf1VhaM7NxfRok3HbWQ"]),
        GestaltPresetFlag(id: "aod_vib", title: L("AOD Vibrancy"), icon: "rays", keys: ["ykpu7qyhqFweVMKtxNylWA"]),
        GestaltPresetFlag(id: "charge", title: L("Charge Limit"), icon: "battery.100.bolt", keys: ["37NVydb//GP/GrhuTN+exg"]),
        GestaltPresetFlag(id: "chime", title: L("Boot Chime"), icon: "speaker.wave.3", keys: ["QHxt+hGLaBPbQJbXiUJX3w"]),
        GestaltPresetFlag(id: "camctrl", title: L("Camera Control"), icon: "camera.shutter.button", keys: ["CwvKxM2cEogD3p+HYgaW0Q", "oOV1jhJbdV3AddkcCg0AEA"]),
        GestaltPresetFlag(id: "action", title: L("Action Button"), icon: "button.vertical.left.press", keys: ["cT44WE1EohiwRzhsZ8xEsw"]),
        GestaltPresetFlag(id: "crash", title: L("Crash Detection"), icon: "car", keys: ["HCzWusHQwZDea6nNhaKndw"]),
        GestaltPresetFlag(id: "ai", title: L("Apple Intelligence"), icon: "sparkles", keys: ["A62OafQ85EJAiiqKn4agtg"]),
        GestaltPresetFlag(id: "internal_storage", title: L("Internal Storage UI"), icon: "externaldrive", keys: ["LBJfwOEzExRxzlAnSuI7eg"]),
        GestaltPresetFlag(id: "metal_hud", title: L("Metal HUD in All Apps"), icon: "gauge.with.dots.needle.67percent", keys: ["EqrsVvjcYDdxHBiQmGhAWw"]),
    ]

    private static let subtypeOptions: [(label: String, value: Int)] = [
        (L("Keep Original"), 0),
        ("iPhone 14 Pro (2436)", 2436),
        ("iPhone 14 Pro Max (2796)", 2796),
        ("iPhone 15 Pro Max (2976)", 2976),
        ("iPhone 16 Pro (2622)", 2622),
        ("iPhone 16 Pro Max (2868)", 2868),
        ("iPhone Air (2736)", 2736),
    ]

    @EnvironmentObject private var model: AppModel
    @ObservedObject private var registry = ToolBackendRegistry.shared
    @ObservedObject private var krwAccess = KRWAccessManager.shared

    @State private var basePlist: [String: Any] = ["CacheExtra": [String: Any]()]
    @State private var sourceDescription: String = L("New draft plist")
    @State private var selectedSubtype: Int = 0
    @State private var enableCustomDeviceName = false
    @State private var customDeviceName = ""
    @State private var enabledFlags: Set<String> = []
    @State private var customEntries: [GestaltCustomEntry] = []

    @State private var showingImporter = false
    @State private var showingAddKey = false
    @State private var showingInspector = false
    @State private var statusMessage: String?
    @State private var stagedURL: URL?
    @State private var isApplying = false

    var body: some View {
        List {
            Section {
                LabeledContent(L("Source"), value: sourceDescription)
                Text(Self.systemPath)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Button {
                    showingImporter = true
                } label: {
                    Label(L("Import MobileGestalt.plist"), systemImage: "doc.badge.plus")
                }

                Button {
                    applyAndStage()
                } label: {
                    Label(L("Validate & Apply MobileGestalt"), systemImage: "checkmark.seal")
                }

                Button(role: .destructive) {
                    resetDraft()
                } label: {
                    Label(L("Reset Tweaks"), systemImage: "arrow.uturn.backward")
                }
            } header: {
                Text(L("Configuration"))
            } footer: {
                Text(L("Validates non-empty binary plist structure and round-trip deserialization before staging or writing."))
            }

            Section(L("Device Artwork")) {
                Picker(L("Artwork SubType"), selection: $selectedSubtype) {
                    ForEach(Self.subtypeOptions, id: \.value) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }

                Toggle(L("Custom Device Name"), isOn: $enableCustomDeviceName)
                if enableCustomDeviceName {
                    TextField(L("Device Name"), text: $customDeviceName)
                        .autocorrectionDisabled()
                }
            }

            Section(L("Feature Flags")) {
                ForEach(Self.featureFlags) { flag in
                    Toggle(isOn: Binding(
                        get: { enabledFlags.contains(flag.id) },
                        set: { active in
                            if active { enabledFlags.insert(flag.id) } else { enabledFlags.remove(flag.id) }
                        }
                    )) {
                        Label(flag.title, systemImage: flag.icon)
                    }
                }
            }

            Section {
                if customEntries.isEmpty {
                    Text(L("No custom CacheExtra keys added"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(customEntries) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.key)
                                    .font(.body.monospaced())
                                Text(item.kind.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.displayValue)
                                .font(.footnote.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                customEntries.removeAll { $0.id == item.id }
                            } label: {
                                Label(L("Delete"), systemImage: "trash")
                            }
                        }
                    }
                }

                Button {
                    showingAddKey = true
                } label: {
                    Label(L("Add Custom Key"), systemImage: "plus.circle")
                }
            } header: {
                Text(L("Custom CacheExtra Keys"))
            }

            if isApplying || krwAccess.busy {
                HStack(spacing: 8) { ProgressView(); Text(L("Applying…")) }
            }
            if let statusMessage {
                Section(L("Status")) {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let stagedURL {
                        ShareLink(item: stagedURL) {
                            Label(L("Share Validated Plist"), systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }

            Section {
                Button {
                    model.respring()
                } label: {
                    Label(L("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                }
            }
        }
        .navigationTitle("MobileGestalt")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showingInspector = true
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
            }
        }
        .onAppear {
            loadInitialPlistIfReadable()
        }
        .onReceive(KRWAccessManager.shared.$state) { state in
            if case .sandboxEscaped = state { loadInitialPlistIfReadable() }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.propertyList, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                importPlist(from: url)
            }
        }
        .sheet(isPresented: $showingAddKey) {
            AddGestaltKeySheet { entry in
                customEntries.removeAll { $0.key == entry.key }
                customEntries.append(entry)
            }
        }
        .sheet(isPresented: $showingInspector) {
            GestaltInspectorSheet(plist: composedPlist())
        }
    }

    private func loadInitialPlistIfReadable() {
        guard let data = registry.readFile(at: Self.systemPath),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return
        }
        ingestPlist(dict, label: L("System MobileGestalt"))
    }

    private func importPlist(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                statusMessage = L("Root object is not a plist dictionary")
                return
            }
            ingestPlist(dict, label: url.lastPathComponent)
            statusMessage = String(format: L("Loaded %@ (%d bytes)"), url.lastPathComponent, data.count)
        } catch {
            statusMessage = L("Failed: ") + error.localizedDescription
        }
    }

    private func ingestPlist(_ dict: [String: Any], label: String) {
        basePlist = dict
        sourceDescription = label
        let cacheExtra = dict["CacheExtra"] as? [String: Any] ?? [:]

        var active: Set<String> = []
        for flag in Self.featureFlags {
            if let first = flag.keys.first, (cacheExtra[first] as? Int) == 1 {
                active.insert(flag.id)
            }
        }
        enabledFlags = active

        if let artwork = cacheExtra["oPeik/9e8lQWMszEjbPzng"] as? [String: Any] {
            if let sub = artwork["ArtworkDeviceSubType"] as? Int {
                selectedSubtype = sub
            }
            if let name = artwork["ArtworkDeviceProductDescription"] as? String {
                customDeviceName = name
            }
        }
    }

    private func composedPlist() -> [String: Any] {
        var result = basePlist
        var cacheExtra = result["CacheExtra"] as? [String: Any] ?? [:]

        for flag in Self.featureFlags {
            let isOn = enabledFlags.contains(flag.id)
            for key in flag.keys {
                if isOn {
                    cacheExtra[key] = 1
                } else {
                    cacheExtra.removeValue(forKey: key)
                }
            }
        }

        if selectedSubtype != 0 || enableCustomDeviceName {
            var artwork = cacheExtra["oPeik/9e8lQWMszEjbPzng"] as? [String: Any] ?? [:]
            if selectedSubtype != 0 {
                artwork["ArtworkDeviceSubType"] = selectedSubtype
            }
            if enableCustomDeviceName && !customDeviceName.isEmpty {
                artwork["ArtworkDeviceProductDescription"] = customDeviceName
            }
            cacheExtra["oPeik/9e8lQWMszEjbPzng"] = artwork
        }

        for entry in customEntries where !entry.key.isEmpty {
            cacheExtra[entry.key] = entry.plistValue
        }

        result["CacheExtra"] = cacheExtra
        return result
    }

    private func applyAndStage() {
        let plist = composedPlist()
        guard PropertyListSerialization.propertyList(plist, isValidFor: .binary) else {
            statusMessage = L("Invalid property list structure")
            return
        }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            guard !data.isEmpty else {
                statusMessage = L("Refused to write empty plist data")
                return
            }
            _ = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            isApplying = true
            registry.stageOrWriteAsync(
                data: data,
                targetPath: Self.systemPath,
                label: "mobilegestalt"
            ) { result in
                isApplying = false
                statusMessage = result.message
                stagedURL = result.stagedURL
            }
        } catch {
            statusMessage = L("Validation failed: ") + error.localizedDescription
        }
    }

    private func resetDraft() {
        enabledFlags.removeAll()
        customEntries.removeAll()
        selectedSubtype = 0
        enableCustomDeviceName = false
        customDeviceName = ""
        statusMessage = L("Draft reset")
    }
}

private struct AddGestaltKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var kind: GestaltCustomEntry.ValueKind = .integer
    @State private var boolValue = true
    @State private var intText = "1"
    @State private var stringValue = ""

    let onAdd: (GestaltCustomEntry) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("CacheExtra Key"), text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())

                Picker(L("Value Type"), selection: $kind) {
                    ForEach(GestaltCustomEntry.ValueKind.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                switch kind {
                case .bool:
                    Toggle(L("Enabled"), isOn: $boolValue)
                case .integer:
                    TextField("1", text: $intText)
                        .keyboardType(.numbersAndPunctuation)
                case .string:
                    TextField(L("Value"), text: $stringValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle(L("Add Custom Key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Add")) {
                        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        var entry = GestaltCustomEntry(key: trimmed, kind: kind)
                        entry.boolValue = boolValue
                        entry.intValue = Int(intText) ?? 0
                        entry.stringValue = stringValue
                        onAdd(entry)
                        dismiss()
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct GestaltInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plist: [String: Any]
    @State private var query = ""

    private var renderedXML: String {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
              let text = String(data: data, encoding: .utf8) else {
            return L("Unable to format property list")
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return text }
        let matching = text.components(separatedBy: .newlines).filter {
            $0.localizedCaseInsensitiveContains(q)
        }
        return matching.isEmpty ? L("No matching lines") : matching.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(renderedXML)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .searchable(text: $query, prompt: L("Filter plist"))
            .navigationTitle(L("Plist Inspector"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}
