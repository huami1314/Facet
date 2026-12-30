// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemAccentColorTool.swift
//  Inspects and patches CoreUI BOMStore (.car) system accent colors in place.
//

import SwiftUI

struct SystemAccentColorTool: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var registry = ToolBackendRegistry.shared
    @ObservedObject private var krwAccess = KRWAccessManager.shared

    @State private var appearance: CarColorParser.Appearance = .dark
    @State private var entries: [CarColorEntry] = []
    @State private var originalData: Data?
    @State private var usingSampleFallback = false
    @State private var statusMessage: String?
    @State private var stagedURL: URL?
    @State private var isApplying = false

    private var modifiedCount: Int {
        entries.filter(\.isModified).count
    }

    var body: some View {
        List {
            Section {
                Picker(L("Appearance"), selection: $appearance) {
                    ForEach(CarColorParser.Appearance.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _ in
                    loadArchive()
                }

                Text(appearance.systemPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                Button {
                    applyChanges()
                } label: {
                    Label(
                        String(format: L("Apply %d Modified Colors"), modifiedCount),
                        systemImage: "paintpalette"
                    )
                }
                .disabled(modifiedCount == 0 || usingSampleFallback || krwAccess.busy)

                if usingSampleFallback {
                    // The real archive could not be read: activation is still
                    // running (or failed). Never fall back to writing samples.
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(L("Waiting for system file access; the real colors load automatically once active."))
                    }
                    .font(.footnote)
                    Button(L("Retry activation")) { KRWAccessManager.shared.activate() }
                    .font(.footnote)
                }

                Button {
                    model.respring()
                } label: {
                    Label(L("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                }

                if isApplying {
                    HStack(spacing: 8) { ProgressView(); Text(L("Applying…")) }
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(L("Patches 4-byte BGRA entries inside the CoreUI .car archive without changing file size. Changes revert after reboot."))
            }

            Section {
                ForEach($entries) { $entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.name)
                                    .font(.body)
                                if entry.isModified {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            Text(entry.hexString)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        ColorPicker(
                            "",
                            selection: Binding(
                                get: { entry.swiftUIColor },
                                set: { entry.update(from: $0) }
                            ),
                            supportsOpacity: true
                        )
                        .labelsHidden()
                    }
                    .swipeActions {
                        if entry.isModified {
                            Button {
                                entry.reset()
                            } label: {
                                Label(L("Restore"), systemImage: "arrow.uturn.backward")
                            }
                            .tint(.orange)
                        }
                    }
                }
            } header: {
                Text(String(format: L("System Colors (%d)"), entries.count))
            } footer: {
                if usingSampleFallback {
                    Text(L("Showing built-in sample palette because the system .car file is unavailable in the current environment."))
                }
            }
        }
        .navigationTitle(L("System Accent Color"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    for idx in entries.indices { entries[idx].reset() }
                    statusMessage = nil
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(modifiedCount == 0)

                Button(action: loadArchive) {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .onAppear {
            if entries.isEmpty { loadArchive() }
        }
        .onReceive(KRWAccessManager.shared.$state) { state in
            switch state {
            case .sandboxEscaped: loadArchive()
            case .failed(let message): statusMessage = message
            default: break
            }
        }
    }

    private func loadArchive() {
        statusMessage = nil
        stagedURL = nil
        if let data = registry.readFile(at: appearance.systemPath) {
            do {
                let parsed = try CarColorParser.parse(data)
                originalData = data
                entries = parsed
                usingSampleFallback = false
                return
            } catch {
                statusMessage = error.localizedDescription
            }
        }
        originalData = nil
        entries = CarColorParser.sampleEntries(for: appearance)
        usingSampleFallback = true
    }

    private func applyChanges() {
        guard modifiedCount > 0 else { return }
        if let originalData {
            let patched = CarColorParser.patch(originalData, entries: entries)
            isApplying = true
            statusMessage = nil
            registry.stageOrWriteAsync(
                data: patched,
                targetPath: appearance.systemPath,
                label: "accent-\(appearance.rawValue)"
            ) { result in
                isApplying = false
                statusMessage = result.message
                stagedURL = result.stagedURL
            }
        } else {
            // No real archive loaded: never write sample colors anywhere.
            isApplying = true
            statusMessage = L("System file access is not active yet; activating now")
            KRWAccessManager.shared.whenActive { ok in
                Task { @MainActor in
                    isApplying = false
                    if ok { loadArchive() } else {
                        statusMessage = L("System file access could not be activated")
                    }
                }
            }
        }
    }
}
