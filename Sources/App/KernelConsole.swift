// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Darwin
import UIKit
import UniformTypeIdentifiers

/// Host metadata, Terminus kernel read/write state and Facet session events.
struct KernelConsole: View {
    private let kernel = KernelSummary()
    private let process = ProcessInfo.processInfo
    @StateObject private var terminus = TerminusController.shared
    @StateObject private var krwAccess = KRWAccessManager.shared
    @State private var entries: [Entry] = []
    @State private var warningsOnly = false
    @State private var started = false
    @State private var seenTerminusLines = 0
    @State private var importingKernelcache = false
    @State private var importMessage: String?

    private struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let message: String
        let warning: Bool

        var line: String {
            let time = date.formatted(date: .omitted, time: .standard)
            return "\(time)  \(warning ? "!" : "·") \(message)"
        }
    }

    private var visible: [Entry] {
        warningsOnly ? entries.filter(\.warning) : entries
    }

    private var thermal: String {
        switch process.thermalState {
        case .nominal: return L("Nominal")
        case .fair: return L("Warm")
        case .serious: return L("Serious")
        case .critical: return L("Critical")
        @unknown default: return "—"
        }
    }

    private var power: String {
        process.isLowPowerModeEnabled ? L("Low Power Mode") : L("Normal power")
    }

    private var systemVersion: String {
        let device = UIDevice.current
        return "\(device.systemName) \(device.systemVersion)"
    }

    private var diagnosticReport: String {
        var lines = [kernel.title, kernel.version, systemVersion,
                     "Facet: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "FacetBuildStamp") as? String ?? "unstamped"))",
                     "\(L("Terminus target")): \(terminus.targetLine)",
                     "\(L("Terminus carrier")): \(terminus.carrierName ?? L("Not resolved"))",
                     "\(L("Terminus status")): \(terminus.statusText)",
                     "\(L("File access")): \(krwAccess.state.label)",
                     "\(L("Activate on launch")): \(UserDefaults.standard.bool(forKey: KRWAccessManager.autoActivateKey))"]
        if let info = terminus.info {
            lines.append("\(L("Kernel base")): \(hex(info.kernelBase))")
            lines.append("\(L("Kernel slide")): \(hex(info.kernelSlide))")
        }
        if !terminus.lastError.isEmpty { lines.append("\(L("Last error")): \(terminus.lastError)") }
        if !krwAccess.lastMessage.isEmpty { lines.append("\(L("File access detail")): \(krwAccess.lastMessage)") }
        lines.append(L("Kernel console events"))
        lines.append(contentsOf: entries.map(\.line))
        if !terminus.previousSessionLog.isEmpty {
            lines.append("=== \(L("Previous session log")) ===")
            let previousLines = terminus.previousSessionLog.split(separator: "\n").suffix(240)
            lines.append(contentsOf: previousLines.map(String.init))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(kernel.title, systemImage: "terminal").font(.headline.monospaced())
                    Text(kernel.version).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .textSelection(.enabled)
                LabeledContent(L("Installed system"), value: systemVersion)
                #if arch(arm64)
                LabeledContent(L("Process architecture"), value: "arm64")
                #elseif arch(x86_64)
                LabeledContent(L("Process architecture"), value: "x86_64")
                #endif
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    LabeledContent(L("System uptime"), value: Duration.seconds(process.systemUptime).formatted(.time(pattern: .hourMinuteSecond)))
                        .monospacedDigit()
                }
                LabeledContent(L("Physical memory"), value: ByteCountFormatter.string(fromByteCount: Int64(process.physicalMemory), countStyle: .memory))
                LabeledContent(L("Thermal state"), value: thermal)
                LabeledContent(L("Power mode"), value: power)
            }

            Section {
                LabeledContent(L("Terminus target"), value: terminus.targetLine)
                LabeledContent(L("Terminus carrier"), value: terminus.carrierName ?? L("Not resolved"))
                LabeledContent(L("Terminus status"), value: terminus.statusText)
                if let info = terminus.info {
                    LabeledContent(L("Kernel base"), value: hex(info.kernelBase))
                    LabeledContent(L("Kernel slide"), value: hex(info.kernelSlide))
                }
                if !terminus.lastError.isEmpty {
                    LabeledContent(L("Last error"), value: terminus.lastError)
                        .foregroundStyle(.orange)
                }
                if terminus.phase == .initializing || terminus.phase == .probing || terminus.phase == .shuttingDown {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(terminus.statusText).foregroundStyle(.secondary)
                    }
                }
                Button {
                    terminus.initialize()
                } label: {
                    Label(L("Initialize kernel read/write"), systemImage: "lock.open")
                }
                .disabled(!terminus.canInitialize)
                Button {
                    importingKernelcache = true
                } label: {
                    Label(L("Import kernelcache (offline)"), systemImage: "square.and.arrow.down")
                }
                .sheet(isPresented: $importingKernelcache) {
                    KernelcachePicker { url in
                        importingKernelcache = false
                        guard let url else { return }
                        let result = terminus.importKernelcache(from: url)
                        importMessage = result.message
                    }
                }
                if let importMessage {
                    Text(importMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Button {
                    terminus.runProbe()
                } label: {
                    Label(L("Run read/write probe"), systemImage: "checkmark.shield")
                }
                .disabled(!terminus.canProbe)
                Button {
                    UIPasteboard.general.string = diagnosticReport
                } label: {
                    Label(L("Copy full diagnostic report"), systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    terminus.shutdown()
                } label: {
                    Label(L("Close kernel session"), systemImage: "lock")
                }
                .disabled(!terminus.canShutdown)
            } header: {
                Text(L("Terminus kernel read/write"))
            } footer: {
                Text(L("Terminus derives the kernel layout from the exact kernelcache, resolves KASLR and selects the ANE or socket carrier dynamically. The probe only touches Terminus's scratch span and restores it. The session stays active until you close it."))
            }

            Section {
                LabeledContent(L("File access"), value: krwAccess.state.label)
                if !krwAccess.lastMessage.isEmpty {
                    Text(krwAccess.lastMessage).font(.footnote).foregroundStyle(.secondary)
                }
                if krwAccess.state == .sandboxEscaped {
                    Label(L("System files under /private/var and on the sealed /System volume can be rewritten in place."), systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    krwAccess.activate()
                } label: {
                    Label(L("Activate system file access"), systemImage: "folder.badge.gearshape")
                }
                .disabled(!krwAccess.canActivate)
                Toggle(L("Activate on launch"), isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: KRWAccessManager.autoActivateKey) },
                    set: { UserDefaults.standard.set($0, forKey: KRWAccessManager.autoActivateKey) }
                ))
                .font(.footnote)
            } header: {
                Text(L("KRW system file access"))
            } footer: {
                Text(L("Issues sandbox tokens for / and /private/var so the tools can read system files. Root-owned files are rewritten by unlocking an open descriptor; files on the sealed /System volume go through the page cache and cannot grow beyond their original size. Tokens only last for this launch."))
            }

            Section {
                Picker(L("Event filter"), selection: $warningsOnly) {
                    Text(L("All events")).tag(false)
                    Text(L("Warnings")).tag(true)
                }
                .pickerStyle(.segmented)
                if visible.isEmpty {
                    Text(L("No matching events")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(visible) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if event.warning {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                            Text(event.date.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary)
                            Text(event.message)
                        }
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    }
                }
            } header: {
                Text(L("Kernel console events"))
            } footer: {
                Text(L("Includes Terminus logs and Facet notifications. This is not the full system kernel log. The last 100 entries are kept until you leave."))
            }
        }
        .navigationTitle(L("Kernel console"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(action: snapshot) { Label(L("Capture snapshot"), systemImage: "arrow.clockwise") }
                Menu {
                    Button {
                        UIPasteboard.general.string = diagnosticReport
                    } label: {
                        Label(L("Copy full diagnostic report"), systemImage: "doc.on.doc")
                    }
                    ShareLink(item: diagnosticReport) { Label(L("Share full diagnostic report"), systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) { entries.removeAll() } label: {
                        Label(L("Clear events"), systemImage: "trash")
                    }.disabled(entries.isEmpty)
                } label: {
                    Label(L("Console actions"), systemImage: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            snapshot()
        }
        .onReceive(terminus.$lines) { lines in
            guard lines.count > seenTerminusLines else { return }
            for line in lines[seenTerminusLines...] {
                log(line, warning: Self.isWarning(line))
            }
            seenTerminusLines = lines.count
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            log(L("Facet received a memory warning"), warning: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            log(L("Thermal state") + ": " + thermal, warning: isHot)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            log(power)
        }
    }

    private var isHot: Bool {
        process.thermalState == .serious || process.thermalState == .critical
    }

    private func hex(_ value: UInt64) -> String {
        String(format: "0x%016llx", value)
    }

    private static func isWarning(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("fail") || lower.contains("error") || lower.contains("abort")
    }

    private func snapshot() {
        let uptime = Duration.seconds(process.systemUptime).formatted(.time(pattern: .hourMinuteSecond))
        log([L("System uptime") + " " + uptime, thermal, power].joined(separator: " · "), warning: isHot)
    }

    private func log(_ message: String, warning: Bool = false) {
        entries.insert(Entry(message: message, warning: warning), at: 0)
        if entries.count > 100 { entries.removeLast() }
    }
}

private struct KernelSummary {
    let title: String
    let version: String

    init() {
        var info = utsname()
        guard uname(&info) == 0 else {
            title = "—"
            version = "—"
            return
        }
        func field<T>(_ value: T) -> String {
            withUnsafeBytes(of: value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        title = "\(field(info.sysname)) \(field(info.release)) · \(field(info.machine))"
        version = field(info.version)
    }
}

/// Document picker (copy mode) for importing a kernelcache from Files when the
/// HTTP-range download path is unavailable on a device or network. asCopy is
/// essential: it copies the chosen file into a container Facet owns, so the
/// bytes are readable without a security-scoped bookmark.
private struct KernelcachePicker: UIViewControllerRepresentable {
    let onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL?) -> Void
        private var done = false
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !done else { return }
            done = true
            onPick(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !done else { return }
            done = true
            onPick(nil)
        }
    }
}
