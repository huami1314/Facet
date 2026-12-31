// SPDX-License-Identifier: GPL-3.0-only
import Combine
import CryptoKit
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
        if let old = try? String(contentsOf: self.logURL, encoding: .utf8), !old.isEmpty {
            previousSessionLog = old
            try? old.write(to: previousURL, atomically: true, encoding: .utf8)
        } else if let old = try? String(contentsOf: previousURL, encoding: .utf8) {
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
            let logger: (String) -> Void = { line in
                DispatchQueue.main.async {
                    self.append("Terminus: \(line)")
                }
            }

            var status = krw_init(logger)
            var probeFailure = ""
            // Prove a reversible kernel read, write and restore before the UI
            // says ready or file access can write. This is part of the explicit
            // Initialize action, never page opening.
            if status == Self.krwOK && krw_is_ready() {
                DispatchQueue.main.async {
                    self.append("Terminus: verifying kernel read/write/restore")
                }
                let probeStatus = FacetKRWRunProbe()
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
        // Require an actual IM4P kernelcache container (a non-kernel image4
        // payload or a random file is rejected instead of being copied over the
        // cache). The running-build check — embedded com.apple.kernel UUID /
        // kern.version — is done by Terminus when the cache is used.
        if let problem = Self.kernelcacheFormatProblem(data) {
            append("KASLR manual import rejected: \(problem)")
            return (false, String(format: L("Not a valid kernelcache: %@"), problem))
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
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        append("KASLR manual kernelcache imported: \(dest.lastPathComponent) (\(data.count) bytes, sha256 \(digest))")
        return (true, String(format: L("Imported kernelcache for %@ / %@. Initialize kernel read/write to use it."), machine, build))
    }

    /// Structural check for an Apple image4 kernelcache container:
    /// "IM4P" + 2-byte big-endian description length + ASCII description
    /// ("kernelcache" / "krnl.<board>") + payload. The running-build check is
    /// enforced by Terminus (kslide) via the embedded com.apple.kernel UUID /
    /// kern.version against the running kernel.
    static func kernelcacheFormatProblem(_ data: Data) -> String? {
        guard data.count >= 8, data.prefix(4) == Data("IM4P".utf8) else {
            return "missing IM4P magic"
        }
        let len = Int(data[data.startIndex + 4]) << 8 | Int(data[data.startIndex + 5])
        guard len > 0, len <= 64, 6 + len <= data.count else {
            return "malformed IM4P description"
        }
        let descStart = data.startIndex + 6
        let bytes = data[descStart..<(descStart + len)]
        guard let desc = String(data: bytes, encoding: .ascii),
              desc.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7e }) else {
            return "non-ASCII IM4P description"
        }
        let lower = desc.lowercased()
        guard lower.contains("krnl") || lower.contains("kernel") else {
            return "IM4P payload is not a kernelcache (\(desc))"
        }
        return nil
    }

    private func append(_ line: String) {
        lines.append(line)
        let stamped = "[\(Self.logTime.string(from: Date()))] \(line)\n"
        NSLog("[Terminus] %@", line)
        if let handle = logHandle,
           let data = stamped.data(using: .utf8) {
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
            } catch {
                // File logging is diagnostic only; the console still has the line.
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
