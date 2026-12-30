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
    @AppStorage("facet.remotecall.timeFormat") private var timeFormat = "HH:mm"
    @AppStorage("facet.remotecall.liveSeconds") private var liveSeconds = false
    @AppStorage("facet.remotecall.dockColumns") private var dockColumns = 5
    @AppStorage("facet.remotecall.gridColumns") private var gridColumns = 5
    @AppStorage("facet.remotecall.gridRows") private var gridRows = 6
    @AppStorage("facet.remotecall.iconSize") private var iconSize = 1.0
    @AppStorage("facet.remotecall.iconSpacingX") private var iconSpacingX = 1.0
    @AppStorage("facet.remotecall.iconSpacingY") private var iconSpacingY = 1.0
    @AppStorage("facet.remotecall.hudMode") private var hudMode = -1
    @AppStorage("facet.remotecall.animSpeed") private var animSpeed: Double = 1.0
    // RemoteCall changes live only in SpringBoard's memory, so a respring wipes
    // them. The enabled set and its parameters are persisted here, and
    // re-applied automatically the next time the socket carrier is ready (app
    // launch, return from background, or after a respring) so the user does not
    // have to re-enable every tweak by hand.
    @AppStorage("facet.remotecall.enabled") private var enabledCSV = ""
    @AppStorage("facet.remotecall.autoReapply") private var autoReapply = true
    @AppStorage(KRWAccessManager.keepSessionInBackgroundKey) private var keepSessionInBackground = true
    @State private var autoAppliedForSession = false

    private var batchSel: Set<String> {
        get { Set(enabledCSV.split(separator: ",").map(String.init)) }
        nonmutating set {
            enabledCSV = newValue.sorted().joined(separator: ",")
        }
    }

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
                Toggle(L("Keep the kernel session in the background"), isOn: $keepSessionInBackground)
            } header: {
                Text(L("Terminus RemoteCall"))
            } footer: {
                Text(L("RemoteCall itself only needs Terminus kernel read/write with the verified 42-bit socket carrier. It does not require sandbox tokens. Each action enters SpringBoard, restores the target thread and exception state, then returns. Memory-only changes revert after a respring.\n\nKeeping the session in the background leaves it fully open, so returning never re-initializes it (the same as Filza). Force-closing Facet from the background tested fine; the small residual risk depends on the socket state at that moment, so if you ever see a reboot, turn this off."))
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
                Toggle(L("Status bar time format"), isOn: include("statusBarTimeFormat"))
                if batchSel.contains("statusBarTimeFormat") {
                    TextField(L("Date format"), text: $timeFormat)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Toggle(L("Live-ticking seconds"), isOn: $liveSeconds)
                    if liveSeconds {
                        Text(L("Live seconds re-render the status bar every second, which uses more battery and can make SpringBoard feel laggy. Leave off unless you want the seconds to tick."))
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }

                Toggle(L("Hide Icon Labels"), isOn: include("hideIconLabels"))

                Toggle(L("Dock columns"), isOn: include("dockColumns"))
                if batchSel.contains("dockColumns") {
                    Stepper(value: $dockColumns, in: 1...30) {
                        LabeledContent(L("Columns"), value: "\(dockColumns)")
                    }
                }

                Toggle(L("Home Screen grid"), isOn: include("homeScreenGrid"))
                if batchSel.contains("homeScreenGrid") {
                    Stepper(value: $gridColumns, in: 1...10) {
                        LabeledContent(L("Columns"), value: "\(gridColumns)")
                    }
                    Stepper(value: $gridRows, in: 1...10) {
                        LabeledContent(L("Rows"), value: "\(gridRows)")
                    }
                }

                Toggle(L("Icon size & spacing"), isOn: include("iconLayout"))
                if batchSel.contains("iconLayout") {
                    percentSlider("Icon size", value: $iconSize, in: 0.5...1.3)
                    percentSlider("Horizontal spacing", value: $iconSpacingX, in: 0.6...1.2)
                    percentSlider("Vertical spacing", value: $iconSpacingY, in: 0.6...1.1)
                    Button(L("Back to 100%")) {
                        iconSize = 1; iconSpacingX = 1; iconSpacingY = 1
                    }
                    Text(L("Widgets and icon names shrink with tighter spacing. Values that do not fit are limited automatically. Icons inside folders are not changed."))
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Toggle(L("Remove Dock background"), isOn: include("hideDockBackground"))

                Toggle(L("Upside Down"), isOn: include("upsideDown"))
                Toggle(L("Floating Dock"), isOn: include("floatingDock"))
                Toggle(L("Grid App Switcher"), isOn: include("gridAppSwitcher"))
                Toggle(L("UIKit Debug Overlay"), isOn: include("debugOverlay"))
                Toggle(L("3D Home Screen (experimental)"), isOn: include("pageFlip"))

                Toggle(L("Performance HUD"), isOn: include("performanceHUD"))
                if batchSel.contains("performanceHUD") {
                    Picker(L("HUD mode"), selection: $hudMode) {
                        ForEach(hudModes, id: \.value) { item in
                            Text(L(item.title)).tag(item.value)
                        }
                    }
                }

                Toggle(L("Animation speed"), isOn: include("animationSpeed"))
                if batchSel.contains("animationSpeed") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(L("Speed"))
                            Spacer()
                            Text(String(format: "%.2fx", animSpeed))
                                .foregroundStyle(.secondary).font(.caption.monospacedDigit())
                        }
                        Slider(value: $animSpeed, in: 0.1...3.0, step: 0.05)
                    }
                }

                Button {
                    perform("batch", ["actions": buildBatch()], title: "Apply Selected")
                } label: {
                    Label(L("Apply selected (one session)"), systemImage: "square.stack.3d.up")
                }
                .disabled(running || !readyForRemoteCall || batchSel.isEmpty)

                Toggle(L("Re-apply automatically after a respring"), isOn: $autoReapply)
            } header: {
                Text(L("Features"))
            } footer: {
                Text(L("Tick the tweaks you want, set any parameters inline, then apply them all in one SpringBoard session. All changes live only in SpringBoard's memory, so a respring clears them. With re-apply on, your selected tweaks come back by themselves whenever this page reconnects — after a respring, a reboot, or returning from the background."))
            }

            Section {
                Button {
                    perform("pageFlipReset", [:], title: "Reset 3D Home Screen")
                } label: {
                    Label(L("Reset 3D Home Screen"), systemImage: "arrow.uturn.backward")
                }
                .disabled(running || !readyForRemoteCall)
            } header: {
                Text(L("Utilities"))
            } footer: {
                Text(L("Reverts the 3D Home Screen tilt in place. For everything else, respring or reboot to revert."))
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
            maybeAutoApply()
        }
        .onChange(of: readyForRemoteCall) { ready in
            if ready {
                maybeAutoApply()
            } else {
                autoAppliedForSession = false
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

    private func percentSlider(_ title: String, value: Binding<Double>,
                               in range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(L(title), value: "\(Int((value.wrappedValue * 100).rounded()))%")
            Slider(value: value, in: range, step: 0.05)
                .accessibilityLabel(L(title))
        }
    }

    private func include(_ key: String) -> Binding<Bool> {
        Binding(get: { batchSel.contains(key) },
                set: { var set = batchSel
                       if $0 { set.insert(key) } else { set.remove(key) }
                       batchSel = set })
    }

    // Re-applies the saved tweaks once per fresh socket session. Covers an app
    // launch, a return from background (the session is torn down there), and a
    // respring, after any of which SpringBoard has forgotten the changes.
    private func maybeAutoApply() {
        guard autoReapply, !autoAppliedForSession, !running,
              readyForRemoteCall, !batchSel.isEmpty else { return }
        autoAppliedForSession = true
        perform("batch", ["actions": buildBatch()],
                title: "Re-apply saved tweaks")
    }

    private func buildBatch() -> [[String: Any]] {
        var acts: [[String: Any]] = []
        func add(_ name: String, _ p: [String: Any] = [:]) {
            if batchSel.contains(name) { acts.append(["name": name, "params": p]) }
        }
        add("statusBarTimeFormat", ["format": timeFormat, "liveSeconds": liveSeconds])
        add("hideIconLabels")
        add("dockColumns", ["count": dockColumns])
        add("homeScreenGrid", ["columns": gridColumns, "rows": gridRows])
        // After the grid and dock columns: spacing depends on their counts.
        // A new grid also needs it, at 100%, so icons and widgets fit the cells.
        if batchSel.contains("iconLayout") {
            add("iconLayout", ["size": iconSize, "spacingX": iconSpacingX, "spacingY": iconSpacingY])
        } else if batchSel.contains("homeScreenGrid") {
            acts.append(["name": "iconLayout", "params": ["size": 1.0, "spacingX": 1.0, "spacingY": 1.0]])
        }
        add("hideDockBackground")
        add("upsideDown")
        add("floatingDock")
        add("gridAppSwitcher")
        add("debugOverlay")
        add("pageFlip")
        add("performanceHUD", ["mode": hudMode])
        add("animationSpeed", ["coefficient": String(format: "%.2f", animSpeed)])
        return acts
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
                if action == "batch" { self.autoAppliedForSession = true }
                self.running = false
                self.status = ok ? String(format: L("%@ applied"), L(title)) :
                    String(format: L("%@ failed: %@"), L(title),
                           error?.localizedDescription ?? L("unknown error"))
                self.appendLog(self.status)
            }
        }
    }
}
