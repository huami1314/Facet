// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetEntry.swift
//  Facet
//
//  Bridges the C `main()` in main.mm to the SwiftUI `App` lifecycle. Before the
//  Helium merge this was `@main struct FacetApp: App`; the attribute moved to
//  main.mm so `Facet -hud` can boot the HUD instead of the app UI.
//

import SwiftUI

@_cdecl("FacetRunMain")
public func FacetRunMain() -> Int32 {
    FacetApp.main()
    return 0
}
