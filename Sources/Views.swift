import ServiceManagement
import SwiftUI

enum Layout {
    static let window = CGSize(width: 860, height: 580)
    static let flare: CGFloat = 8
    static let wing: CGFloat = 52
    static let companion: CGFloat = 34
    static let tip: CGFloat = 8
    static let song: CGFloat = 36
    /// As wide as the notch, so it stays clear of the menu bar.
    @MainActor static func songWidth(_ model: AppModel) -> CGFloat { max(model.notch.width, 200) }
    /// Small badges sit in rows of three beside the music badge. A fourth row still fits the window.
    static let small: CGFloat = 88, gap: CGFloat = 8, tool: CGFloat = 36

    /// What the closed notch adds on each side. The companion has the right to itself, so it never moves.
    @MainActor static func sides(_ model: AppModel) -> (left: CGFloat, right: CGFloat) {
        guard model.mode == .closed else { return (0, 0) }
        let wing = model.wing == nil ? 0 : wing
        return model.showCompanion ? (wing == 0 ? 0 : wing + 18, companion) : (wing, wing)
    }
    /// How far the closed shape's middle is from the notch's.
    @MainActor static func shift(_ model: AppModel) -> CGFloat { (sides(model).right - sides(model).left) / 2 }

    @MainActor static func size(_ model: AppModel) -> CGSize {
        let top = model.notch.height
        switch model.mode {
        case .closed:
            return CGSize(width: model.notch.width + sides(model).left + sides(model).right, height: top)
        case .alert: return CGSize(width: 440, height: top + 134)
        case .overview: return CGSize(width: 754, height: fitted(model, top + 10 + grid(model) + 26))
        case .apps: return CGSize(width: 754, height: fitted(model, top + 220))
        case .detail, .custom, .tool, .tools: return CGSize(width: max(440, model.notch.width + 230), height: fitted(model, top + 150))
        }
    }
}

