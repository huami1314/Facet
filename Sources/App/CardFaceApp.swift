// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetApp.swift
//

import SwiftUI

/// Entry point note: `@main` lives on the C `main()` in Sources/main.mm so the
/// same binary can also be spawned as the Helium HUD (`Facet -hud`).
/// `FacetEntry.swift` calls `FacetApp.main()` for normal launches.
struct FacetApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AppModel()
    @StateObject private var springboard = SpringBoardModel()
    @StateObject private var statusBar = StatusBarModel()
    @StateObject private var tones = ToneModel()
    @StateObject private var iconTheme = IconThemeModel()
    @StateObject private var badges = BadgeModel()
    @StateObject private var homeOrganizer = HomeOrganizerModel()

    init() {
        Hotd0g.consumeSavedTokens()
        KRWFileSelfTest.shared.startIfRequested()
        KRWAccessManager.shared.launchIfEnabled()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onChange(of: scenePhase) { phase in
                    if phase == .background {
                        KRWAccessManager.shared.prepareForBackground()
                    }
                }
                .environmentObject(model)
                .environmentObject(springboard)
                .environmentObject(statusBar)
                .environmentObject(tones)
                .environmentObject(iconTheme)
                .environmentObject(badges)
                .environmentObject(homeOrganizer)
        }
    }
}
