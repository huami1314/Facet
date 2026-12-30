// SPDX-License-Identifier: GPL-3.0-only
//
//  IconColorSort.swift
//  Sorts Home Screen app icons by the dominant colour of their icon, producing a
//  "rainbow" order. Colours are analysed in OKLab/OKLCH so that very dark or very
//  light pixels don't vote for arbitrary hues.
//
//  Icon source, in order:
//    0. A custom icon the user has applied (theme pack or Custom App Icons), so the
//       sort matches what's actually on the Home Screen.
//    1. The system-rendered icon for Apple's built-in apps (FacetAppIconImage).
//    2. The App Store artwork via the public iTunes Lookup API, for other apps.
//  Apps with no obtainable icon yield no colour and sort last.
//

import UIKit

/// Which key a `.sort` plan orders by.
enum OrganizerSortKey {
    case name
    case color
}

// MARK: - Colour model

struct IconColor {
    enum Kind: Int { case chromatic = 0, multicolor = 1, neutral = 2 }
    let kind: Kind
    /// Representative colour, OKLCH. L 0…1, C ≈ 0…0.37, h in degrees [0, 360).
    let L: Double
    let C: Double
    let h: Double
    /// Number of significant hue peaks (1 for a plain colour icon).
    let peaks: Int
    /// Share of the icon's surface counted as "coloured".
    let coloredShare: Double

    /// Same colour in HSB, for callers that work in HSB.
    var hsb: IconHSB {
        let (r, g, b) = oklabToSRGB(L: L, a: C * cos(h * .pi / 180), b: C * sin(h * .pi / 180))
        var hh: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&hh, saturation: &s, brightness: &v, alpha: nil)
        return IconHSB(h: Double(hh), s: Double(s), v: Double(v))
    }
}

struct IconHSB {
    let h: Double
    let s: Double
    let v: Double
}

/// Tuning knobs, OKLCH-based.
struct IconColorThresholds {
    /// A pixel is "coloured" at chroma ≥ this (~0.03 barely tinted, ~0.08 clearly coloured).
    var pixelMinChroma = 0.05
    /// Below this lightness hue is meaningless. Chroma already collapses for dark
    /// pixels, so this floor can stay low (a dark navy background still counts).
    var pixelMinL = 0.15
    /// Icon is neutral (white/grey/black) when less than this share of it is coloured.
    var minColoredShare = 0.22
    /// Multicolour logos on white/black often have only 15–30 % coloured surface:
    /// they are tested for multicolour down to this share.
    var multicolorMinColoredShare = 0.10
    /// A hue peak counts if it holds ≥ this share of the coloured pixels.
    var peakShare = 0.12
    /// Multicolour needs ≥ this many significant peaks…
    var multicolorPeaks = 3
    /// …a main peak smaller than this share…
    var multicolorMaxMainShare = 0.45
    /// …and colours that do NOT fit in one 120° arc for ≥ this share (otherwise it's
    /// a gradient/analogous icon, e.g. Instagram, which stays chromatic).
    var gradientArcShare = 0.75
    /// Rainbow starts at this OKLCH hue (0° puts pinks at the end next to magenta).
    var hueCut = 0.0
    /// Hue slice width for sorting, in degrees.
    var hueSlice = 15.0
}

// MARK: - Index

enum IconColorIndex {
    static var thresholds = IconColorThresholds()

    private static var cache: [String: IconColor?] = [:]   // .some(nil) => resolved, no colour
    private static let lock = NSLock()

    /// Cached colour, or nil when the app has no usable colour (or isn't resolved yet).
    static func color(for id: String) -> IconColor? {
        lock.lock(); defer { lock.unlock() }
        return cache[id] ?? nil
    }

    static func hsb(for id: String) -> IconHSB? { color(for: id)?.hsb }

    /// Order: chromatic rainbow → multicolour → neutral (light → dark) → no colour.
    static func less(_ a: String, _ b: String) -> Bool {
        let ka = sortKey(color(for: a)), kb = sortKey(color(for: b))
        if ka.group != kb.group { return ka.group < kb.group }
        if ka.slice != kb.slice { return ka.slice < kb.slice }
        if ka.tie != kb.tie { return ka.tie < kb.tie }
        return a < b
    }

    private static func sortKey(_ c: IconColor?) -> (group: Int, slice: Int, tie: Double) {
        guard let c else { return (3, 0, 0) }
        let t = thresholds
        switch c.kind {
        case .chromatic:
            let h = (c.h - t.hueCut + 360).truncatingRemainder(dividingBy: 360)
            return (0, Int(h / t.hueSlice), -c.L)     // within a slice: light → dark
        case .multicolor:
            return (1, -c.peaks, -c.L)
        case .neutral:
            return (2, 0, -c.L)                       // white → black
        }
    }