extension Layout {
    /// The measured height once there is one, and a guess until then.
    @MainActor static func fitted(_ model: AppModel, _ guess: CGFloat) -> CGFloat { min(model.heights[model.mode] ?? guess, window.height - 30) }
    @MainActor static func grid(_ model: AppModel) -> CGFloat {
        max(2, CGFloat((model.badges.count - 1 + 2) / 3)) * (small + gap) - gap
    }
}

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var still

    private var fill: Color {
        switch model.mode {
        case .closed: .black
        case .alert: model.alert?.color ?? .black
        case .overview, .apps, .tools: Palette.panel
        case .tool(let id): model.toolbox.tool(id)?.tint.color ?? Palette.panel
        case .custom(let id): model.customs.first { $0.id == id }?.tint.color ?? Palette.panel
        case .detail(.music): MusicFill.base(model.wash)
        case .detail(let badge): badge.color
        }
    }

    var body: some View {
        let size = Layout.size(model)
        let open = model.mode != .closed
        let shift = Layout.shift(model)
        let flare: CGFloat = open ? Layout.flare : 0
        let shape = NotchShape(flare: flare, radius: open ? 36 : 10)

        ZStack(alignment: .top) {
            if !open, model.showTips {
                Tips(model: model).offset(y: size.height + (model.songHangs ? Layout.song : 0)).transition(.opacity)
            }
            if !open, model.songHangs, let track = model.track {
                SongBadge(track: track, art: model.art, wash: model.wash, width: Layout.songWidth(model))
                    .offset(y: size.height)
                    .transition(still ? .opacity : .offset(y: -Layout.song).combined(with: .opacity))
            }
            shape.fill(fill)
                // Always there, so it changes size with the panel. Added on opening, it would sit at its final size inside the old one.
                .overlay { MusicFill(wash: model.wash).clipShape(shape).opacity(model.mode == .detail(.music) ? 1 : 0) }
                .shadow(color: .black.opacity(open ? 0.28 : 0), radius: 18, y: 8)
                .offset(x: shift)
            content
                .padding(.horizontal, flare)
                .frame(width: size.width + flare * 2, height: size.height, alignment: .top)
                .clipShape(shape)
                .offset(x: shift)
            // The badge's slot. With a real notch, the hardware sits exactly here.
            if open { slot }
            if !open, let timer = model.timer { TimerEdge(timer: timer).offset(x: shift) }
            if model.showCompanion, [.closed, .alert, .overview, .detail(.agents)].contains(model.mode) { Companion(model: model).transition(.opacity) }
        }
        .frame(width: size.width + flare * 2, height: size.height)
        .contextMenu { SettingsMenu(model: model) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.82), value: model.mode)
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.9), value: size.height)
        .animation(.easeOut(duration: 0.2), value: model.wing)
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.75), value: model.songHangs)
    }

    /// The panel takes the height of what's in it.
    private func measured(_ view: some View, _ mode: AppModel.Mode) -> some View {
        view.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.fit(mode, height: $0) }
    }

    @ViewBuilder private var slot: some View {
        if model.hasNotch {
            NotchShape(flare: 0, radius: 10).fill(.black).frame(width: model.notch.width, height: model.notch.height)
        } else {
            Capsule().fill(.black).frame(width: 84, height: 11).padding(.top, 13)
        }
    }

    @ViewBuilder private var content: some View {
        Group {
            switch model.mode {
            case .closed: if let wing = model.wing { WingView(wing: wing, room: model.showCompanion ? Layout.sides(model).left : nil) }
            case .alert: if let alert = model.alert { AlertView(model: model, alert: alert) }
            case .overview: measured(OverviewView(model: model), .overview)
            case .detail(let badge): measured(DetailView(model: model, badge: badge), .detail(badge))
            case .apps: measured(AppsView(model: model), .apps)
            case .tools: measured(ToolsView(model: model), .tools)
            case .tool(let id): if let tool = model.toolbox.tool(id) { measured(ToolDetail(model: model, tool: tool), .tool(id)) }
            case .custom(let id):
                if let badge = model.customs.first(where: { $0.id == id }) { measured(CustomDetail(model: model, badge: badge), .custom(id)) }
            }
        }
        // The overview and details put their headings on both sides of the notch.
        .padding(.top, model.mode == .alert ? model.notch.height : 0)
        .transition(.opacity.animation(.easeOut(duration: 0.14)))
        .id(model.mode)
    }
}


/// The ends of the badges, showing below the closed notch so you know it's there.
struct Tips: View {
    let model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(model.badges) { badge in
                let active = model.isActive(badge)
                UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                    .fill(badge.color)
                    .overlay { if badge == .music { MusicFill(wash: model.wash).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)) } }
                    .frame(width: 18, height: active ? Layout.tip : 4)
                    .animation(.easeOut(duration: 0.2), value: active)
            }
            // Other apps and tools share one tip, so the row never outgrows the notch.
            if !model.customs.isEmpty || !model.toolbox.tools.isEmpty {
                let active = model.toolbox.anyOn || model.customs.contains { [.active, .needsYou].contains($0.state) }
                UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3).fill(Color(light: 0x6E6E76, dark: 0xA0A0A8))
                    .frame(width: 18, height: active ? Layout.tip : 4)
                    .animation(.easeOut(duration: 0.2), value: active)
            }
        }
        .accessibilityHidden(true)
    }
}

struct WingView: View {
    let wing: AppModel.Wing
    /// The width on the left to stay in, when the companion has the right.
    let room: CGFloat?
    var body: some View {
        HStack {
            Image(systemName: wing.icon).font(.system(size: 11, weight: .bold))
                .foregroundStyle(wing.ink)
                .frame(width: 22, height: 20)
                .background(wing.color, in: RoundedRectangle(cornerRadius: 6))
            Spacer()
            Text(wing.text).label(13).foregroundStyle(.white).monospacedDigit()
        }
        .padding(.horizontal, room == nil ? 14 : 10)
        .frame(width: room)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wing.spoken)
    }
}

