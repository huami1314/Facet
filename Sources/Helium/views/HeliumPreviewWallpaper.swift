// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumPreviewWallpaper.swift
//  Facet · Helium
//
//  Helium previewed widgets on a wallpaper that lived in its own Assets.car.
//  Facet ships the same idea as an asset (`HeliumWallpaper`) with a gradient
//  fallback so a missing asset can never crash the editor with force-unwrap.
//

import SwiftUI

struct HeliumPreviewWallpaper: View {
    var body: some View {
        if let image = UIImage(named: "HeliumWallpaper") {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.28),
                                    Color(red: 0.35, green: 0.22, blue: 0.42)],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
        }
    }
}
