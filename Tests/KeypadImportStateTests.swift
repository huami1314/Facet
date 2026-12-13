// SPDX-License-Identifier: GPL-3.0-only
// The same observable state and output subscription used by LockScreenTool.
// These checks do not simulate taps inside Apple's document picker.
import Combine
import Foundation

@MainActor
enum KeypadImportStateTests {
    static func run(archiveURL: URL) async throws {
        let bytes = try ThemeImages.readArchive(from: archiveURL)
        let expected = try ThemeImages.digits(in: bytes)
        try await dismissalAndDelivery(archiveURL, bytes: bytes, expected: expected)
        await dismissalBeforeSelection(archiveURL, bytes: bytes, expected: expected)
        await cancellationsAndStaleResults(archiveURL, bytes: bytes, expected: expected)
        await failures(archiveURL, bytes: bytes)

        // Exercise the real coordinated reader and ZIP/image decoder as well as
        // the controlled scheduling used by the lifecycle checks above.
        let real = KeypadThemeImportSession()
        let id = real.present()!
        let operation = real.select([archiveURL], attempt: id)!
        real.pickerDismissed(attempt: id)
        await operation.value
        precondition(real.phase == .succeeded && real.output?.digits == expected)
        print("Import UI state: direct callback, early/late dismissal, once-only delivery, progress, persistent errors, cancellation and stale results passed")
    }