/// Hangs from the closed notch while a song plays. Pointing at it opens the panel.
struct SongBadge: View {
    let track: Track
    let art: NSImage?
    let wash: CGImage?
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 9) {
            ArtView(art: art, size: 24, radius: 7)
            Text(track.title).label(13).lineLimit(1).foregroundStyle(.white)
            Spacer(minLength: 4)
            PlayingBars(moving: !still).frame(width: 16, height: 14)
        }
        .padding(.leading, 7).padding(.trailing, 13)
        .frame(width: width, height: Layout.song)
        .background { MusicFill(wash: wash).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous)) }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playing \(track.title) by \(track.artist)")
    }
}

/// The song's cover, or a note while there isn't one.
struct ArtView: View {
    let art: NSImage?
    let size: CGFloat, radius: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(art == nil ? 0.18 : 0))
            if let art {
                Image(nsImage: art).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The notch's outline, draining as the timer runs.
struct TimerEdge: View {
    let timer: FocusTimer
    var body: some View {
        TimelineView(.periodic(from: .now, by: timer.paused == nil ? 1 : 3600)) { context in
            NotchEdge(flare: 0, radius: 11)
                .trim(from: 0, to: timer.fraction(context.date))
                .stroke(Color(hex: 0xFF4A3D).opacity(timer.paused == nil ? 1 : 0.5), style: .init(lineWidth: 3, lineCap: .round))
                .padding(.horizontal, -1).padding(.bottom, -1)
        }
        .accessibilityHidden(true)
    }
}

struct AlertView: View {
    let model: AppModel
    let alert: Alert
    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(alert.title).display(44).lineLimit(1).minimumScaleFactor(0.6)
                Text(alert.subtitle).label(14).lineLimit(2)
            }
            Spacer(minLength: 0)
            if let action = alert.action {
                Button(action.label) { model.perform(action) }.buttonStyle(PillStyle()).fixedSize()
            }
        }
        .foregroundStyle(alert.ink)
        .padding(.horizontal, 26).padding(.bottom, 24)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

// MARK: Overview

struct OverviewView: View {
    let model: AppModel

