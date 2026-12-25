import AppKit
import SwiftUI

/// Where a song had got to at a moment, so the rest can be worked out without asking again.
struct Playhead: Equatable {
    var position: TimeInterval
    var duration: TimeInterval
    var playing: Bool
    var at: Date

    func now(_ date: Date = .now) -> TimeInterval {
        min(duration, max(0, position + (playing ? date.timeIntervalSince(at) : 0)))
    }

    /// Spotify says where it is. Music only gives the length, so its position is counted from the start
    /// of the song, and corrected by asking the app if you've allowed that.
    static func update(_ old: Playhead?, sameSong: Bool, playing: Bool, _ info: [AnyHashable: Any], date: Date = .now) -> Playhead? {
        func number(_ key: String) -> Double? { (info[key] as? NSNumber)?.doubleValue }
        let length = (number("Duration") ?? number("Total Time")).map { $0 / 1000 } ?? (sameSong ? old?.duration : nil)
        guard let length, length > 0 else { return nil }
        let position = number("Playback Position") ?? (sameSong ? old?.now(date) : nil) ?? 0
        return Playhead(position: position, duration: length, playing: playing, at: date)
    }
}

/// The part that's played is a moving squiggle, and the rest is a straight line. Drag to move through the song.
struct SquiggleSlider: View {
    let playhead: Playhead
    let seek: (TimeInterval) -> Void
    @State private var dragged: Double?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { box in
            TimelineView(.animation(minimumInterval: still ? 1 : 1 / 30, paused: !playhead.playing)) { context in
                let fraction = dragged ?? playhead.now(context.date) / playhead.duration
                Canvas { drawing, size in draw(&drawing, size, fraction, context.date) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged = min(1, max(0, $0.location.x / box.size.width)) }
                .onEnded { _ in
                    if let dragged { seek(dragged * playhead.duration) }
                    dragged = nil
                })
        }
        .frame(height: 20)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel("Position in song")
        .accessibilityValue("\(Self.time(playhead.now())) of \(Self.time(playhead.duration))")
        .accessibilityAdjustableAction { seek(min(playhead.duration, max(0, playhead.now() + ($0 == .increment ? 10 : -10)))) }
    }

    private func draw(_ drawing: inout GraphicsContext, _ size: CGSize, _ fraction: Double, _ date: Date) {
        let inset: CGFloat = 2, middle = size.height / 2
        let head = inset + (size.width - inset * 2) * fraction
        // It goes flat when paused or while you drag, like Android's.
        let height: CGFloat = playhead.playing && dragged == nil ? 3.5 : 0, length: CGFloat = 20
        let drift = still ? 0 : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4 * length

        var rest = Path()
        rest.move(to: CGPoint(x: min(head + 6, size.width - inset), y: middle))
        rest.addLine(to: CGPoint(x: size.width - inset, y: middle))
        drawing.stroke(rest, with: .color(.white.opacity(0.4)), style: .init(lineWidth: 3, lineCap: .round))

        var played = Path()
        for x in stride(from: inset, through: max(inset, head - 5), by: 1) {
            // Ease in at both ends so the squiggle meets the line and the handle cleanly.
            let ease = min(1, (x - inset) / 8, max(0, head - 5 - x) / 8)
            let point = CGPoint(x: x, y: middle + sin((x - drift) / length * 2 * .pi) * height * ease)
            if x == inset { played.move(to: point) } else { played.addLine(to: point) }
        }
        drawing.stroke(played, with: .color(.white), style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))

        let tall: CGFloat = hovering || dragged != nil ? 18 : 14
        drawing.fill(Path(roundedRect: CGRect(x: head - 2, y: middle - tall / 2, width: 4, height: tall), cornerRadius: 2), with: .color(.white))
    }

    static func time(_ seconds: TimeInterval) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

/// Three small bars for the closed notch. Only an animation, not the real sound, which would need
/// permission to record. Core Animation runs it, so the app itself stays idle.
struct PlayingBars: NSViewRepresentable {
    var moving: Bool
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .init(x: 0, y: 0, width: 16, height: 14))
        view.wantsLayer = true
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.cgColor
            bar.cornerRadius = 1.25
            bar.frame = CGRect(x: CGFloat(i) * 4.5, y: 0, width: 2.5, height: 14)
            view.layer?.addSublayer(bar)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        for (i, bar) in (view.layer?.sublayers ?? []).enumerated() {
            bar.transform = CATransform3DMakeScale(1, [0.5, 0.9, 0.65, 0.4][i], 1)
            guard moving else { bar.removeAllAnimations(); continue }
            guard bar.animation(forKey: "play") == nil else { continue }
            let play = CABasicAnimation(keyPath: "transform.scale.y")
            play.fromValue = 0.25
            play.toValue = 1
            play.duration = [0.42, 0.56, 0.36, 0.5][i]
            play.autoreverses = true
            play.repeatCount = .infinity
            play.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            play.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            bar.add(play, forKey: "play")
        }
    }
}
