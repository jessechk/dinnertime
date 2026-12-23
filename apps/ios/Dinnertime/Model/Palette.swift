import SwiftUI
import UIKit

/// Colours for one recipe's screens, taken from its photo (docs/PLAN.md, "Colour from photos").
struct RecipePalette {
    /// Behind the title area; the photo fades into it. White text on it has contrast of at least 6:1.
    let heroColor: UIColor
    /// Small coloured text on the photo-coloured areas (title area, header, cook mode), taken from the photo.
    /// At least 4.5:1 on the hero (and well above that on the black page). Used for all accent text on a recipe.
    let accentColor: UIColor
    /// Darkened photo accent for small headings on light-mode cards (at least 5:1 on white).
    let lightAccentColor: UIColor
    /// Cook mode background gradient.
    let cookTopColor: UIColor
    let cookBottomColor: UIColor

    var hero: Color { Color(heroColor) }
    var accent: Color { Color(accentColor) }
    /// Adaptive photo accent for headings on the recipe page (lightened on dark, darkened on light).
    var pageAccent: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? accentColor : lightAccentColor
        })
    }
    /// The app bronze accent colour, complementing the warm creamy light canvas.
    var bronze: Color { Color(RecipePalette.bronze) }
    var cookTop: Color { Color(cookTopColor) }
    var cookBottom: Color { Color(cookBottomColor) }

    static let fallback = RecipePalette(hue: 0.07, saturation: 0.45)
    /// App-wide rich bronze accent. Dark mode `#D4A36A` (luminous warm bronze), light mode `#8C5A2B` (rich burnished bronze).
    static let bronze = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0xD4 / 255, green: 0xA3 / 255, blue: 0x6A / 255, alpha: 1) : UIColor(red: 0x8C / 255, green: 0x5A / 255, blue: 0x2B / 255, alpha: 1)
    }
    /// High-contrast foreground text/icon colour on top of `RecipePalette.bronze`.
    static let onBronze = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    }
    /// Main recipe, list & auth page backdrop: subtle warm stone-grey in light mode, pure black in dark mode.
    static let pageBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : UIColor(red: 0xF4 / 255, green: 0xF3 / 255, blue: 0xF0 / 255, alpha: 1)
    }
    /// Elevated card surface (ingredient rows, info cards, note cards, form fields).
    static let cardBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : .white
    }
    /// Full-width capsule action buttons at the bottom of a recipe ("Start Cooking", "Mark as Cooked", "Add Notes").
    static let actionButtonBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : UIColor(red: 0xE8 / 255, green: 0xE6 / 255, blue: 0xE2 / 255, alpha: 1)
    }
    /// Neutral chip & thumbnail placeholder fill.
    static let chipBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.14, alpha: 1) : UIColor(red: 0xEA / 255, green: 0xE8 / 255, blue: 0xE4 / 255, alpha: 1)
    }

    init(hue: Double, saturation: Double) {
        let s = min(max(saturation, 0.25), 0.65)
        var heroBrightness = 0.55
        while heroBrightness > 0.2,
              Contrast.ratio(.white, HSB(hue, s, heroBrightness).uiColor) < 6 { heroBrightness -= 0.02 }
        heroColor = HSB(hue, s, heroBrightness).uiColor

        // Analogous to the main colour, nudged towards yellow, then lightened until readable on the hero.
        let accentHue = (hue + 0.03).truncatingRemainder(dividingBy: 1)
        var accentSaturation = min(max(saturation, 0.45), 0.8)
        while accentSaturation > 0.1,
              Contrast.ratio(HSB(accentHue, accentSaturation, 1).uiColor, heroColor) < 4.5 { accentSaturation -= 0.04 }
        accentColor = HSB(accentHue, accentSaturation, 1).uiColor

        // Vibrant, readable version of the photo hue for bold headings on light mode (#F4F3F0 & white).
        // High saturation prevents dark-yellow/olive muddiness; 3.6:1 on #F4F3F0 (~4.0:1 on white)
        // keeps bold STEP N and card titles bright and punchy while remaining easy to read.
        let lightSurface = UIColor(red: 0xF4 / 255, green: 0xF3 / 255, blue: 0xF0 / 255, alpha: 1)
        // Yellow-gold hues look muddy olive when darkened; nudge them slightly warmer toward golden-amber.
        let lightHue = (hue > 0.09 && hue < 0.20) ? max(0.075, hue - 0.025) : hue
        let lightSat = min(max(saturation * 1.4, 0.78), 0.96)
        var lightBrightness = 0.84
        while lightBrightness > 0.30,
              Contrast.ratio(HSB(lightHue, lightSat, lightBrightness).uiColor, lightSurface) < 3.6 { lightBrightness -= 0.02 }
        lightAccentColor = HSB(lightHue, lightSat, lightBrightness).uiColor

        cookTopColor = HSB(hue, s * 0.9, heroBrightness * 0.95).uiColor
        cookBottomColor = HSB(hue, s * 0.8, 0.13).uiColor
    }
}

enum PaletteExtractor {
    /// Finds the photo's main colour: the hue with the most strongly coloured pixels, ignoring greys,
    /// near-black and near-white. Works on a 48×48 copy, so it is fast.
    static func palette(for image: UIImage) -> RecipePalette {
        guard let cg = image.cgImage, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return .fallback }
        let n = 48
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return .fallback }

        let bins = 36
        var weight = [Double](repeating: 0, count: bins)
        var sumX = [Double](repeating: 0, count: bins), sumY = sumX, sumS = sumX
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let hsb = HSB(r: Double(pixels[i]) / 255, g: Double(pixels[i + 1]) / 255, b: Double(pixels[i + 2]) / 255)
            guard hsb.s > 0.15, hsb.b > 0.15, hsb.b < 0.97 else { continue }
            let w = hsb.s * (1 - abs(hsb.b - 0.6))
            let bin = min(Int(hsb.h * Double(bins)), bins - 1)
            weight[bin] += w
            sumX[bin] += cos(hsb.h * 2 * .pi) * w
            sumY[bin] += sin(hsb.h * 2 * .pi) * w
            sumS[bin] += hsb.s * w
        }
        // Smooth across neighbouring hues so one colour split over two bins still wins.
        var best = 0, bestWeight = 0.0
        for b in 0..<bins {
            let w = weight[(b + bins - 1) % bins] * 0.5 + weight[b] + weight[(b + 1) % bins] * 0.5
            if w > bestWeight { best = b; bestWeight = w }
        }
        guard bestWeight > 0 else { return .fallback }
        let group = [(best + bins - 1) % bins, best, (best + 1) % bins]
        let x = group.map { sumX[$0] }.reduce(0, +), y = group.map { sumY[$0] }.reduce(0, +)
        let w = group.map { weight[$0] }.reduce(0, +), s = group.map { sumS[$0] }.reduce(0, +)
        var hue = atan2(y, x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        return RecipePalette(hue: hue, saturation: s / w)
    }
}

struct HSB {
    var h: Double, s: Double, b: Double

    init(_ h: Double, _ s: Double, _ b: Double) { self.h = h; self.s = s; self.b = b }

    init(r: Double, g: Double, b: Double) {
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var hue = 0.0
        if delta > 0 {
            if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { hue = (b - r) / delta + 2 }
            else { hue = (r - g) / delta + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.init(hue, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    var uiColor: UIColor { UIColor(hue: h, saturation: s, brightness: b, alpha: 1) }
}

enum Contrast {
    static func ratio(_ a: UIColor, _ b: UIColor) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ c: CGFloat) -> Double {
            let c = Double(c)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
}