    private var headline: String {
        let waiting = model.agents.filter { $0.state == .waiting }.count
        if waiting > 0 { return waiting == 1 ? "An agent needs you" : "\(waiting) agents need you" }
        if let first = model.customs.first(where: { $0.state == .needsYou }) { return "\(first.source) needs you" }
        if let next = model.nextMeeting, Format.minutes(until: next.start, now: model.now) <= 10 { return "\(next.title) is close" }
        let running = model.jobs.filter(\.running).count + model.agents.filter { $0.state == .working }.count
        return running == 0 ? "All quiet" : running == 1 ? "1 thing running" : "\(running) things running"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Text(headline).display(19).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: model.notch.width + 24)
                HStack(spacing: 6) {
                    if model.extraLayout == .page, !model.customs.isEmpty {
                        Button { model.show(.apps) } label: {
                            Label("\(model.customs.count) from other apps", systemImage: "chevron.right").label(13).labelStyle(TrailingIcon()).frame(height: 28)
                        }.buttonStyle(QuietStyle())
                    }
                Menu { SettingsMenu(model: model) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text)
                        .frame(width: 32, height: 28).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Settings")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(Palette.text)
            .frame(height: model.notch.height)
            HStack(alignment: .top, spacing: 12) {
                MusicCard(model: model).frame(width: 232).frame(maxHeight: .infinity)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Layout.gap), count: 3), spacing: Layout.gap) {
                    ForEach(model.badges.filter { $0 != .music }) { badge in
                        BadgeCard(badge: badge, title: title(badge), subtitle: subtitle(badge)) { model.show(.detail(badge)) }
                    }
                }
            }.frame(height: Layout.grid(model))
            if !model.toolbox.tools.isEmpty { ToolRow(model: model) }
            if !model.customs.isEmpty, model.extraLayout != .page { ExtraBadges(model: model) }
            if let source = model.requests.first { RequestStrip(model: model, source: source) }
        }
        .padding(.horizontal, 26).padding(.bottom, 26)
    }

    private func title(_ badge: Badge) -> String {
        switch badge {
        case .meeting:
            guard model.calendarAllowed else { return "Calendar" }
            guard let next = model.nextMeeting else { return "Free" }
            let minutes = Format.minutes(until: next.start, now: model.now)
            return minutes == 0 ? "Now" : minutes < 60 ? "\(minutes) min" : next.start.formatted(date: .omitted, time: .shortened)
        case .agents:
            let waiting = model.agents.filter { $0.state == .waiting }.count
            let working = model.agents.filter { $0.state == .working }.count
            if waiting > 0 { return "\(waiting) waiting" }
            return working > 0 ? "\(working) busy" : model.agents.isEmpty ? "Agents" : "\(model.agents.count) idle"
        case .jobs:
            guard let job = model.jobs.first else { return "Jobs" }
            return job.running ? "Running" : job.passed ? "Passed" : "Failed"
        case .timer: return "Timer"
        case .servers: return model.servers.isEmpty ? "Servers" : "\(model.servers.count) up"
        case .music: return model.track.map { $0.playing ? "Playing" : "Paused" } ?? "Music"
        case .battery: return model.power.map { "\($0.percent)%" } ?? "Battery"
        }
    }

    private func subtitle(_ badge: Badge) -> String {
        switch badge {
        case .meeting: model.calendarAllowed ? model.nextMeeting?.title ?? "Nothing booked" : "Connect it"
        case .agents: model.agents.first?.name ?? (model.agentsConnected.isEmpty ? "Connect yours" : "None open")
        case .jobs: model.jobs.first?.name ?? "None yet"
        case .timer: model.timer == nil ? "Start one" : model.timer?.paused == nil ? "" : "Paused"
        case .servers: model.servers.isEmpty ? "None running" : model.servers.prefix(2).map { ":\($0.port)" }.joined(separator: " ")
        case .music: model.track?.title ?? "Nothing on"
        case .battery: model.power?.summary ?? ""
        }
    }

    struct TimerTitle: View {
        let timer: FocusTimer
        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { Text(Format.clock(timer.remaining($0.date))).monospacedDigit() }
        }
    }

    @ViewBuilder private func BadgeCard(badge: Badge, title: String, subtitle: String, open: @escaping () -> Void) -> some View {
        Card(badge: badge, subtitle: subtitle, open: open) {
            if badge == .timer, let timer = model.timer { TimerTitle(timer: timer) } else { Text(title) }
        }
    }
}

struct Card<Title: View>: View {
    let badge: Badge
    let subtitle: String
    let open: () -> Void
    @ViewBuilder let title: Title
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Capsule().fill(.white).frame(width: 24, height: 5).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Image(systemName: badge.icon).font(.system(size: 17, weight: .bold)).frame(height: 20)
                        title.display(19).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    Text("0\(badge.rawValue + 1)").label(11)
                }
                Text(subtitle.isEmpty ? " " : subtitle).label(11.5).lineLimit(1)
            }
            .foregroundStyle(badge.ink)
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 9)
            .frame(height: Layout.small)
            .background(badge.color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(hovering ? 0.22 : 0.1), radius: hovering ? 8 : 3, y: hovering ? 4 : 2)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(QuietStyle())
        .rotationEffect(.degrees(hovering && !still ? 0 : badge.tilt * 0.6))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .onHover { hovering = $0 }
        .zIndex(hovering ? 1 : 0)
        .accessibilityLabel("\(badge.name), \(subtitle)")
    }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.title; configuration.icon.imageScale(.small) } }
}

