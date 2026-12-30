// SPDX-License-Identifier: GPL-3.0-only
//
//  ToolBackendBridge.swift
//  Pluggable backend protocol for previewing and staging system tool outputs.
//

import CryptoKit
import Foundation

struct ToolOperationResult {
    let ok: Bool
    let message: String
    let stagedURL: URL?

    init(ok: Bool, message: String, stagedURL: URL? = nil) {
        self.ok = ok
        self.message = message
        self.stagedURL = stagedURL
    }
}

/// Pluggable backend interface for tools that generate patched configuration,
/// font, asset, or material files. The active implementation writes the real
/// system file through KRW; there is no local-staging fallback.
protocol SystemToolBackend: AnyObject {
    var displayName: String { get }
    var isSystemWriteAvailable: Bool { get }
    func readFile(at path: String) -> Data?
    func stageOrWrite(data: Data, targetPath: String, label: String) -> ToolOperationResult
    func stageOrWriteFile(sourceURL: URL, targetPath: String, label: String) -> ToolOperationResult
}

final class ToolBackendRegistry: ObservableObject {
    static let shared = ToolBackendRegistry()

    @Published var backend: SystemToolBackend

    /// The real KRW backend is always installed; writes wait for activation
    /// instead of falling back to local staging.
    init(backend: SystemToolBackend = KRWSystemToolBackend.shared) {
        self.backend = backend
    }

    var isSystemWriteAvailable: Bool { backend.isSystemWriteAvailable }
    var displayName: String { backend.displayName }

    func readFile(at path: String) -> Data? {
        backend.readFile(at: path)
    }

    func stageOrWrite(data: Data, targetPath: String, label: String) -> ToolOperationResult {
        let result = backend.stageOrWrite(data: data, targetPath: targetPath, label: label)
        let entry = "[tools] \(label) -> \(targetPath): \(result.ok ? "ok" : "failed") (\(result.message))"
        Task { @MainActor in FacetLog.shared.append(entry) }
        return result
    }

    func stageOrWriteFile(sourceURL: URL, targetPath: String, label: String) -> ToolOperationResult {
        let result = backend.stageOrWriteFile(sourceURL: sourceURL, targetPath: targetPath, label: label)
        let entry = "[tools] \(label) -> \(targetPath): \(result.ok ? "ok" : "failed") (\(result.message))"
        Task { @MainActor in FacetLog.shared.append(entry) }
        return result
    }

    /// Kernel-backed writes take several seconds of settle time; keep them
    /// off the main thread so the UI stays responsive.
    func stageOrWriteAsync(data: Data, targetPath: String, label: String,
                           completion: @escaping @MainActor (ToolOperationResult) -> Void) {
        let finish: @MainActor (ToolOperationResult) -> Void = { result in
            let entry = "[tools] \(label) -> \(targetPath): \(result.ok ? "ok" : "failed") (\(result.message))"
            FacetLog.shared.append(entry)
            completion(result)
        }
        if let krw = backend as? KRWSystemToolBackend {
            krw.stageOrWriteWhenActive(data: data, targetPath: targetPath, label: label, completion: finish)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [backend] in
            let result = backend.stageOrWrite(data: data, targetPath: targetPath, label: label)
            Task { @MainActor in finish(result) }
        }
    }

    /// Async wrapper over `stageOrWriteAsync` so callers can sequence multi-file
    /// writes cleanly on the serialized KRW queue while reporting UI progress.
    func stageOrWriteAsync(data: Data, targetPath: String, label: String) async -> ToolOperationResult {
        await withCheckedContinuation { continuation in
            stageOrWriteAsync(data: data, targetPath: targetPath, label: label) { result in
                continuation.resume(returning: result)
            }
        }
    }

    func stageOrWriteFileAsync(sourceURL: URL, targetPath: String, label: String,
                               completion: @escaping @MainActor (ToolOperationResult) -> Void) {
        guard let data = try? Data(contentsOf: sourceURL) else {
            Task { @MainActor in
                completion(ToolOperationResult(ok: false, message: L("Could not read") + " " + sourceURL.path))
            }
            return
        }
        stageOrWriteAsync(data: data, targetPath: targetPath, label: label, completion: completion)
    }
}

enum ToolCryptoHelpers {
    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func formattedByteCount(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
