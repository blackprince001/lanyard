import SwiftUI

/// The badge from the app icon, with eyes. It hangs beside the notch, watches the pointer, shows how your agents and jobs are doing,
/// and is the quick way to your agents.
struct Companion: View {
    enum Mood { case calm, working, needsYou, happy, sad }
    let model: AppModel
    @State private var eyes = 1.0
    @State private var glance: CGFloat?
    @State private var swing = Self.rest
    @Environment(\.accessibilityReduceMotion) private var still

    private static let rest = -5.0

    /// The width of the badge, how far below the screen's edge it hangs, and how far its middle is from the notch.
    private var place: (width: CGFloat, drop: CGFloat, x: CGFloat) {
        let top = model.notch.height
        return model.mode == .alert ? (52, top + 6, 64) : (top * 0.6, top * 0.16, Layout.companion / 2)
    }

    var body: some View {
        let mood = model.mood, big = model.mode == .alert, place = place
        let white = big || model.mode == .detail(.agents)
        let look = still ? .zero : CGSize(width: glance ?? model.gaze.width, height: glance == nil ? model.gaze.height : 0.4)
        VStack(spacing: 0) {
            Color.clear.frame(height: place.drop)
            BadgeFace(mood: mood, look: look, eyes: eyes, white: white, width: place.width)
        }
        // The strap goes from the screen's edge through the slot.
        .overlay(alignment: .top) {
            Rectangle().fill(white ? Palette.ink : Color(hex: 0xF9A20B))
                .frame(width: place.width * 0.2, height: place.drop + place.width * 0.18)
        }
        .rotationEffect(.degrees(swing), anchor: .top)
        .offset(x: model.notch.width / 2 + place.x)
        // The Agents badge and the alert's button do the same, for the keyboard and VoiceOver.
        .onTapGesture {
            if model.mode != .alert { model.show(.detail(.agents)) } else if let action = model.alert?.action { model.perform(action) }
        }
        .accessibilityHidden(true)
        .animation(still ? nil : .easeOut(duration: 0.16), value: look)
        .onChange(of: mood) { _, mood in if [.needsYou, .happy, .sad].contains(mood) { sway() } }
        .onChange(of: big) { _, big in if big { sway() } }
        .task(id: still) {
            while !still, !Task.isCancelled {
                guard (try? await Task.sleep(for: .seconds(.random(in: 2.6...6)))) != nil else { return }
                withAnimation(.easeOut(duration: 0.07)) { eyes = 0.1 }
                try? await Task.sleep(for: .milliseconds(90))
                withAnimation(.easeOut(duration: 0.09)) { eyes = 1 }
            }
        }
        // While something runs it reads along, and looks up at you now and then.
        .task(id: mood == .working && !still) {
            defer { glance = nil }
            while mood == .working, !still, !Task.isCancelled {
                for next: CGFloat? in [-0.8, 0.8, nil] {
                    glance = next
                    guard (try? await Task.sleep(for: .milliseconds(next == nil ? 3000 : 900))) != nil else { return }
                }
            }
        }
    }

    private func sway() {
        guard !still else { return }
        withAnimation(.easeOut(duration: 0.12)) { swing = 14 } completion: {
            withAnimation(.interpolatingSpring(stiffness: 90, damping: 5)) { swing = Self.rest }
        }
    }
}

/// The badge itself, in the icon's proportions: 436 by 480, with the slot near the top.
private struct BadgeFace: View {
    let mood: Companion.Mood
    let look: CGSize
    let eyes: Double
    /// White on coloured panels, so it shows on all of them.
    let white: Bool
    let width: CGFloat

    var body: some View {
        let ink = white ? Palette.ink : .white
        let line = StrokeStyle(lineWidth: width * 0.09, lineCap: .round)
        RoundedRectangle(cornerRadius: width * 0.21, style: .continuous)
            .fill(white ? .white : Color(hex: 0x1F66FF))
            .frame(width: width, height: width * 1.1)
            .overlay(alignment: .top) {
                Capsule().fill(ink.opacity(white ? 0.2 : 1)).frame(width: width * 0.4, height: width * 0.1).padding(.top, width * 0.12)
            }
            .overlay {
                VStack(spacing: width * 0.1) {
                    HStack(spacing: width * 0.2) {
                        ForEach(0..<2, id: \.self) { _ in
                            if mood == .happy {
                                Bow(up: true).stroke(ink, style: line).frame(width: width * 0.2, height: width * 0.12)
                            } else {
                                let open = mood == .needsYou ? 0.34 : mood == .sad ? 0.18 : 0.27
                                Capsule().fill(ink)
                                    .frame(width: width * (mood == .needsYou ? 0.24 : 0.17), height: width * open)
                                    .scaleEffect(y: eyes)
                            }
                        }
                    }
                    if mood == .happy || mood == .sad {
                        Bow(up: mood == .sad).stroke(ink, style: line).frame(width: width * 0.26, height: width * 0.09)
                    }
                }
                .offset(x: look.width * width * 0.13, y: width * 0.14 + look.height * width * 0.08)
            }
    }
}

private struct Bow: Shape {
    let up: Bool
    func path(in r: CGRect) -> Path {
        let ends = up ? r.maxY : r.minY
        return Path {
            $0.move(to: CGPoint(x: r.minX, y: ends))
            $0.addQuadCurve(to: CGPoint(x: r.maxX, y: ends), control: CGPoint(x: r.midX, y: up ? r.minY - r.height : r.maxY + r.height))
        }
    }
}

extension AppModel {
    var mood: Companion.Mood {
        if mode == .alert, let alert { return alert.mood }
        if wing != nil { return .needsYou }
        return agents.contains { $0.state == .working } || jobs.contains(where: \.running) ? .working : .calm
    }

    /// Where the companion looks, from -1 to 1 each way. In quarters, so it isn't redrawn for every pixel the pointer moves.
    static func gaze(from: CGPoint, to: CGPoint) -> CGSize {
        func step(_ distance: CGFloat) -> CGFloat { (max(-1, min(1, distance / 320)) * 4).rounded() / 4 }
        return CGSize(width: step(to.x - from.x), height: step(from.y - to.y))
    }
}