/// The big badge: cover, song, position and controls.
struct MusicCard: View {
    let model: AppModel
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .bottom) {
            Button { model.show(.detail(.music)) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    Capsule().fill(.white).frame(width: 32, height: 6).frame(maxWidth: .infinity)
                    HStack(spacing: 11) {
                        ArtView(art: model.art, size: 58, radius: 12)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.track?.title ?? "Nothing on").display(18).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text(model.track?.artist ?? "Play something").label(12).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { MusicFill(wash: model.wash).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)) }
                .shadow(color: .black.opacity(hovering ? 0.22 : 0.1), radius: hovering ? 10 : 4, y: hovering ? 5 : 2)
                .contentShape(RoundedRectangle(cornerRadius: 22))
            }
            .buttonStyle(QuietStyle())
            .accessibilityLabel("Music, \(model.track?.title ?? "nothing on")")
            VStack(spacing: 10) {
                if let playhead = model.playhead { SquiggleSlider(playhead: playhead, seek: model.seek) }
                HStack(spacing: 6) {
                    if model.track != nil { MusicButtons(model: model, small: true) }
                    Spacer(minLength: 0)
                    Text("06").label(11).foregroundStyle(.white).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 12)
        }
        .rotationEffect(.degrees(hovering && !still ? 0 : -1.2))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .onHover { hovering = $0 }
    }
}

struct MusicButtons: View {
    let model: AppModel
    var small = false
    var body: some View {
        let playing = model.track?.playing == true
        HStack(spacing: small ? 5 : 8) {
            Button { model.music(.back) } label: { Image(systemName: "backward.fill") }.accessibilityLabel("Previous song")
            Button { model.music(.toggle) } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                .accessibilityLabel(playing ? "Pause" : "Play")
            Button { model.music(.next) } label: { Image(systemName: "forward.fill") }.accessibilityLabel("Next song")
        }.buttonStyle(PillStyle(small: small))
    }
}

// MARK: Details

struct DetailView: View {
    let model: AppModel
    let badge: Badge

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(model: model, title: badge.name)
            Group {
                switch badge {
                case .meeting: MeetingDetail(model: model)
                case .agents: AgentsDetail(model: model)
                case .jobs: JobsDetail(model: model)
                case .timer: TimerDetail(model: model)
                case .servers: ServersDetail(model: model)
                case .music: MusicDetail(model: model)
                case .battery: BatteryDetail(model: model)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            if let problem = model.problem { Text(problem).label(12).fixedSize(horizontal: false, vertical: true) }
        }
        .foregroundStyle(badge.ink)
        .padding(.horizontal, 24).padding(.bottom, 22)
    }
}

/// A big line, an explanation, and one thing to do.
struct Prompt: View {
    var title: String, text: String, button: String?, action: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).display(30).fixedSize(horizontal: false, vertical: true)
            Text(text).label(13).fixedSize(horizontal: false, vertical: true)
            if let button { Button(button, action: action).buttonStyle(PillStyle()).padding(.top, 6) }
        }
    }
}

struct MeetingDetail: View {
    let model: AppModel
    var body: some View {
        if !model.calendarAllowed {
            Prompt(title: "See what's next", text: "Lanyard reads your calendar on this Mac to count down to meetings. Nothing is sent anywhere.",
                   button: model.calendarRefused ? "Open System Settings" : "Connect calendar") { model.askForCalendar() }
        } else if let next = model.nextMeeting {
            let later = model.meetings.filter { $0.start > next.start }.prefix(2)
            VStack(alignment: .leading, spacing: 6) {
                Text(next.title).display(30).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("\(next.start.formatted(date: .omitted, time: .shortened)) to \(next.end.formatted(date: .omitted, time: .shortened))").label(14).padding(.bottom, later.isEmpty ? 0 : 8)
                ForEach(Array(later)) { meeting in
                    HStack(spacing: 12) {
                        Text(meeting.start.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        Text(meeting.title).lineLimit(1)
                    }.label(13)
                }
                if let link = next.link {
                    Button { model.perform(.join(link)) } label: { Label("Join", systemImage: "video.fill") }
                        .buttonStyle(PillStyle()).padding(.top, 8)
                }
            }
        } else {
            Prompt(title: "Nothing booked", text: "No meetings in the next 12 hours.", button: nil)
        }
    }
}

extension AgentSession {
    /// What it's on, or the folder until it has a title.
    var name: String { title ?? project }

    /// What it's doing now, what it wants, or how it ended.
    var status: String {
        switch state {
        case .waiting: message ?? "Waiting for your answer"
        case .working: doing ?? "Thinking"
        case .done: message ?? (started == nil ? "Ready to start" : "Finished")
        }
    }

