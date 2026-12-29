// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Darwin
import Foundation
import UIKit

/// Owns the vendored Terminus kernel read/write session.
///
/// All Terminus calls run on a private serial queue. The target is checked
/// against an exact machine/build profile before anything is initialized.
final class TerminusController: ObservableObject {
    /// The kernel session survives navigation so reopening the console cannot
    /// initialize a second session against the same global Terminus context.
    static let shared = TerminusController()

    enum Phase: Equatable {
        case idle
        case unsupported
        case initializing
        case ready
        case probing
        case shuttingDown
        case failed(String)
    }

    @Published private(set) var phase: Phase
    @Published private(set) var lines: [String] = []
    @Published private(set) var info: KRWInfo?
    @Published private(set) var lastError = ""
    /// The full log from the preceding launch. A panic kills the process before
    /// the app can show its in-memory console, so this is the only record of
    /// the last operations leading to the crash.
    @Published private(set) var previousSessionLog = ""

    let machine: String
    let build: String
    @Published private(set) var carrierName: String?

    private let queue = DispatchQueue(label: "com.huami.facet.terminus",
                                      qos: .userInitiated)
    private var busy = false
    private let logURL: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        return documents.appendingPathComponent("Terminus.log")
    }()
    private var logHandle: FileHandle?
    /// Serializes synchronous log-file writes from the Terminus queue and
    /// the main thread. Crash diagnostics must reach disk before the risky
    /// call returns, not after a main-queue hop that a crash can drop.
    private let logLock = NSLock()

    private static let logTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static let krwOK: Int32 = 0

    init() {
        let machine = Self.sysctlString("hw.machine")
        let build = Self.sysctlString("kern.osversion")
        self.machine = machine.isEmpty ? "unknown" : machine
        self.build = build.isEmpty ? "unknown" : build

        // Never download a kernelcache or initialize ANE here: init runs on
        // the main thread and can exceed the 10-second scene-update watchdog.
        // All Terminus work happens on the private background queue below.
        self.carrierName = nil
        self.phase = .idle

        let previousURL = logURL.deletingLastPathComponent().appendingPathComponent("Terminus-previous.log")
        // Only rotate a session that actually did Terminus work. Rotating
        // unconditionally let a later empty launch (header only) overwrite
        // the crash session's log before the user could copy the report.
        let old = (try? String(contentsOf: self.logURL, encoding: .utf8)) ?? ""
        let oldHasActivity = old.split(separator: "\n").contains {
            !$0.hasPrefix("=== Terminus session")
        }
        if oldHasActivity {
            previousSessionLog = old
            try? old.write(to: previousURL, atomically: true, encoding: .utf8)
        } else if let preserved = try? String(contentsOf: previousURL, encoding: .utf8),
                  !preserved.isEmpty {
            previousSessionLog = preserved
        } else if !old.isEmpty {
            previousSessionLog = old
        }
        let header = "=== Terminus session \(ISO8601DateFormatter().string(from: Date())) target \(self.machine)/\(self.build) ===\n"
        try? header.write(to: self.logURL, atomically: true, encoding: .utf8)
        self.logHandle = try? FileHandle(forWritingTo: self.logURL)
        self.logHandle?.seekToEndOfFile()
    }

    var isSupported: Bool { carrierName != nil }

    var targetLine: String {
        "\(machine) / \(build)"
    }

    var statusText: String {
        switch phase {
        case .idle:
            return L("Ready to initialize")
        case .unsupported:
            return lastError.isEmpty ? L("Dynamic profile not resolved yet") : lastError
        case .initializing:
            return L("Resolving KASLR and preparing KRW…")
        case .ready:
            return L("Kernel read/write is ready")
        case .probing:
            return L("Running read/write probe…")
        case .shuttingDown:
            return L("Closing kernel session…")
        case .failed(let message):
            return message
        }
    }

    var canInitialize: Bool {
        guard !busy else { return false }
        switch phase {
        case .idle, .failed:
            return true
        default:
            return false
        }
    }

    var canProbe: Bool {
        !busy && phase == .ready
    }

    var canShutdown: Bool {
        guard !busy else { return false }
        switch phase {
        case .ready, .failed:
            return true
        default:
            return false
        }
    }

    var kernelBase: UInt64? { info?.kernelBase }
    var kernelSlide: UInt64? { info?.kernelSlide }

    func initialize() {
        guard canInitialize else { return }
        busy = true
        lastError = ""
        info = nil
        phase = .initializing
        setIdleTimerDisabled(true)
        append("Terminus: target \(targetLine)")
        append("Terminus: initializing (exact kernelcache layout + KASLR + carrier)")

        queue.async { [weak self] in
            guard let self else { return }
            // append() writes the log file synchronously on this queue and
            // only hops to main for the @Published UI update, so the last
            // stage before a crash/panic is already on disk.
            let logger: (String) -> Void = { line in
                self.append("Terminus: \(line)")
            }

            self.append("Terminus: entering krw_init")
            var status = krw_init(logger)
            self.append("Terminus: krw_init returned status=\(status) ready=\(krw_is_ready())")
            var probeFailure = ""
            // Prove a reversible kernel read, write and restore before the UI
            // says ready or file access can write. This is part of the explicit
            // Initialize action, never page opening.
            if status == Self.krwOK && krw_is_ready() {
                self.append("Terminus: verifying kernel read/write/restore")
                let probeStatus = FacetKRWRunProbe()
                self.append("Terminus: probe returned status=\(probeStatus)")
                if probeStatus != Self.krwOK {
                    status = probeStatus
                    let detail = FacetKRWFileLastError()
                    probeFailure = detail.isEmpty
                        ? "read/write/restore probe failed (status \(probeStatus))"
                        : detail
                }
            }

            if status == Self.krwOK && krw_is_ready() {
                let current = krw_info()
                let carrier = krw_uses_socket_carrier() ? "socket" : "ANE-direct"
                DispatchQueue.main.async {
                    self.busy = false
                    self.info = current
                    self.carrierName = carrier
                    self.lastError = ""
                    self.phase = .ready
                    self.setIdleTimerDisabled(false)
                    self.append(String(format:
                        "Terminus: ready base=0x%016llx slide=0x%016llx carrier=%@",
                        current.kernelBase, current.kernelSlide,
                        carrier))
                }
            } else {
                let error = !probeFailure.isEmpty ? probeFailure : krw_last_error()
                let description = error.isEmpty ? "status \(status)" : error
                DispatchQueue.main.async {
                    self.busy = false
                    self.carrierName = nil
                    self.lastError = description
                    self.phase = .failed(description)
                    self.setIdleTimerDisabled(false)
                    self.append("Terminus: initialize FAILED — \(description)")
                }
            }
        }
    }

    func runProbe() {
        guard canProbe else { return }
        busy = true
        phase = .probing
        setIdleTimerDisabled(true)
        append("Terminus: read/write probe started")
        queue.async { [weak self] in
            guard let self else { return }
            let status = FacetKRWRunProbe()
            let current = krw_info()
            let ready = krw_is_ready()
            if status == Self.krwOK {
                DispatchQueue.main.async {
                    self.busy = false
                    self.info = current
                    self.lastError = ""
                    self.phase = .ready
                    self.setIdleTimerDisabled(false)
                    self.append("Terminus: read/write probe PASS")
                }
            } else {
                let probeError = FacetKRWFileLastError()
                let krwError = krw_last_error()
                let error = !probeError.isEmpty ? probeError : krwError
                let description = error.isEmpty ? "status \(status)" : error
                DispatchQueue.main.async {
                    self.busy = false
                    self.lastError = description
                    self.phase = ready ? .ready : .failed(description)
                    self.setIdleTimerDisabled(false)
                    self.append("Terminus: read/write probe FAILED — \(description)")
                }
            }
        }
    }

    func shutdown() {
        guard canShutdown else { return }
        busy = true
        phase = .shuttingDown
        setIdleTimerDisabled(true)
        append("Terminus: closing kernel session")
        queue.async { [weak self] in
            guard let self else { return }
            let status = krw_deinit()
            let error = krw_last_error()
            DispatchQueue.main.async {
                self.busy = false
                self.info = nil
                self.carrierName = nil
                self.setIdleTimerDisabled(false)
                if status == Self.krwOK {
                    self.lastError = ""
                    self.phase = .idle
                    self.append("Terminus: session closed")
                } else {
                    let description = error.isEmpty ? "status \(status)" : error
                    self.lastError = description
                    self.phase = .failed(description)
                    self.append("Terminus: close FAILED — \(description)")
                }
            }
        }
    }

    /// Queues behind initialization/probe work and always tears down the
    /// global context. Unlike the manual Shutdown button, background cleanup
    /// must not be skipped merely because an initialization is still busy.
    func shutdownForBackground(completion: @escaping () -> Void) {
        append("Terminus: closing kernel session for background")
        queue.async { [weak self] in
            guard let self else { return }
            let status = krw_deinit()
            let error = krw_last_error()
            DispatchQueue.main.async {
                self.busy = false
                self.info = nil
                self.carrierName = nil
                self.phase = .idle
                self.lastError = status == Self.krwOK ? "" : error
                self.setIdleTimerDisabled(false)
                self.append("Terminus: background close completed status=\(status)")
                completion()
            }
        }
    }

    /// Imports a kernelcache the user selected from Files into the exact cache
    /// path Terminus checks before falling back to the HTTP-range download.
    /// This is the escape hatch for devices or networks where the range
    /// download of the exact-build kernelcache cannot complete.
    func importKernelcache(from source: URL) -> (ok: Bool, message: String) {
        func sysctlString(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return "" }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "" }
            return String(cString: buffer)
        }
        let machine = sysctlString("hw.machine")
        let build = sysctlString("kern.osversion")
        guard !machine.isEmpty, !build.isEmpty else {
            return (false, L("Could not read this device's model and build."))
        }
        guard let data = try? Data(contentsOf: source), data.count >= (1 << 20) else {
            return (false, L("The selected file is too small to be a kernelcache."))
        }
        // Soft format sanity check: an IPSW/OTA kernelcache is IM4P-wrapped.
        let head = data.prefix(64)
        if head.range(of: Data("IM4P".utf8)) == nil {
            append("KASLR manual import warning: no IM4P marker; importing anyway")
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("Kernelcaches", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("kernelcache.\(machine)-\(build).im4p")
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
        } catch {
            return (false, error.localizedDescription)
        }
        append("KASLR manual kernelcache imported: \(dest.lastPathComponent) (\(data.count) bytes)")
        return (true, String(format: L("Imported kernelcache for %@ / %@. Initialize kernel read/write to use it."), machine, build))
    }

    /// Thread-safe: the file write is synchronous on the caller's thread
    /// (so a crash inside krw_init cannot lose already-emitted stages);
    /// only the @Published `lines` update hops to the main thread.
    private func append(_ line: String) {
        logLock.lock()
        let stamped = "[\(Self.logTime.string(from: Date()))] \(line)\n"
        if let handle = logHandle,
           let data = stamped.data(using: .utf8) {
            do {
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.synchronize()
            } catch {
                // File logging is diagnostic only; the console still has the line.
            }
        }
        logLock.unlock()
        NSLog("[Terminus] %@", line)
        if Thread.isMainThread {
            lines.append(line)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.lines.append(line)
            }
        }
    }

    private func setIdleTimerDisabled(_ disabled: Bool) {
        let apply = { UIApplication.shared.isIdleTimerDisabled = disabled }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    private static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else {
            return ""
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return ""
        }
        return String(cString: buffer)
    }
}
