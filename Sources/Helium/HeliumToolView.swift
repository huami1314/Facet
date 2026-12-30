// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumToolView.swift
//  Facet · Helium
//
//  Facet entry point for the merged Helium widget engine: HUD on/off, widget
//  sets and widget preferences, all inside Facet's own navigation.
//

import SwiftUI

struct HeliumToolView: View {
    @State private var hudEnabled = false
    @State private var busy = false
    @State private var feedback: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: hudEnabled ? "waveform.path.ecg" : "waveform.path.ecg.rectangle")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 34, height: 34)
                        .facetGlassSurface(cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hudEnabled ? L("HUD running") : L("HUD stopped"))
                        Text(hudEnabled ? L("The overlay stays on screen while Facet is closed.")
                                        : L("Start the overlay to show the widgets.")
                             )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy {
                        ProgressView()
                    }
                }

                Button(hudEnabled ? L("Stop HUD") : L("Start HUD")) {
                    toggleHUD(!hudEnabled)
                }
                .disabled(busy)
            } header: {
                Text(L("Overlay"))
            } footer: {
                Text(L("The widget overlay is a separate process started by Facet. It needs the TrollStore (tipa) build so the overlay can host a status-bar-level window; sideloaded builds can edit widgets but cannot display them."))
            }

            Section {
                NavigationLink {
                    WidgetCustomizationView()
                } label: {
                    Text(L("Widget Sets"))
                }
                NavigationLink {
                    HeliumSettingsView()
                } label: {
                    Text(L("Widget Settings"))
                }
            } header: {
                Text(L("Configuration"))
            } footer: {
                Text(L("A widget set is a group of widgets pinned to the left, center or right of the status bar area. Each set has its own offsets, font, size, colour and refresh interval."))
            }

            Section {
                Text(L("Pick the widgets you need: date, time, network speed, battery temperature, charging power, battery percentage, charging symbol, a free text label, or QWeather-based weather."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text(L("Available Widgets"))
            }
        }
        .navigationTitle(L("Status Bar Widgets"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refreshState)
        .alert(L("Widget Overlay"),
               isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button("OK", role: .cancel) { feedback = nil }
        } message: {
            Text(feedback ?? "")
        }
    }

    private func refreshState() {
        HeliumFonts.bootstrapIfNeeded()
        // `-check` spawns a short-lived child and waits on it; keep that off the
        // main thread so the tool page never stalls on a slow spawn.
        DispatchQueue.global(qos: .userInitiated).async {
            let enabled = HeliumHUD.isEnabled
            DispatchQueue.main.async { hudEnabled = enabled }
        }
    }

    private func toggleHUD(_ enabled: Bool) {
        busy = true
        Haptic.shared.play(.medium)
        // Give the UI one run loop turn so the spinner shows before the spawn.
        DispatchQueue.main.async {
            HeliumHUD.setEnabled(enabled) {
                // Re-probe off the main thread: `-check` spawns a child and waits.
                DispatchQueue.global(qos: .userInitiated).async {
                    let running = HeliumHUD.isEnabled
                    DispatchQueue.main.async {
                        busy = false
                        hudEnabled = running
                        if enabled && !running {
                            feedback = L("The overlay did not report back. Make sure this is the TrollStore build and that Facet may run background processes.")
                        }
                    }
                }
            }
        }
    }
}
