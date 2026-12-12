// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarTool.swift
//

import SwiftUI
import CoreTelephony

struct StatusBarTool: View {
    @EnvironmentObject private var model: StatusBarModel
    @EnvironmentObject private var app: AppModel

    var body: some View {
        List {
            Section {
                Toggle(L("Carrier name"), isOn: $model.config.carrierOn)
                if model.config.carrierOn {
                    TextField(L("Carrier text"), text: $model.config.carrier)
                        .textInputAutocapitalization(.never)
                }
                Toggle(L("Second SIM name"), isOn: $model.config.secondaryCarrierOn)
                if model.config.secondaryCarrierOn {
                    TextField(L("Carrier text"), text: $model.config.secondaryCarrier)
                        .textInputAutocapitalization(.never)
                }
            } header: {
                Text(L("Carrier"))
            } footer: {
                Text(L("Override the cellular name shown in the status bar. The second SIM only appears on a dual-SIM device."))
            }

            if model.usesArchive && (model.config.primaryActive || model.config.secondaryActive) {
                Section {
                    if model.config.primaryActive {
                        CellularDisplay(
                            title: L("Primary SIM"), badge: $model.config.primaryBadge,
                            network: $model.config.primaryNetwork, bars: $model.config.gsmBars
                        )
                    }
                    if model.config.secondaryActive {
                        CellularDisplay(
                            title: L("Second SIM"), badge: $model.config.secondaryBadge,
                            network: $model.config.secondaryNetwork, bars: $model.config.secondaryGsmBars
                        )
                    }
                } header: {
                    Text(L("Cellular display"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.config.needsNetworkChoice {
                            Text(L("Choose a network badge for each edited SIM before applying."))
                                .foregroundStyle(.orange)
                        }
                        Text(L("iOS 27 replaces the entire line. Enter its original label or leave blank to omit it. Network badges and bars stay fixed until you restore the line."))
                    }
                }
            }

            Section {
                Toggle(L("Clock text"), isOn: $model.config.timeOn)
                if model.config.timeOn {
                    TextField(L("Clock text"), text: $model.config.time)
                }
            }

            Section {
                Toggle(L("Battery percentage"), isOn: $model.config.batteryOn)
                if model.config.batteryOn {
                    Stepper(value: $model.config.battery, in: 0...100) {
                        LabeledContent(L("Shown value"), value: "\(model.config.battery)%")
                    }
                }
            }

            Section {
                Toggle(L("Cellular bars"), isOn: $model.config.gsmOn)
                if model.config.gsmOn && !model.usesArchive {
                    Stepper(value: $model.config.gsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.gsmBars)")
                    }
                }
                Toggle(L("Second SIM bars"), isOn: $model.config.secondaryGsmOn)
                if model.config.secondaryGsmOn && !model.usesArchive {
                    Stepper(value: $model.config.secondaryGsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.secondaryGsmBars)")
                    }
                }
                Toggle(L("Wi-Fi bars"), isOn: $model.config.wifiOn)
                if model.config.wifiOn {
                    Stepper(value: $model.config.wifiBars, in: 0...3) {
                        LabeledContent(L("Bars"), value: "\(model.config.wifiBars)")
                    }
                }
            }

            if model.usesArchive {
                Section(L("Hide Icons")) {
                    Toggle(L("Hide VPN"), isOn: $model.config.hideVPN)
                    Toggle(L("Hide Location"), isOn: $model.config.hideLocation)
                    Toggle(L("Hide Rotation Lock"), isOn: $model.config.hideRotationLock)
                    Toggle(L("Hide Alarm"), isOn: $model.config.hideAlarm)
                    Toggle(L("Hide Silent Bell"), isOn: $model.config.hideRingerSilence)
                    Toggle(L("Hide Focus"), isOn: $model.config.hideQuietMode)
                }
            }

            Section {
                Button(role: .destructive) {
                    Task { await model.restoreOriginal() }
                } label: {
                    Label(L("Restore original status bar"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy)
            }
        }
        .navigationTitle(L("Status Bar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .fontWeight(.semibold)
                    .disabled(model.busy || !model.canApply)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            if model.offerRespring {
                Button(L("Refresh SpringBoard")) { model.alertMessage = nil; model.offerRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { model.alertMessage = nil; model.offerRespring = false }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

/// An explicit selection avoids assigning one SIM's radio technology to the other.
/// CoreTelephony service identifiers do not specify primary/secondary display order.
private struct CellularDisplay: View {
    let title: String
    @Binding var badge: String
    @Binding var network: Int?
    @Binding var bars: Int
    @State private var detected: [Int] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LabeledContent(L("Line label")) {
                TextField(L("Up to 8 characters"), text: $badge)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: badge) { text in
                        if text.count > 8 {
                            badge = String(text.prefix(8))
                        }
                    }
            }
            Picker(L("Network badge"), selection: $network) {
                Text(L("Choose")).tag(Int?.none)
                ForEach(StatusBarConfig.networkTypes.keys.sorted(), id: \.self) { value in
                    Text(L(StatusBarConfig.networkTypes[value] ?? "")).tag(Optional(value))
                }
            }
            .pickerStyle(.menu)
            if !detected.isEmpty {
                let names = detected.compactMap { StatusBarConfig.networkTypes[$0] }
                Text(L("Detected on device") + " · " + names.joined(separator: " / "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Stepper(value: $bars, in: 0...4) {
                LabeledContent(L("Bars"), value: "\(bars)")
            }
        }
        .onAppear {
            let technologies = CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology ?? [:]
            let numbers = technologies.values.compactMap { technology -> Int? in
                switch technology {
                case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA:
                    return 10
                case CTRadioAccessTechnologyLTE:
                    return 9
                default:
                    return nil
                }
            }
            detected = Set(numbers).sorted()
        }
    }
}
