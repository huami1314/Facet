// SPDX-License-Identifier: GPL-3.0-only
//
//  AnedCacheCleaner.swift
//  Periodically deletes orphan .hwx files from com.apple.aned caches using
//  the APFS ownership primitive + unlink once system file access is active.
//

import Foundation

final class AnedCacheCleaner {
    static let shared = AnedCacheCleaner()

    private let lastCleanupKey = "Facet.anedCacheCleanup.last"
    private let cleanupInterval: TimeInterval = 6 * 60 * 60
    private var scheduled = false
    private var timer: DispatchSourceTimer?

    private init() {}

    func scheduleIfNeeded(force: Bool = false) {
        armPeriodicTimerIfNeeded()
        let last = UserDefaults.standard.double(forKey: lastCleanupKey)
        let now = Date().timeIntervalSince1970
        if !force, last > 0, now - last < cleanupInterval { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.scheduled,
                  KRWAccessManager.shared.state.isActive else { return }
            self.scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                guard KRWAccessManager.shared.state.isActive else {
                    self.scheduled = false
                    return
                }
                KRWAccessManager.shared.performWrite({
                    var failure: NSString?
                    guard let result =
                        FacetKRWFileCleanAnedOrphanCache(&failure) else {
                        let message = (failure as String?) ?? "unknown error"
                        return ToolOperationResult(
                            ok: false,
                            message: "aned cleanup failed: \(message)")
                    }
                    let deleted =
                        (result["deleted"] as? NSNumber)?.intValue ?? 0
                    let freed =
                        (result["freedBytes"] as? NSNumber)?.int64Value ?? 0
                    let recent =
                        (result["skippedRecent"] as? NSNumber)?.intValue ?? 0
                    let roots =
                        (result["roots"] as? NSNumber)?.intValue ?? 0
                    let errors = (result["errors"] as? [String]) ?? []
                    if roots > 0 || deleted > 0 {
                        UserDefaults.standard.set(
                            Date().timeIntervalSince1970,
                            forKey: self.lastCleanupKey)
                    }
                    let formatted = ByteCountFormatter.string(
                        fromByteCount: freed, countStyle: .file)
                    var message =
                        "deleted \(deleted) .hwx, freed \(formatted), recent-skipped \(recent)"
                    if let first = errors.first {
                        message += "; \(errors.count) warning(s): \(first)"
                    }
                    return ToolOperationResult(
                        ok: errors.isEmpty, message: message)
                }) { [weak self] result in
                    FacetLog.shared.append(
                        "[aned] cleanup \(result.ok ? "ok" : "warning"): \(result.message)")
                    self?.scheduled = false
                }
            }
        }
    }

    private func armPeriodicTimerIfNeeded() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(
            queue: DispatchQueue.global(qos: .utility))
        source.schedule(deadline: .now() + 30 * 60, repeating: 30 * 60)
        source.setEventHandler { [weak self] in
            self?.scheduleIfNeeded()
        }
        source.resume()
        timer = source
    }
}
