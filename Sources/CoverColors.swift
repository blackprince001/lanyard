import AppKit
import SwiftUI

/// Turns a cover into a soft wash of its own colours, the way BlurHash does: keep only the
/// slowest few waves of the picture and draw it again from those.
enum CoverColors {
    private static let side = 32, waves = 4
    /// How bright the wash may get, as WCAG luminance. The top keeps white text above 4.5:1,
    /// and the bottom keeps a black cover apart from the panel and the pills.
    static let luminance = 0.045...0.165

    static func wash(_ cover: NSImage) -> CGImage? {
        guard let source = cover.cgImage(forProposedRect: nil, context: nil, hints: nil), let small = context() else { return nil }
        small.interpolationQuality = .high
        small.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = small.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        let cosines = (0..<waves).map { wave in (0..<side).map { cos(.pi * Double(wave) * (Double($0) + 0.5) / Double(side)) } }
        var strengths = [SIMD3<Double>](repeating: .zero, count: waves * waves)
        for y in 0..<side {
            for x in 0..<side {
                let at = (y * side + x) * 4
                let color = SIMD3(linear(pixels[at]), linear(pixels[at + 1]), linear(pixels[at + 2]))
                for v in 0..<waves { for u in 0..<waves { strengths[v * waves + u] += color * (cosines[u][x] * cosines[v][y]) } }
            }
        }
        for v in 0..<waves {
            for u in 0..<waves {
                // Faster waves count for less, or a hard edge in the cover would ripple across the wash.
                let share = exp(-0.14 * Double(u * u + v * v))
                strengths[v * waves + u] *= share * (u == 0 ? 1.0 : 2.0) * (v == 0 ? 1.0 : 2.0) / Double(side * side)
            }
        }

        guard let out = context(), let drawn = out.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for y in 0..<side {
            for x in 0..<side {
                var color = SIMD3<Double>.zero
                for v in 0..<waves { for u in 0..<waves { color += strengths[v * waves + u] * (cosines[u][x] * cosines[v][y]) } }
                color = readable(color)
                let at = (y * side + x) * 4
                for i in 0..<3 { drawn[at + i] = encoded(color[i]) }
                drawn[at + 3] = 255
            }
        }
        return out.makeImage()
    }

    /// Averaging dulls colours, so this brings some back, most of all in muted covers. Then it eases
    /// the brightness into the range above. Cutting it off there would leave visible edges.
    private static func readable(_ color: SIMD3<Double>) -> SIMD3<Double> {
        let color = color.clamped(lowerBound: .zero, upperBound: .one)
        let top = color.max(), depth = top > 0 ? (top - color.min()) / top : 0
        let peak = SIMD3(repeating: top)
        let vivid = depth > 0 ? peak - (peak - color) * (pow(depth, 0.6) / depth) : color
        let now = brightness(vivid)
        let wanted = luminance.lowerBound + (luminance.upperBound - luminance.lowerBound) * now * 1.15 / (now + 0.15)
        // Near black there's hardly any colour to scale up, so grey makes up the rest.
        let scale = min(wanted / max(now, 0.0001), 2)
        return vivid * scale + SIMD3(repeating: wanted - now * scale)
    }

    /// The wash as one colour.
    static func average(_ wash: CGImage) -> Color {
        guard let data = wash.dataProvider?.data as Data?, data.count >= 4 else { return Badge.music.color }
        var sum = SIMD3<Double>.zero
        for at in stride(from: 0, to: data.count - 3, by: 4) { sum += SIMD3(Double(data[at]), Double(data[at + 1]), Double(data[at + 2])) }
        sum /= Double(data.count / 4) * 255
        return Color(.sRGB, red: sum.x, green: sum.y, blue: sum.z)
    }

    static func brightness(_ color: SIMD3<Double>) -> Double { (color * SIMD3(0.2126, 0.7152, 0.0722)).sum() }

    static func linear(_ byte: UInt8) -> Double {
        let value = Double(byte) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> UInt8 {
        let value = min(1, max(0, value))
        return UInt8(((value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055) * 255).rounded())
    }

    private static func context() -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

/// What the music badge is made of: the cover's colours, or pink while there's no cover.
struct MusicFill: View {
    let wash: CGImage?
    /// What's underneath, which shows while things fade. Pink would flash there, so it comes from the cover too.
    static func base(_ wash: CGImage?) -> Color { wash.map(CoverColors.average) ?? Badge.music.color }
    var body: some View {
        ZStack {
            Self.base(wash)
            if let wash {
                Image(decorative: wash, scale: 1).resizable().interpolation(.high)
                    .id(ObjectIdentifier(wash))
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: wash.map(ObjectIdentifier.init))
        // Rounded as one layer, so the colour underneath doesn't show around the corners.
        .compositingGroup()
        .accessibilityHidden(true)
    }
}