    func details(_ now: Date) -> String {
        let time = switch state {
        case .waiting: "waiting \(Format.rough(now.timeIntervalSince(updated)))"
        case .working: started.map { "working \(Format.rough(now.timeIntervalSince($0)))" }
        case .done: started == nil ? nil : "finished \(Format.rough(now.timeIntervalSince(updated))) ago"
        }
        return [title == nil ? nil : project, agent, time].compactMap { $0 }.joined(separator: ", ")
    }
}

struct AgentsDetail: View {
    let model: AppModel
    var body: some View {
        if model.agents.isEmpty {
            let connected = model.agentsConnected, left = model.agentsHere.filter { !connected.contains($0) }
            VStack(alignment: .leading, spacing: 14) {
                if connected.isEmpty {
                    Prompt(title: "Watch your agents", text: left.isEmpty
                           ? "Any agent can report here with the notch agent command."
                           : "Connecting adds Lanyard to that agent's own hooks or plugins. You can undo it from the menu. Other agents can use the notch agent command.",
                           button: nil)
                } else {
                    Prompt(title: "No agents open", text: "Start \(connected.map(\.name).formatted(.list(type: .or))) in any terminal and it shows up here.", button: nil)
                }
                if !left.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(left) { kind in
                            Button(left.count == 1 ? "Connect \(kind.name)" : kind.name) { model.connect(kind, true) }
                                .buttonStyle(PillStyle()).fixedSize().accessibilityLabel("Connect \(kind.name)")
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Rows(items: model.agents, height: 56) { agent in
                    AgentRow(agent: agent, now: model.now) { model.perform(.jump(agent.terminal)) }
                }
                ForEach(model.agentsBehind) { kind in
                    Button("Show each step from \(kind.name)") { model.connect(kind, true) }.buttonStyle(PillStyle(small: true))
                }
            }
        }
    }
}

/// The whole row goes to the terminal, so there's no small button to aim for.
struct AgentRow: View {
    let agent: AgentSession
    let now: Date
    let go: () -> Void
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: agent.state == .waiting ? "hand.raised.fill" : agent.state == .working ? "circle.dotted" : "checkmark")
                .font(.system(size: 17, weight: .bold)).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).display(18).lineLimit(1)
                Text(agent.status).label(13).lineLimit(1)
                Text(agent.details(now)).label(11).lineLimit(1).monospacedDigit().opacity(0.85)
            }
            Spacer(minLength: 8)
            Button("Go", action: go).buttonStyle(PillStyle(small: true)).fixedSize().accessibilityLabel("Go to \(agent.name)")
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(hovering ? 0.14 : 0)).padding(.horizontal, -10).padding(.vertical, -5))
        .contentShape(Rectangle())
        .onTapGesture(perform: go)
        .onHover { hovering = $0 }
    }
}

struct JobsDetail: View {
    let model: AppModel
    var body: some View {
        if model.jobs.isEmpty {
            Prompt(title: "Put notch before a command", text: "Try notch cargo build. You'll see here when it passes or fails.",
                   button: model.commandInstalled ? nil : "Install the notch command") { model.attempt(CommandSetup.install) }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Rows(items: model.jobs) { job in
                    Row(icon: job.running ? "circle.dotted" : job.passed ? "checkmark" : "xmark", title: job.name,
                        subtitle: detail(job)) {
                        Button("Go") { model.perform(.jump(job.terminal)) }.buttonStyle(PillStyle(small: true))
                            .accessibilityLabel("Go to \(job.name)")
                    }
                }
                if model.jobs.contains(where: { !$0.running }) {
                    Button("Clear finished") { model.clearFinishedJobs() }.buttonStyle(PillStyle())
                }
            }
        }
    }

    private func detail(_ job: Job) -> String {
        let time = Format.duration((job.ended ?? model.now).timeIntervalSince(job.started))
        if job.running { return "\(job.project), started \(job.started.formatted(date: .omitted, time: .shortened))" }
        return "\(job.project), \(job.passed ? "passed" : "failed with \(job.exitCode ?? 1)") in \(time)"
    }
}