    private static func dismissalAndDelivery(_ url: URL, bytes: Data, expected: [Data]) async throws {
        let gate = KeypadImportReadGate(bytes: bytes)
        var logs: [String] = []
        var phases: [KeypadThemeImportSession.Phase] = []
        var editor = LockScreenDesign()
        var deliveries = 0
        let session = KeypadThemeImportSession(readArchive: { try gate.read($0) }, log: { logs.append($0) })
        let state = session.$phase.sink { phases.append($0) }
        let output = session.$output.sink { result in
            guard let result, session.acknowledge(result.id) else { return }
            editor.digits = result.digits
            deliveries += 1
        }
        defer { state.cancel(); output.cancel() }
        let id = session.present(diagnosticContext: "Facet test build=3")!
        precondition(session.phase == .choosing && session.isBusy && session.presentation?.id == id)
        let operation = session.select([url], attempt: id)!
        precondition(session.phase == .reading && session.isWorking)
        session.pickerDismissed(attempt: id)
        precondition(session.phase == .reading, "Dismissal cancelled a selected document")
        precondition(session.select([url], attempt: id) == nil, "Duplicate picker callback started a second read")
        precondition(session.present() == nil, "A second operation replaced an active import")
        precondition(editor.digits.isEmpty)
        gate.release()
        await operation.value
        precondition(gate.readCount == 1 && session.phase == .succeeded)
        precondition(phases.contains(.reading) && phases.contains(.decoding) && phases.last == .succeeded)
        precondition(editor.digits == expected && deliveries == 1)
        precondition(session.filename == url.lastPathComponent)
        precondition(session.presentation == nil && !session.isBusy)
        session.pickerDismissed(attempt: id)
        precondition(session.phase == .succeeded, "Late dismissal cleared the result")

        // SwiftUI can re-subscribe after recomputing its body. It must not put a
        // previously imported theme back after a later editor change.
        editor.digits = []
        let resubscription = session.$output.sink { result in
            guard let result, session.acknowledge(result.id) else { return }
            editor.digits = result.digits
            deliveries += 1
        }
        resubscription.cancel()
        precondition(editor.digits.isEmpty && deliveries == 1)
        precondition(logs.contains { $0.contains("build=3") })
        precondition(logs.contains { $0.contains("editor accepted 10 keys") })
        precondition(!logs.contains { $0.contains(url.path) || $0.contains(url.lastPathComponent) },
                     "Diagnostic log exposed a selected file path")
        session.clearFeedback()
        precondition(session.phase == .idle && session.output == nil)

        // Staged bytes, rather than a deferred provider URL, feed the decoder.
        let copy = url.deletingLastPathComponent().appendingPathComponent("staged-copy.passthm")
        try bytes.write(to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let staged = KeypadThemeImportSession(readArchive: { selected in
            let data = try ThemeImages.readArchive(from: selected)
            try FileManager.default.removeItem(at: selected)
            return data
        })
        let stagedID = staged.present()!
        let stagedOperation = staged.select([copy], attempt: stagedID)!
        await stagedOperation.value
        precondition(staged.phase == .succeeded && staged.output?.digits == expected)
        precondition(!FileManager.default.fileExists(atPath: copy.path))
    }

    private static func dismissalBeforeSelection(_ url: URL, bytes: Data, expected: [Data]) async {
        let session = KeypadThemeImportSession(readArchive: { _ in bytes })
        let id = session.present()!
        session.pickerDismissed(attempt: id)
        precondition(session.phase == .cancelled)
        let operation = session.select([url], attempt: id)!
        await operation.value
        precondition(session.phase == .succeeded && session.output?.digits == expected,
                     "A dismissal notification swallowed the delegate's selection")
    }

    private static func cancellationsAndStaleResults(_ url: URL, bytes: Data, expected: [Data]) async {
        let cancelled = KeypadThemeImportSession(readArchive: { _ in
            preconditionFailure("Cancelled picker started reading")
        })
        let cancelledID = cancelled.present()!
        cancelled.cancel(attempt: cancelledID)
        cancelled.pickerDismissed(attempt: cancelledID)
        precondition(cancelled.phase == .cancelled && cancelled.output == nil && cancelled.presentation == nil)
        precondition(cancelled.select([url], attempt: cancelledID) == nil)

        let oldGate = KeypadImportReadGate(bytes: bytes)
        let oldURL = url.deletingLastPathComponent().appendingPathComponent("old.passthm")
        let session = KeypadThemeImportSession(readArchive: { selected in
            if selected == oldURL { return try oldGate.read(selected) }
            return bytes
        })
        let oldID = session.present()!
        let oldOperation = session.select([oldURL], attempt: oldID)!
        session.cancel(attempt: oldID)
        precondition(session.phase == .cancelled)
        let newID = session.present()!
        let newOperation = session.select([url], attempt: newID)!
        await newOperation.value
        precondition(session.phase == .succeeded && session.output?.id == newID)
        oldGate.release()
        await oldOperation.value
        session.pickerDismissed(attempt: oldID)
        session.cancel(attempt: oldID)
        precondition(session.select([url], attempt: oldID) == nil)
        precondition(session.phase == .succeeded && session.output?.id == newID && session.output?.digits == expected,
                     "Cancelled or stale import replaced the newer theme")
    }

    private static func failures(_ url: URL, bytes: Data) async {
        let badSelection = KeypadThemeImportSession()
        for urls in [[], [url, url]] {
            let id = badSelection.present()!
            precondition(badSelection.select(urls, attempt: id) == nil)
            precondition(badSelection.phase == .failed && !badSelection.failureMessage.isEmpty)
            badSelection.pickerDismissed(attempt: id)
            precondition(badSelection.phase == .failed)
        }

        var logs: [String] = []
        let readFailure = KeypadThemeImportSession(readArchive: { _ in
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                          userInfo: [NSLocalizedDescriptionKey: "The selected document could not be read."])
        }, decode: { _ in preconditionFailure("Decoder ran after failed staging") }, log: { logs.append($0) })
        let readID = readFailure.present()!
        await readFailure.select([url], attempt: readID)!.value
        readFailure.pickerDismissed(attempt: readID)
        precondition(readFailure.phase == .failed && !readFailure.failureMessage.isEmpty && readFailure.output == nil)
        precondition(logs.contains { $0.contains("failed phase=reading") })

        let corrupt = KeypadThemeImportSession(readArchive: { _ in Data("not an archive".utf8) })
        var editor = LockScreenDesign()
        editor.digits = [Data([42])]
        let observer = corrupt.$output.sink { result in
            guard let result, corrupt.acknowledge(result.id) else { return }
            editor.digits = result.digits
        }
        let corruptID = corrupt.present()!
        await corrupt.select([url], attempt: corruptID)!.value
        corrupt.pickerDismissed(attempt: corruptID)
        precondition(corrupt.phase == .failed && !corrupt.failureMessage.isEmpty)
        precondition(editor.digits == [Data([42])], "Failed import cleared the existing editor")
        observer.cancel()

        for incomplete in [Array(repeating: Data([1]), count: 9), Array(repeating: Data(), count: 10)] {
            let session = KeypadThemeImportSession(readArchive: { _ in bytes }, decode: { _ in incomplete })
            let id = session.present()!
            await session.select([url], attempt: id)!.value
            precondition(session.phase == .failed && session.output == nil, "Invalid decoder output was published")
        }
    }

}

/// A deterministic provider delay; it never blocks the main actor.
private final class KeypadImportReadGate: @unchecked Sendable {
    private let bytes: Data
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var reads = 0

    init(bytes: Data) { self.bytes = bytes }

    var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    func read(_ url: URL) throws -> Data {
        lock.lock()
        reads += 1
        lock.unlock()
        guard gate.wait(timeout: .now() + 10) == .success else {
            throw NSError(domain: "KeypadImportStateTests", code: 1)
        }
        return bytes
    }

    func release() { gate.signal() }
}
