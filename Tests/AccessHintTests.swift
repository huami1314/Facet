// SPDX-License-Identifier: GPL-3.0-only
// Standalone checks for AccessHint. Build and run on macOS:
//   swiftc Sources/Core/AccessHint.swift Tests/AccessHintTests.swift -o /tmp/access-hint-tests && /tmp/access-hint-tests
import Foundation

@main
enum AccessHintTests {
    static let refusal = "Could not obtain access: NSPOSIXErrorDomain 1 Operation not permitted"

    static func main() {
        // Daemon refusal is recognised; EACCES (13) and other domains are not.
        expect(AccessHint.isDaemonRefusal(refusal), "EPERM refusal")
        expect(AccessHint.isDaemonRefusal("NSPOSIXErrorDomain 1 "), "bare EPERM refusal")
        expect(!AccessHint.isDaemonRefusal("NSPOSIXErrorDomain 13 Permission denied"), "EACCES is not EPERM")
        expect(!AccessHint.isDaemonRefusal("NSFileProviderErrorDomain -1005 x"), "other domain")

        // No failures, no hint.
        expect(AccessHint.hint(grantErrors: [], carrier: .container, siriPresent: false) == nil,
               "no failures gives no hint")

        // Fallback or missing carrier points at iCloud Drive, whatever the error.
        expect(AccessHint.hint(grantErrors: [refusal], carrier: .container, siriPresent: false) == .enableICloudDrive,
               "container carrier")
        expect(AccessHint.hint(grantErrors: ["could not build the carrier bookmark"], carrier: .missing,
                               siriPresent: true) == .enableICloudDrive,
               "no carrier")

        // iCloud carrier refused: report the Siri state, never claim it is the cause.
        expect(AccessHint.hint(grantErrors: [refusal], carrier: .iCloud, siriPresent: false)
               == .daemonRefused(siriAbsent: true), "refused without Siri")
        expect(AccessHint.hint(grantErrors: [refusal], carrier: .iCloud, siriPresent: true)
               == .daemonRefused(siriAbsent: false), "refused with Siri")

        // iCloud carrier with an unrelated failure: nothing specific to say.
        expect(AccessHint.hint(grantErrors: ["NSFileProviderErrorDomain -1005 x"], carrier: .iCloud,
                               siriPresent: true) == nil, "unrelated failure")

        // Unknown carrier string maps to .unknown and gives no carrier hint.
        expect(CarrierKind(shimValue: "icloud") == .iCloud, "parse icloud")
        expect(CarrierKind(shimValue: "container") == .container, "parse container")
        expect(CarrierKind(shimValue: "none") == .missing, "parse none")
        expect(CarrierKind(shimValue: "???") == .unknown, "parse unknown")
        expect(AccessHint.hint(grantErrors: [refusal], carrier: .unknown, siriPresent: false) == nil,
               "unknown carrier")

        print("AccessHintTests: all checks passed")
    }

    static func expect(_ condition: Bool, _ name: String) {
        if !condition {
            FileHandle.standardError.write(Data("FAILED: \(name)\n".utf8))
            exit(1)
        }
    }
}