struct TimerDetail: View {
    let model: AppModel
    @State private var minutes = 25

    var body: some View {
        HStack(spacing: 8) {
            if let timer = model.timer {
                TimelineView(.periodic(from: .now, by: 1)) { digits(Format.clock(timer.remaining($0.date))) }
            } else {
                digits("\(minutes)m")
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let timer = model.timer {
                    Button(timer.paused == nil ? "Pause" : "Resume") { model.pauseOrResume() }
                    Button("Stop") { model.stopTimer() }
                } else {
                    Button { minutes = max(5, minutes - 5) } label: { Image(systemName: "minus") }.accessibilityLabel("Five minutes less")
                    Button("Start") { model.startTimer(minutes: minutes) }
                    Button { minutes = min(180, minutes + 5) } label: { Image(systemName: "plus") }.accessibilityLabel("Five minutes more")
                }
            }.buttonStyle(PillStyle()).fixedSize()
        }
    }

    private func digits(_ text: String) -> some View { BigFigures(text: text) }
}

/// One big number, in the same lettering as the headings.
struct BigFigures: View {
    let text: String
    var size: CGFloat = 80
    var weight: Font.Weight = .medium
    var body: some View {
        // Tight spacing after the last figure would clip it, so that one goes without.
        (Text(text.dropLast()).tracking(-size * 0.047) + Text(text.suffix(1)))
            .font(.system(size: size, weight: weight)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(height: size * 1.05)
    }
}

struct BatteryDetail: View {
    let model: AppModel
    var body: some View {
        if let power = model.power {
            HStack(alignment: .lastTextBaseline) {
                BigFigures(text: "\(power.percent)%", size: 64, weight: .regular)
                Spacer()
                Text(power.summary).label(15)
            }
        }
    }
}

extension Power {
    var summary: String {
        let time = minutes.map { $0 < 60 ? "\($0)m" : "\($0 / 60)h \($0 % 60)m" }
        if charging { return time.map { "Full in \($0)" } ?? "Charging" }
        if pluggedIn { return "Plugged in" }
        return time.map { "\($0) left" } ?? "On battery"
    }
}

struct ServersDetail: View {
    let model: AppModel
    @State private var confirming: String?
    var body: some View {
        if model.servers.isEmpty {
            Prompt(title: "Nothing running", text: "Dev servers you start show up here with their port.", button: nil)
        } else {
            Rows(items: model.servers) { server in
                Row(icon: server.isContainer ? "shippingbox.fill" : "bolt.fill", title: ":\(String(server.port))",
                    subtitle: server.isContainer ? "Container" : "\(server.project), \(server.command)") {
                    if !server.isContainer {
                        Button(confirming == server.id ? "Really stop?" : "Stop") {
                            if confirming == server.id { model.stop(server); confirming = nil } else { confirming = server.id }
                        }.accessibilityLabel(confirming == server.id ? "Confirm stopping port \(server.port)" : "Stop port \(server.port)")
                    }
                    if server.isDatabase {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("localhost:\(server.port)", forType: .string)
                        }.accessibilityLabel("Copy the address of port \(server.port)")
                    } else {
                        Button("Open") { model.perform(.join(URL(string: "http://localhost:\(server.port)")!)) }
                            .accessibilityLabel("Open port \(server.port)")
                    }
                }
            }.buttonStyle(PillStyle(small: true))
        }
    }
}