    /// Resolve the colour of every id BEFORE sorting (the comparator only reads the
    /// cache). Must be called off the main thread — it blocks on network.
    static func warmUp(_ ids: [String]) {
        var todo: [String] = []
        lock.lock()
        for id in ids where cache[id] == nil { todo.append(id) }
        lock.unlock()
        guard !todo.isEmpty else { return }

        // 0) A themed app shows its WebClip on the Home Screen, so the id being sorted
        //    is the WebClip's, not the app's. Colour it from the WebClip's own icon so
        //    the sort matches what's on screen rather than the App Store artwork.
        let themed = Dictionary(IconThemeStore.shared.loadRecords().map { ($0.webclipID, $0) },
                                uniquingKeysWith: { first, _ in first })
        var remaining: [String] = []
        for id in todo {
            if let record = themed[id],
               let data = IconThemeStore.shared.thumbnailData(for: record),
               let img = UIImage(data: data), let c = analyze(img) {
                store(id, c)
            } else {
                remaining.append(id)
            }
        }
        guard !remaining.isEmpty else { return }

        // 1) System-rendered icons (Apple's built-in apps).
        var needNet: [String] = []
        for id in remaining {
            if let img = mainThreadIcon(id), let c = analyze(img) {
                store(id, c)
            } else {
                needNet.append(id)
            }
        }
        guard !needNet.isEmpty else { return }

        // 2) App Store artwork for the rest. Downloaded icons are cached on disk, so a
        //    rate-limited run only misses a few and a re-run fills the gaps — the colour
        //    order stops shuffling from run to run.
        let artwork = fetchArtwork(needNet)
        for id in needNet {
            if let img = artwork[id], let c = analyze(img) {
                store(id, c)
            } else {
                store(id, nil)
            }
        }
    }

    // MARK: - App Store artwork (third-party apps)

    private static let artworkCacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FacetIconColorArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func artworkCachePath(_ id: String) -> URL {
        artworkCacheDir.appendingPathComponent(id).appendingPathExtension("png")
    }

    /// App Store artwork for each id that has one. A small icon is plenty for a colour,
    /// and each success is cached on disk so re-running fills any gaps a rate-limited
    /// pass left behind. Call off the main thread.
    private static func fetchArtwork(_ ids: [String]) -> [String: UIImage] {
        var images: [String: UIImage] = [:]
        var missing: [String] = []
        for id in ids {
            if let data = try? Data(contentsOf: artworkCachePath(id)), let img = UIImage(data: data) {
                images[id] = img
            } else {
                missing.append(id)
            }
        }
        guard !missing.isEmpty else { return images }

        let region = Locale.current.region?.identifier ?? "US"
        var urls: [String: URL] = [:]
        for start in stride(from: 0, to: missing.count, by: 20) {
            let chunk = missing[start ..< min(start + 20, missing.count)].joined(separator: ",")
            guard let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(chunk)&country=\(region)"),
                  let data = get(url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else { continue }
            for r in results {
                guard let bid = r["bundleId"] as? String,
                      let art = (r["artworkUrl100"] as? String) ?? (r["artworkUrl60"] as? String),
                      let u = URL(string: art) else { continue }
                urls[bid] = u
            }
        }

        let writeLock = NSLock()
        let group = DispatchGroup()
        let slots = DispatchSemaphore(value: 3)
        for (id, url) in urls {
            slots.wait(); group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                if let data = get(url), let img = UIImage(data: data) {
                    try? data.write(to: artworkCachePath(id))
                    writeLock.lock(); images[id] = img; writeLock.unlock()
                }
                slots.signal(); group.leave()
            }
        }
        group.wait()
        return images
    }

