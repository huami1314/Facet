// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemOTATool.swift
//  Inspects and generates launchd disabled.plist configuration for iOS OTA daemons.
//

import SwiftUI

struct OTADaemonInfo: Identifiable {
    let id: String
    let label: String
    let subtitle: String
    var isDisabled: Bool?
}

struct SystemOTATool: View {
    static let disabledPlistPath = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    /// Block-OTA (github.com/RichardTMiles/Block-OTA): point the MobileAsset
    /// catalogue for SoftwareUpdate / RecoveryOS at the tvOS seed catalogue
    /// and forbid OS version changes. Lives in the mobile user's managed
    /// preferences on the data volume, so it survives reboot and needs no
    /// system-volume write.
    static let managedPrefsDirectory = "/private/var/mobile/Managed Preferences/mobile"
    static let mobileAssetPath = managedPrefsDirectory + "/com.apple.MobileAsset.plist"
    static let mobileAssetPayload: [String: Any] = [
        "MobileAssetAssetAudience": "0e718292-408a-463d-bcc5-8ffc4bdeaabf",
        "MobileAssetServerURL-com.apple.MobileAsset.MobileSoftwareUpdate.UpdateBrain": "https://mesu.apple.com/assets/tvOS17DeveloperSeed",
        "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdate": "https://mesu.apple.com/assets/tvOS17DeveloperSeed",
        "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdateBrain": "https://mesu.apple.com/assets/tvOS17DeveloperSeed",
        "MobileAssetServerURL-com.apple.MobileAsset.SoftwareUpdate": "https://mesu.apple.com/assets/tvOS17DeveloperSeed",
        "MobileAssetSUAllowOSVersionChange": false,
        "MobileAssetSUAllowSameVersionFullReplacement": false,
    ]
    private static let defaultDaemons: [OTADaemonInfo] = [
        OTADaemonInfo(id: "com.apple.mobile.softwareupdated", label: "com.apple.mobile.softwareupdated", subtitle: "Software Update Daemon", isDisabled: nil),
        OTADaemonInfo(id: "com.apple.OTATaskingAgent", label: "com.apple.OTATaskingAgent", subtitle: "OTA Tasking Agent", isDisabled: nil),
        OTADaemonInfo(id: "com.apple.softwareupdateservicesd", label: "com.apple.softwareupdateservicesd", subtitle: "Software Update Services", isDisabled: nil),
        OTADaemonInfo(id: "com.apple.mobile.NRDUpdated", label: "com.apple.mobile.NRDUpdated", subtitle: "RecoveryOS Update Daemon", isDisabled: nil),
    ]

    @ObservedObject private var registry = ToolBackendRegistry.shared
    @ObservedObject private var krwAccess = KRWAccessManager.shared
    @State private var daemons: [OTADaemonInfo] = defaultDaemons
    @State private var isApplying = false
    @State private var statusMessage: String?
    @State private var stagedURL: URL?
    @State private var assetBlocked: Bool?

    private var summaryStatus: (text: String, color: Color) {
        let states = daemons.compactMap(\.isDisabled)
        guard !states.isEmpty else { return (L("Unknown"), .secondary) }
        if states.allSatisfy({ $0 }) { return (L("Disabled"), .orange) }
        if states.allSatisfy({ !$0 }) { return (L("Enabled"), .green) }
        return (L("Partial"), .yellow)
    }