struct MusicDetail: View {
    let model: AppModel
    var body: some View {
        if let track = model.track {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ArtView(art: model.art, size: 84, radius: 15)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).display(24).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(track.artist).label(15).lineLimit(1)
                        Text(track.album).label(12).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let playhead = model.playhead { SquiggleSlider(playhead: playhead, seek: model.seek) }
                HStack(spacing: 8) {
                    MusicButtons(model: model)
                    Spacer(minLength: 0)
                    if model.musicAccess != .allowed {
                        Button(model.musicAccess == .refused ? "Open Settings" : "Allow control") { model.allowMusic() }.buttonStyle(PillStyle())
                    } else if let playhead = model.playhead {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("\(SquiggleSlider.time(playhead.now(context.date))) of \(SquiggleSlider.time(playhead.duration))")
                                .label(13).monospacedDigit()
                        }.accessibilityHidden(true)
                    }
                }
            }
        } else if Player.allCases.contains(where: \.isRunning) {
            Prompt(title: "What's playing?", text: "The next song in Spotify or Music shows up here. To see one that's already on, let Lanyard ask the app.",
                   button: "Check now") { model.findMusic(asking: true) }
        } else {
            Prompt(title: "Nothing playing", text: "Play something in Spotify or Music and it shows up here.", button: nil)
        }
    }
}

struct Rows<Item: Identifiable, Content: View>: View {
    let items: [Item]
    var height: CGFloat = 40
    @ViewBuilder let row: (Item) -> Content
    var body: some View {
        let list = VStack(spacing: 12) { ForEach(items) { row($0).frame(height: height) } }
        // Up to four rows fit as they are. After that it scrolls, with half a row showing to say so.
        if items.count <= 4 { list } else { ScrollView { list }.scrollIndicators(.never).frame(height: 4 * (height + 12) + height / 2) }
    }
}

struct Row<Buttons: View>: View {
    let icon: String, title: String, subtitle: String
    @ViewBuilder let buttons: Buttons
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).display(21).lineLimit(1)
                Text(subtitle).label(12).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { buttons }.fixedSize()
        }
    }
}

// MARK: Settings

extension AppModel {
    func connect(_ kind: AgentKind, _ on: Bool) {
        guard let binary = Bundle.main.executablePath else { return }
        attempt { try AgentSetup.change(kind, connect: on, binary: binary) }
        if on, problem == nil { problem = kind.nextStep }
    }
}

struct SettingsMenu: View {
    let model: AppModel
    var body: some View {
        let login = SMAppService.mainApp.status == .enabled
        Button(model.showTips ? "Hide Badge Tips" : "Show Badge Tips") { model.showTips.toggle() }
        Button(model.showSong ? "Hide Song When Closed" : "Show Song When Closed") { model.showSong.toggle() }
        Button(model.showCompanion ? "Hide the Companion" : "Show the Companion") { model.showCompanion.toggle() }
        Picker("Badges from Other Apps", selection: Bindable(model).extraLayout) {
            ForEach(ExtraLayout.allCases) { Text($0.name).tag($0) }
        }.pickerStyle(.menu)
        if !model.sources.isEmpty {
            Menu("Connected Apps") {
                ForEach(model.sources.keys.sorted(), id: \.self) { source in
                    Menu(source) {
                        Picker(source, selection: Binding(get: { model.sources[source] ?? .blocked }, set: { model.setSource(source, $0) })) {
                            Text("Allow").tag(AppModel.SourceRule.allowed)
                            Text("Allow Without Dropping Down").tag(AppModel.SourceRule.muted)
                            Text("Block").tag(AppModel.SourceRule.blocked)
                        }.pickerStyle(.inline).labelsHidden()
                        Button("Forget") { model.setSource(source, nil) }
                    }
                }
            }
        }
        if !model.toolbox.tools.isEmpty {
            Menu("Tools") { ForEach(model.toolbox.tools) { tool in Button(tool.title) { model.show(.tool(tool.id)) } } }
        }
        Button(login ? "Don't Open at Login" : "Open at Login") {
            model.attempt { login ? try SMAppService.mainApp.unregister() : try SMAppService.mainApp.register() }
        }
        if !model.agentsHere.isEmpty {
            Menu("Agents") {
                ForEach(model.agentsHere) { kind in
                    let on = model.agentsConnected.contains(kind)
                    Button(on ? "Disconnect \(kind.name)" : "Connect \(kind.name)") { model.show(.detail(.agents)); model.connect(kind, !on) }
                }
            }
        }
        if !model.commandInstalled { Button("Install the notch Command") { model.attempt(CommandSetup.install) } }
        Button("Quit Lanyard") { NSApp.terminate(nil) }
    }
}
