// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension LockScreenDesign.Palette {
    var colors: [Color] {
        switch self {
        case .dusk:
            return [Color(red: 0.10, green: 0.08, blue: 0.28), Color(red: 0.42, green: 0.34, blue: 0.81),
                    Color(red: 1, green: 0.68, blue: 0.56)]
        case .lagoon:
            return [Color(red: 0.02, green: 0.12, blue: 0.21), Color(red: 0.04, green: 0.52, blue: 0.58),
                    Color(red: 0.69, green: 0.96, blue: 0.85)]
        case .ember:
            return [Color(red: 0.22, green: 0.04, blue: 0.15), Color(red: 0.83, green: 0.24, blue: 0.24),
                    Color(red: 1, green: 0.79, blue: 0.44)]
        }
    }
}

// The same 390-point canvas is scaled for preview and export. The system clock
// and the non-interactive keypad are separate preview overlays.
struct LockScreenArtwork: View {
    let design: LockScreenDesign
    let height: CGFloat
    var keypad = false
    var preview = false

    var body: some View {
        ZStack {
            background
            if keypad {
                Color.black.opacity(0.38)
                keypadGrid
            } else {
                if preview {
                    VStack(spacing: 8) {
                        Image(systemName: "lock.fill").font(.title3)
                        Text(verbatim: "9:41").font(.system(size: 80, weight: .semibold, design: .rounded))
                    }
                    .position(x: 195, y: height * 0.18)
                }
                if !design.message.isEmpty {
                    Text(verbatim: design.message)
                        .font(.system(size: 18, weight: design.bold ? .bold : .medium, design: .rounded))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .minimumScaleFactor(0.60)
                        .frame(maxWidth: 292)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 24))
                        .frame(maxHeight: 102)
                        .position(x: 195, y: height * design.position)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: 390, height: height)
        .clipped()
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder private var background: some View {
        if let data = design.photo, let image = ThemeImages.image(data) {
            Image(decorative: image, scale: 1)
                .resizable().scaledToFill().frame(width: 390, height: height).clipped()
        } else {
            let colors = design.palette.colors
            LinearGradient(colors: colors, startPoint: .top, endPoint: UnitPoint(x: 0.55, y: 0.63))
            Circle()
                .fill(LinearGradient(colors: [.white, colors[2]], startPoint: .top, endPoint: .bottom))
                .frame(width: 123, height: 123)
                .shadow(color: colors[2].opacity(0.8), radius: 30)
                .position(x: 263, y: height * 0.46)
            ForEach(0..<5, id: \.self) { index in
                let base = height * (0.51 + CGFloat(index) * 0.066)
                let tilt: CGFloat = index.isMultiple(of: 2) ? 1 : -1
                Path { path in
                    path.move(to: CGPoint(x: 0, y: base - tilt * 42))
                    path.addCurve(to: CGPoint(x: 390, y: base + tilt * 15),
                                  control1: CGPoint(x: 152, y: base + tilt * 115),
                                  control2: CGPoint(x: 231, y: base - tilt * 120))
                    path.addLine(to: CGPoint(x: 390, y: height))
                    path.addLine(to: CGPoint(x: 0, y: height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [colors[0].opacity(0.28 + 0.13 * Double(index)), colors[0]],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
    }

    private var keypadGrid: some View {
        let diameter: CGFloat = design.smallKeys ? 65 : 79
        return VStack(spacing: 16) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 24) {
                    ForEach(0..<3, id: \.self) { column in
                        let digit = row == 3 ? 0 : row * 3 + column + 1
                        if row != 3 || column == 1 {
                            key(digit).frame(width: diameter, height: diameter)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private func key(_ digit: Int) -> some View {
        if design.digits.indices.contains(digit), let image = ThemeImages.image(design.digits[digit]) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
        } else {
            ZStack {
                Circle().fill(Color.white.opacity(0.22))
                Text(verbatim: String(digit))
                    .font(.system(size: 34, weight: design.bold ? .bold : .regular, design: .rounded))
            }
        }
    }

    @MainActor static func wallpaper(_ design: LockScreenDesign, pixels: CGSize) throws -> Data {
        let width = min(pixels.width, pixels.height)
        let height = max(pixels.width, pixels.height)
        guard width > 0, height <= 4096 else { throw DesignError.render }
        let content = Self(design: design, height: 390 * height / width)
        let renderer = ImageRenderer(content: content)
        renderer.scale = width / 390
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { throw DesignError.render }
        return try ThemeImages.encoded(image)
    }
}