    var body: some View {
        List {
            Section(L("Status")) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundStyle(.blue)
                    Text(L("System OTA Updates"))
                        .font(.body.weight(.medium))
                    Spacer()
                    Text(summaryStatus.text)
                        .font(.subheadline)
                        .foregroundStyle(summaryStatus.color)
                }

                Text(Self.disabledPlistPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Redirect update catalogue (MobileAsset)"))
                            .font(.body.weight(.medium))
                        Text(Self.mobileAssetPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Text(assetBlocked == nil ? L("Unknown") : (assetBlocked! ? L("Blocked") : L("Off")))
                        .font(.subheadline)
                        .foregroundStyle(assetBlocked == true ? .orange : .secondary)
                }
                Button {
                    applyMobileAssetBlock(true)
                } label: {
                    Label(L("Block OTA via update catalogue"), systemImage: "network.badge.shield.half.filled")
                }
                Button {
                    applyMobileAssetBlock(false)
                } label: {
                    Label(L("Remove catalogue block"), systemImage: "network")
                }
                if isApplying || krwAccess.busy {
                    HStack(spacing: 8) { ProgressView(); Text(L("Applying…")) }
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Update catalogue block (survives reboot)"))
            } footer: {
                Text(L("Writes a managed preference that points Software Update at the tvOS asset catalogue, so no iOS update is ever offered. Restart the device (or refresh SpringBoard) after applying."))
            }

            Section {
                Button {
                    applyOTADisabled(true)
                } label: {
                    Label(L("Disable System OTA Updates"), systemImage: "nosign")
                }

                Button {
                    applyOTADisabled(false)
                } label: {
                    Label(L("Restore System OTA Updates"), systemImage: "arrow.counterclockwise")
                }

            } header: {
                Text(L("Disable OTA daemons (takes effect after reboot)"))
            } footer: {
                Text(L("Writes the OTA daemon entries into launchd's disabled.plist and verifies them by reading the file back. launchd loads the file at boot, so reboot once to apply; the daemons stay disabled afterwards."))
            }

            Section(L("OTA Update Daemons")) {
                ForEach(daemons) { daemon in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(daemon.label)
                                .font(.subheadline.monospaced())
                            Text(daemon.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(stateBadge(daemon.isDisabled))
                            .font(.caption.monospaced())
                            .foregroundStyle(stateColor(daemon.isDisabled))
                    }
                }
            }
        }
        .navigationTitle(L("System OTA Updates"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: reloadFromSystem) {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .onAppear(perform: reloadFromSystem)
        .onReceive(KRWAccessManager.shared.$state) { state in
            if case .sandboxEscaped = state { reloadFromSystem() }
        }
    }

    private func stateBadge(_ disabled: Bool?) -> String {
        guard let disabled else { return "—" }
        return disabled ? L("Disabled") : L("Enabled")
    }

    private func stateColor(_ disabled: Bool?) -> Color {
        guard let disabled else { return .secondary }
        return disabled ? .orange : .green
    }

    private func reloadFromSystem() {
        if FileManager.default.fileExists(atPath: Self.mobileAssetPath) {
            assetBlocked = true
        } else {
            assetBlocked = (try? FileManager.default.contentsOfDirectory(atPath: Self.managedPrefsDirectory)) != nil ? false : nil
        }
        guard let data = registry.readFile(at: Self.disabledPlistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return
        }
        for idx in daemons.indices {
            daemons[idx].isDisabled = (plist[daemons[idx].label] as? Bool) ?? false
        }
    }

    private func applyMobileAssetBlock(_ block: Bool) {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: Self.mobileAssetPayload, format: .binary, options: 0) else {
            statusMessage = L("Failed to serialize preference")
            return
        }
        isApplying = true
        statusMessage = nil
        let completion: @MainActor (ToolOperationResult) -> Void = { result in
            isApplying = false
            statusMessage = result.message
            // Make the preference daemons drop their caches so the change is
            // picked up without a full reboot where possible.
            _ = Self.runCommand("/usr/bin/killall", ["cfprefsd"])
            _ = Self.runCommand("/usr/bin/killall", ["mobileassetd"])
            reloadFromSystem()
        }
        if block {
            // Mobile-owned directory on the data volume: plain write, the
            // KRW backend only steps in if the directory is not ours.
            let dir = Self.managedPrefsDirectory
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if (try? data.write(to: URL(fileURLWithPath: Self.mobileAssetPath), options: .atomic)) != nil {
                completion(ToolOperationResult(ok: true, message: Self.mobileAssetPath + ": \(data.count) bytes"))
            } else {
                registry.stageOrWriteAsync(data: data, targetPath: Self.mobileAssetPath, label: "ota-mobileasset", completion: completion)
            }
        } else {
            do {
                try FileManager.default.removeItem(atPath: Self.mobileAssetPath)
                completion(ToolOperationResult(ok: true, message: L("Removed")))
            } catch {
                completion(ToolOperationResult(ok: false, message: error.localizedDescription))
            }
        }
    }

    @discardableResult
    static func runCommand(_ path: String, _ args: [String]) -> Int32 {
        var pid: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + args).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let rc = posix_spawn(&pid, path, nil, nil, argv, nil)
        if rc != 0 { return Int32(rc) }
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        return status
    }

    private func applyOTADisabled(_ disabled: Bool) {
        var plist: [String: Any] = [:]
        if let existing = registry.readFile(at: Self.disabledPlistPath),
           let parsed = try? PropertyListSerialization.propertyList(from: existing, options: [], format: nil) as? [String: Any] {
            plist = parsed
        }

        for idx in daemons.indices {
            daemons[idx].isDisabled = disabled
            if disabled {
                plist[daemons[idx].label] = true
            } else {
                plist.removeValue(forKey: daemons[idx].label)
            }
        }

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            isApplying = true
            registry.stageOrWriteAsync(
                data: data,
                targetPath: Self.disabledPlistPath,
                label: disabled ? "ota-disable" : "ota-enable"
            ) { result in
                isApplying = false
                statusMessage = result.message
                reloadFromSystem()
            }
        } catch {
            statusMessage = L("Failed: ") + error.localizedDescription
        }
    }
}
