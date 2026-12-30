// SPDX-License-Identifier: GPL-3.0-only
//
//  RemoteCallTool.swift
//  SpringBoard RemoteCall actions over Terminus's verified socket carrier.
//

import SwiftUI

struct RemoteCallTool: View {
    @ObservedObject private var terminus = TerminusController.shared
    @State private var running = false
    @State private var status = ""
    @State private var log: [String] = []
    @State private var timeFormat = "HH:mm"
    @AppStorage("facet.remotecall.liveSeconds") private var liveSeconds = false
    @State private var dockColumns = 5
    @State private var gridColumns = 5
    @State private var gridRows = 6
    @State private var hudMode = -1

    private let hudModes: [(title: String, value: Int)] = [
        ("Off", -1), ("Basic", 0), ("Backdrops", 1), ("Particles", 2),
        ("Full", 3), ("Power", 5), ("EDR", 7), ("Glitches", 8),
        ("GPU Time", 9), ("Memory Bandwidth", 10),
    ]

    private var readyForRemoteCall: Bool {
        terminus.phase == .ready && terminus.carrierName == "socket"
    }

    private var blockedReason: String? {
        if terminus.phase == .ready {
            if terminus.carrierName == "socket" { return nil }
            return L("This device did not resolve the 42-bit socket carrier. RemoteCall is unavailable; file and sandbox tools can still work.")
        }
        switch terminus.phase {
        case .failed(let message):
            return message
        case .initializing, .probing, .shuttingDown:
            return L("Terminus is still initializing. Keep this page open…")
        default:
            return L("Terminus is not initialized yet.")
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    switch terminus.phase {
                    case .ready:
                        Image(systemName: readyForRemoteCall ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(readyForRemoteCall ? .green : .orange)
                    case .failed:
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    case .initializing, .probing, .shuttingDown:
                        ProgressView()
                    default:
                        Image(systemName: "circle").foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(terminus.targetLine).font(.headline.monospaced())
                        Text(terminus.phase == .ready && readyForRemoteCall
                             ? L("Socket carrier ready") : terminus.statusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if terminus.canInitialize {
                    Button {
                        terminus.initialize()
                    } label: {
                        Label(L("Initialize Terminus"), systemImage: "bolt.circle")
                    }
                }
                if let reason = blockedReason, !reason.isEmpty {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                if !terminus.lastError.isEmpty && terminus.phase != .ready {
                    Text(terminus.lastError)
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Terminus RemoteCall"))
            } footer: {
                Text(L("RemoteCall itself only needs Terminus kernel read/write with the verified 42-bit socket carrier. It does not require sandbox tokens. Each action enters SpringBoard, restores the target thread and exception state, then returns. Memory-only changes revert after a respring."))
            }

            Section {
                Button {
                    runGetPID()
                } label: {
                    Label(L("Run getpid self-test"), systemImage: "checkmark.shield")
                }
                .disabled(running || !readyForRemoteCall)
                if running {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(L("Talking to SpringBoard…"))
                            .foregroundStyle(.secondary)
                    }
                }
                if !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Self Test"))
            }

            Section {
                HStack {
                    TextField(L("Date format"), text: $timeFormat)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button(L("Apply")) {
                        perform("statusBarTimeFormat",
                                ["format": timeFormat, "liveSeconds": liveSeconds],
                                title: "Status Bar Time Format")
                    }
                    .buttonStyle(.bordered)
                    .disabled(running || !readyForRemoteCall || timeFormat.isEmpty)
                }
                Toggle(L("Live-ticking seconds"), isOn: $liveSeconds)
                if liveSeconds {
                    Text(L("Live seconds re-render the status bar every second, which uses more battery and can make SpringBoard feel laggy. Leave off unless you want the seconds to tick."))
                        .font(.footnote).foregroundStyle(.orange)
                }
                Button {
                    perform("hideIconLabels", [:], title: "Hide Icon Labels")
                } label: {
                    Label(L("Hide Icon Labels"), systemImage: "eye.slash")
                }
                .disabled(running || !readyForRemoteCall)
            } header: {
                Text(L("Status Bar & Icons"))
            }

            Section {
                Button {
                    perform("dimOnlyWithNotifications", [:],
                            title: "Dim Only With Notifications")
                } label: {
                    Label(L("Dim Only With Notifications"), systemImage: "bell.badge")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("disableNotificationDimming", [:],
                            title: "Disable Notification Dimming")
                } label: {
                    Label(L("Disable Notification Dimming"), systemImage: "sun.max")
                }
                .disabled(running || !readyForRemoteCall)
            } header: {
                Text(L("Lock Screen"))
            } footer: {
                Text(L("Dim Only With Notifications keeps the wallpaper dark behind notifications and clears it as soon as they are gone. Disable Notification Dimming never darkens it. Whichever you tap last applies. Reverts after a respring."))
            }

            Section {
                Stepper(value: $dockColumns, in: 1...50) {
                    LabeledContent(L("Dock columns"), value: "\(dockColumns)")
                }
                Button {
                    perform("dockColumns", ["count": dockColumns],
                            title: "Dock Columns")
                } label: {
                    Label(L("Apply Dock Columns"), systemImage: "dock.rectangle")
                }
                .disabled(running || !readyForRemoteCall)
                Stepper(value: $gridRows, in: 1...10) {
                    LabeledContent(L("Home rows"), value: "\(gridRows)")
                }
                Stepper(value: $gridColumns, in: 1...10) {
                    LabeledContent(L("Home columns"), value: "\(gridColumns)")
                }
                Button {
                    perform("homeScreenGrid",
                            ["columns": gridColumns, "rows": gridRows],
                            title: "Home Screen Grid")
                } label: {
                    Label(L("Apply Home Screen Grid"), systemImage: "square.grid.3x3")
                }
                .disabled(running || !readyForRemoteCall)
            } header: {
                Text(L("Home Screen & Dock"))
            }

            Section {
                Button {
                    perform("upsideDown", [:], title: "Enable Upside Down")
                } label: {
                    Label(L("Enable Upside Down"), systemImage: "rotate.right")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("gridAppSwitcher", [:], title: "Grid App Switcher")
                } label: {
                    Label(L("Enable Grid App Switcher"), systemImage: "rectangle.grid.2x2")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("floatingDock", [:], title: "Enable Floating Dock")
                } label: {
                    Label(L("Enable Floating Dock"), systemImage: "dock.rectangle")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("debugOverlay", [:], title: "UIKit Debug Overlay")
                } label: {
                    Label(L("Enable UIKit Debug Overlay"), systemImage: "ladybug")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("pageFlip", [:], title: "3D Home Screen")
                } label: {
                    Label(L("3D Home Screen (experimental)"), systemImage: "rotate.3d")
                }
                .disabled(running || !readyForRemoteCall)
                Button {
                    perform("pageFlipReset", [:], title: "Reset 3D Home Screen")
                } label: {
                    Label(L("Reset 3D Home Screen"), systemImage: "arrow.uturn.backward")
                }
                .disabled(running || !readyForRemoteCall)
                Picker(L("Performance HUD"), selection: $hudMode) {
                    ForEach(hudModes, id: \.value) { item in
                        Text(L(item.title)).tag(item.value)
                    }
                }
                Button {
                    perform("performanceHUD", ["mode": hudMode],
                            title: "Performance HUD")
                } label: {
                    Label(L("Apply Performance HUD"), systemImage: "gauge.with.dots.needle.67percent")
                }
                .disabled(running || !readyForRemoteCall)
            } header: {
                Text(L("SpringBoard"))
            } footer: {
                Text(L("These changes are applied in SpringBoard memory. Use Refresh SpringBoard or reboot to revert them."))
            }

            if !log.isEmpty {
                Section {
                    ForEach(Array(log.suffix(60).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    Text(L("RemoteCall Log"))
                }
            }
        }
        .navigationTitle(L("SpringBoard RemoteCall"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if terminus.canInitialize {
                terminus.initialize()
            }
        }
    }

    private func appendLog(_ line: String) {
        DispatchQueue.main.async {
            log.append(line)
            if log.count > 300 { log.removeFirst(log.count - 300) }
        }
    }

    private func runGetPID() {
        guard !running, readyForRemoteCall else { return }
        running = true
        status = L("Running getpid self-test…")
        appendLog("getpid self-test started")
        DispatchQueue.global(qos: .userInitiated).async {
            var pid: pid_t = -1
            var error: NSError?
            let logger: FacetRemoteLogBlock = { line in self.appendLog(line) }
            let ok = FacetRemoteCallGetPID(&pid, logger, &error)
            DispatchQueue.main.async {
                self.running = false
                if ok {
                    self.status = String(format: L("getpid self-test PASS (SpringBoard pid %d)"), pid)
                } else {
                    self.status = String(format: L("getpid failed: %@"),
                                         error?.localizedDescription ?? L("unknown error"))
                }
                self.appendLog(self.status)
            }
        }
    }

    private func perform(_ action: String, _ params: [String: Any], title: String) {
        guard !running, readyForRemoteCall else { return }
        running = true
        status = L(title) + "…"
        appendLog("\(action) started")
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSError?
            let logger: FacetRemoteLogBlock = { line in self.appendLog(line) }
            let ok = FacetRemoteCallExecute(action, params, logger, &error)
            DispatchQueue.main.async {
                self.running = false
                self.status = ok ? String(format: L("%@ applied"), L(title)) :
                    String(format: L("%@ failed: %@"), L(title),
                           error?.localizedDescription ?? L("unknown error"))
                self.appendLog(self.status)
            }
        }
    }
}
