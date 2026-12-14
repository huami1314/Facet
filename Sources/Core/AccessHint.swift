// SPDX-License-Identifier: GPL-3.0-only
//
//  AccessHint.swift
//  Picks the one-line hint Diagnostics shows when grants fail. Pure logic with
//  no app dependencies, so Tests/AccessHintTests.swift can build it standalone.
//

import Foundation

/// Which bookmark the shim used as the carrier for forged FileProvider bookmarks.
enum CarrierKind: Equatable {
    /// The iCloud Drive folder's real bookmark.
    case iCloud
    /// The app container with a synthetic blob, used when iCloud Drive is off.
    case container
    /// Neither could be built.
    case missing
    case unknown

    init(shimValue: String) {
        switch shimValue {
        case "icloud": self = .iCloud
        case "container": self = .container
        case "none": self = .missing
        default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .iCloud: return "iCloud Drive"
        case .container: return "app container (iCloud Drive unavailable)"
        case .missing: return "none"
        case .unknown: return "unknown"
        }
    }
}

enum AccessHint: Equatable {
    /// Grants failed on the fallback carrier or with no carrier at all.
    case enableICloudDrive
    /// siriactionsd refused (EPERM) even with the iCloud Drive carrier. The
    /// Siri state is reported, not blamed: free-account builds without the
    /// entitlement work on some devices.
    case daemonRefused(siriAbsent: Bool)

    /// The shim formats daemon errors as "<domain> <code> <description>", so an
    /// EPERM refusal reads "NSPOSIXErrorDomain 1 …". The trailing space keeps
    /// EACCES (13) and other codes out.
    static func isDaemonRefusal(_ detail: String) -> Bool {
        detail.contains("NSPOSIXErrorDomain 1 ")
    }

    static func hint(grantErrors: [String], carrier: CarrierKind, siriPresent: Bool) -> AccessHint? {
        guard !grantErrors.isEmpty else { return nil }
        switch carrier {
        case .container, .missing:
            return .enableICloudDrive
        case .iCloud:
            guard grantErrors.contains(where: isDaemonRefusal) else { return nil }
            return .daemonRefused(siriAbsent: !siriPresent)
        case .unknown:
            return nil
        }
    }
}