    private static func get(_ url: URL) -> Data? {
        // Retry transient failures: one dropped request used to lose a whole 20-app
        // lookup chunk, leaving those apps colourless for the run.
        for attempt in 0..<3 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.6 * Double(attempt)) }
            var result: Data?
            let done = DispatchSemaphore(value: 0)
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            URLSession.shared.dataTask(with: request) { data, response, _ in
                if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 20)
            if let result { return result }
        }
        return nil
    }

    // MARK: - helpers

    private static func store(_ id: String, _ c: IconColor?) {
        lock.lock(); cache[id] = .some(c); lock.unlock()
    }

    private static func mainThreadIcon(_ bundleID: String) -> UIImage? {
        if Thread.isMainThread { return FacetAppIconImage(bundleID) }
        var result: UIImage?
        DispatchQueue.main.sync { result = FacetAppIconImage(bundleID) }
        return result
    }

    // MARK: - Analysis

    private struct Lab {
        var L: Double; var a: Double; var b: Double
        var C: Double { (a * a + b * b).squareRoot() }
        var h: Double { let d = atan2(b, a) * 180 / .pi; return d < 0 ? d + 360 : d }
    }

    /// 32×32 sRGB pixels inside the rounded-rect icon shape, in OKLab.
    private static func pixels(_ image: UIImage) -> [Lab] {
        guard let cg = image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let n = 32
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
                                  bytesPerRow: n * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = ctx.data else { return [] }
        let buf = data.bindMemory(to: UInt8.self, capacity: n * n * 4)

        // iOS icon corner radius ≈ 22.4 % of the side (+0.5 px for antialiasing). This
        // also drops the opaque black corners some icons come back with.
        let side = Double(n), r = 0.2237 * side + 0.5
        var out: [Lab] = []
        out.reserveCapacity(n * n)
        for y in 0..<n {
            for x in 0..<n {
                let px = Double(x) + 0.5, py = Double(y) + 0.5
                let dx = max(r - px, 0, px - (side - r))
                let dy = max(r - py, 0, py - (side - r))
                if dx * dx + dy * dy > r * r { continue }
                let i = (y * n + x) * 4
                let a = Double(buf[i + 3]) / 255
                if a < 0.5 { continue }
                out.append(srgbToOKLab(min(Double(buf[i]) / 255 / a, 1),
                                       min(Double(buf[i + 1]) / 255 / a, 1),
                                       min(Double(buf[i + 2]) / 255 / a, 1)))
            }
        }
        return out
    }

    /// Dominant colour by surface (one vote per coloured pixel), with multicolour
    /// detection. Returns nil only when the image is unusable.
    private static func analyze(_ image: UIImage) -> IconColor? {
        let t = thresholds
        let px = pixels(image)
        guard !px.isEmpty else { return nil }

        let colored = px.filter { $0.C >= t.pixelMinChroma && $0.L >= t.pixelMinL }
        let share = Double(colored.count) / Double(px.count)

        func neutral() -> IconColor {
            let m = mean(px)
            return IconColor(kind: .neutral, L: m.L, C: m.C, h: m.h, peaks: 0, coloredShare: share)
        }
        if share < t.multicolorMinColoredShare || colored.isEmpty { return neutral() }

        // Circular hue histogram, 36 × 10°, lightly smoothed.
        let bins = 36
        var hist = [Double](repeating: 0, count: bins)
        var binOf = [Int](repeating: 0, count: colored.count)
        for (k, p) in colored.enumerated() {
            let b = min(bins - 1, Int(p.h / 10))
            binOf[k] = b; hist[b] += 1
        }
        let total = Double(colored.count)
        var work = [Double](repeating: 0, count: bins)
        for i in 0..<bins {
            let prev: Double = hist[(i + bins - 1) % bins]
            let cur: Double = hist[i]
            let next: Double = hist[(i + 1) % bins]
            work[i] = 0.25 * prev + 0.5 * cur + 0.25 * next
        }

        // Extract peaks one by one; each claims ±30° (7 bins) around its maximum.
        var peaks: [(share: Double, members: [Lab])] = []
        var claimed = Set<Int>()
        while peaks.count < 6 {
            guard let top = work.indices.max(by: { work[$0] < work[$1] }), work[top] > 0 else { break }
            let window = Set((-3...3).map { (top + $0 + bins) % bins }).subtracting(claimed)
            claimed.formUnion(window)
            for b in window { work[b] = 0 }
            let members = colored.indices.filter { window.contains(binOf[$0]) }.map { colored[$0] }
            let s = Double(members.count) / total
            if !peaks.isEmpty && s < t.peakShare { break }
            peaks.append((s, members))
        }
        guard let main = peaks.first else { return neutral() }
        let significant = peaks.filter { $0.share >= t.peakShare }.count

        // Best coverage of any contiguous 120° arc (12 bins): high = gradient, not multicolour.
        var bestArc = 0.0
        for start in 0..<bins {
            var s = 0.0
            for k in 0..<12 { s += hist[(start + k) % bins] }
            bestArc = max(bestArc, s / total)
        }

        // Representative colour = OKLab mean of the main peak's pixels.
        let rep = mean(main.members)

        if significant >= t.multicolorPeaks
            && main.share < t.multicolorMaxMainShare
            && bestArc < t.gradientArcShare {
            return IconColor(kind: .multicolor, L: rep.L, C: rep.C, h: rep.h,
                             peaks: significant, coloredShare: share)
        }
        if share < t.minColoredShare { return neutral() }
        return IconColor(kind: .chromatic, L: rep.L, C: rep.C, h: rep.h,
                         peaks: significant, coloredShare: share)
    }

    private static func mean(_ px: [Lab]) -> Lab {
        var s = Lab(L: 0, a: 0, b: 0)
        for p in px { s.L += p.L; s.a += p.a; s.b += p.b }
        let n = Double(max(px.count, 1))
        return Lab(L: s.L / n, a: s.a / n, b: s.b / n)
    }

    private static func srgbToOKLab(_ r: Double, _ g: Double, _ b: Double) -> Lab {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let r = lin(r), g = lin(g), b = lin(b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return Lab(L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                   a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                   b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}

/// OKLab → sRGB (0…1, clamped).
func oklabToSRGB(L: Double, a: Double, b: Double) -> (Double, Double, Double) {
    let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
    let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
    let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
    func gam(_ c: Double) -> Double {
        let c = min(max(c, 0), 1)
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }
    return (gam( 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            gam(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            gam(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
}
