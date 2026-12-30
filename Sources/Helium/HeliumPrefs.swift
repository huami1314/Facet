// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumPrefs.swift
//  Facet · Helium
//
//  Swift-side mirror of HeliumPrefix.h. The HUD is a second process and reads
//  the plist directly, so both sides must agree on the path and notification
//  names. Keep these values in sync with HeliumPrefix.h.
//

import Foundation

/// Helium's own preference file (schema shared with the HUD process).
let USER_DEFAULTS_PATH = "/var/mobile/Library/Preferences/com.leemin.helium.plist"

/// HUD → app: the overlay finished loading.
let NOTIFY_LAUNCHED_HUD = "com.leemin.notification.hud.launched"
/// App → HUD: dismiss the overlay.
let NOTIFY_DISMISSAL_HUD = "com.leemin.notification.hud.dismissal"
/// App → HUD: preferences changed, reload the widgets.
let NOTIFY_RELOAD_HUD = "com.leemin.notification.hud.reload"

/// Thin Swift wrappers around the bridged C HUD launcher.
enum HeliumHUD {
    static var isEnabled: Bool { HeliumIsHUDEnabled() }

    static func setEnabled(_ enabled: Bool) {
        HeliumSetHUDEnabled(enabled)
    }

    /// Starts/stops the HUD and calls back on the main queue once the overlay
    /// reported itself (or the 5 s timeout elapsed).
    static func setEnabled(_ enabled: Bool, completion: @escaping () -> Void) {
        HeliumSetHUDEnabled(enabled)
        HeliumWaitForHUDNotification({ completion() }, enabled)
    }

    static func notifyReload() {
        DarwinNotificationCenter.default.post(name: NOTIFY_RELOAD_HUD)
    }
}

/// Helium registers bundled and user fonts before rendering; its standalone app
/// did that in `MainApplicationDelegate`, which Facet does not have. Widget
/// settings need the family list, so the tool page bootstraps it once.
enum HeliumFonts {
    private static var bootstrapped = false

    static func bootstrapIfNeeded() {
        guard !bootstrapped else { return }
        bootstrapped = true

        let bundleFonts = (Bundle.main.resourcePath ?? "") + "/fonts"
        FontUtils.loadFonts(fromFolder: bundleFonts)
        if let documents = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first {
            FontUtils.loadFonts(fromFolder: documents)
        }
        FontUtils.loadAllFonts()
    }
}
