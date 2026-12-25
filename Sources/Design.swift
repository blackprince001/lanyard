import SwiftUI

/// Flat staff-badge colours, a step deeper in dark mode so a full panel doesn't glare.
/// Each is dark enough for its text (white, or ink on orange) at small sizes.
enum Palette {
    static let blue = Color(light: 0x1F66FF, dark: 0x1B57DB), purple = Color(light: 0x7A45F5, dark: 0x673AD1)
    static let orange = Color(light: 0xF98A0B, dark: 0xE27C08), red = Color(light: 0xE0291E, dark: 0xBF241A)
    static let green = Color(light: 0x00823D, dark: 0x006F35)
    static let pink = Color(light: 0xD4246C, dark: 0xB01C59), teal = Color(light: 0x007A8A, dark: 0x006573)
    /// Text on orange, and the pills. The same in both themes.
    static let ink = Color(hex: 0x141416)
    /// The open panel and its text. Dark is lifted off black so the notch still reads as a slot.
    static let panel = Color(light: 0xFFFFFF, dark: 0x232327), text = Color(light: 0x141416, dark: 0xF5F5F7)
}

extension Color {
    /// Follows the system's light or dark setting, and changes as soon as it does.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }

    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension View {
    /// Large, medium weight and tightly spaced, like the reference.
    func display(_ size: CGFloat) -> some View {
        font(.system(size: size, weight: .medium)).tracking(-size * 0.04)
    }
    func label(_ size: CGFloat = 13) -> some View {
        font(.system(size: size, weight: .medium)).tracking(-size * 0.012)
    }
}

/// Hangs from the top of the screen: small outward curves where it meets the edge, round corners below.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = edge(in: rect)
        path.closeSubpath()
        return path
    }

    /// The visible outline, left to right, without the side on the screen's edge.
    func edge(in r: CGRect) -> Path {
        let bottom = min(radius, r.height - flare, (r.width - 2 * flare) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare, y: r.minY + flare), control: CGPoint(x: r.minX + flare, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + flare, y: r.maxY - bottom))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare + bottom, y: r.maxY), control: CGPoint(x: r.minX + flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare - bottom, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - flare, y: r.maxY - bottom), control: CGPoint(x: r.maxX - flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - flare, y: r.minY))
        return p
    }
}

struct NotchEdge: Shape {
    var flare: CGFloat, radius: CGFloat
    func path(in rect: CGRect) -> Path { NotchShape(flare: flare, radius: radius).edge(in: rect) }
}

/// The black pill from the reference.
struct PillStyle: ButtonStyle {
    var small = false
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, small: small) }

    private struct Pill: View {
        let configuration: Configuration
        let small: Bool
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            configuration.label
                .label(small ? 12 : 14)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, small ? 12 : 18)
                .frame(height: small ? 28 : 38)
                .background(hovering ? Color(hex: 0x34343A) : Palette.ink, in: Capsule())
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

struct QuietStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}
