#if DEBUG
import AppKit
import SwiftUI

/// Draws every state with sample data, to check the design: swift run Lanyard --snapshots FOLDER
@MainActor
enum Snapshots {
    static func write(to folder: String) {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let terminal = Terminal()
        let model = AppModel()
        model.notch = CGSize(width: 185, height: 32)
        model.calendarAllowed = true
        model.agentsHere = [.claude, .codex, .opencode]; model.agentsConnected = [.claude, .codex]
        model.commandInstalled = true
        model.agents = [
            AgentSession(id: "a", project: "shop", state: .waiting, message: "Claude needs your permission to use Bash", pid: 1, terminal: terminal, updated: .now.addingTimeInterval(-130), agent: "Claude Code", title: "Fix the trip invite emails", started: .now.addingTimeInterval(-600)),
            AgentSession(id: "b", project: "web", state: .working, pid: 1, terminal: terminal, updated: .now, agent: "Codex", title: "Make the checkout page work on small phones and tablets", doing: "Editing Checkout.tsx", started: .now.addingTimeInterval(-260)),
            AgentSession(id: "c", project: "model", state: .done, message: "The new model scores 4 points higher on the held-out set.", pid: 1, terminal: terminal, updated: .now.addingTimeInterval(-900), agent: "OpenCode", title: "Compare the two rankers", started: .now.addingTimeInterval(-2000))]
        model.jobs = [
            Job(id: "a", name: "cargo build", project: "engine", pid: 1, terminal: terminal, started: .now.addingTimeInterval(-80)),
            Job(id: "b", name: "pnpm test", project: "shop", pid: 1, terminal: terminal, started: .now.addingTimeInterval(-300), ended: .now.addingTimeInterval(-262), exitCode: 1)]
        model.meetings = [
            Meeting(id: "a", title: "Design review", start: .now.addingTimeInterval(470), end: .now.addingTimeInterval(2270), link: URL(string: "https://meet.google.com/x")),
            Meeting(id: "b", title: "Team catch-up", start: .now.addingTimeInterval(9000), end: .now.addingTimeInterval(10800))]
        model.servers = [
            LocalServer(pid: 1, port: 3000, command: "node", project: "shop", born: 0, isContainer: false),
            LocalServer(pid: 1, port: 5433, command: "container", project: "Container", born: 0, isContainer: true),
            LocalServer(pid: 1, port: 8081, command: "node", project: "web", born: 0, isContainer: false)]
        model.timer = FocusTimer(length: 1500, ends: .now.addingTimeInterval(1090))

        model.track = Track(title: "Never Gonna Give You Up", artist: "Rick Astley", album: "Whenever You Need Somebody", player: .spotify, playing: true)
        // Setting a song looks up its cover. This one has none, so let that finish before putting in the sample.
        RunLoop.main.run(until: .now + 0.3)
        model.art = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [.systemYellow, .systemOrange, .systemIndigo])!.draw(in: rect, angle: 60)
            return true
        }
        model.wash = CoverColors.wash(model.art!)
        model.power = Power(percent: 82, pluggedIn: false, charging: false, minutes: 312)
        model.playhead = Playhead(position: 84, duration: 213, playing: true, at: .now)
        save(model, "1-closed", folder)
        let waiting = model.agents, soon = model.meetings
        model.agents = []; model.meetings = []; save(model, "1-closed-song", folder)
        model.jobs.removeAll { !$0.running }; save(model, "1-closed-working", folder)
        model.showCompanion = false; model.agents = waiting; save(model, "1-closed-alone", folder); model.showCompanion = true
        model.meetings = soon
        for badge in Badge.allCases { model.mode = .detail(badge); save(model, "3-\(badge)", folder) }
        model.musicAccess = .notAsked; model.mode = .detail(.music); save(model, "3-music-ask", folder); model.musicAccess = .allowed
        opening(model, folder)
        model.mode = .overview
        save(model, "2-overview", folder)
        func tool(_ id: String, _ title: String, _ subtitle: String, _ icon: String, _ tint: CustomBadge.Tint, _ run: [String]) -> Tool {
            Tool(id: id, title: title, subtitle: subtitle, icon: icon, tint: tint, run: run, definition: id)
        }
        let awake = tool("awake", "Awake", "Keeps this Mac and its screen awake", "cup.and.saucer.fill", .teal, ["/usr/bin/caffeinate", "-d", "-i"])
        let database = tool("database", "Shop database", "Postgres for the shop", "cylinder.split.1x2.fill", .blue, ["/opt/homebrew/opt/postgresql@17/bin/postgres", "-D", "/Users/me/Library/Application Support/shop db", "-p", "5433"])
        let tunnel = tool("tunnel", "Tunnel", "Shares localhost:3000", "network", .orange, ["/opt/homebrew/bin/cloudflared", "tunnel", "run", "shop"])
        let odd = Tool(id: "old-one", title: "old-one", icon: "exclamationmark.triangle.fill", broken: "Lanyard doesn't know switch.shell.")
        let box = model.toolbox
        box.sample([awake, database, tunnel, odd], states: ["awake": .on(.now.addingTimeInterval(-7400))], allowed: [awake, tunnel])
        save(model, "8-tools", folder)
        for id in ["awake", "database", "old-one"] { model.mode = .tool(id); save(model, "8-tool-\(id)", folder) }
        var light = tool("keyboard-light", "Keyboard light", "How bright the keys are", "light.max", .orange, ["/Users/me/.local/bin/keyboard-light"])
        light.kind = .slider
        for level in [0, 40, 100] {
            model.mode = .overview
            box.sample([awake, tunnel, light], states: [:], allowed: [awake, tunnel, light], levels: [light.id: level]); save(model, "8-tools-slider-\(level)", folder)
        }
        box.sample([awake, light], states: [:], allowed: [awake, light], levels: [light.id: 40])
        model.mode = .tool(light.id); save(model, "8-tool-slider", folder)
        model.mode = .tools; save(model, "8-tools-slider-page", folder)
        box.sample([awake, light], states: [:], allowed: [awake]); model.mode = .overview; save(model, "8-tools-slider-new", folder)
        model.mode = .tool(light.id); save(model, "8-tool-slider-new", folder)
        box.sample([awake, database, tunnel, odd, tool("vpn", "VPN", "", "lock.fill", .green, ["/bin/sleep"])], states: ["awake": .on(.now.addingTimeInterval(-7400))],
                   allowed: [awake, tunnel], problems: ["tunnel": "error: no tunnel called shop"])
        model.mode = .overview; save(model, "8-tools-five", folder)
        model.mode = .tools; save(model, "8-tools-page", folder)
        model.mode = .tool("tunnel"); save(model, "8-tool-tunnel", folder)
        model.mode = .overview
        let kept = (model.extraLayout, model.sources)
        // The fullest the panel can get.
        model.customs = Array(samples.prefix(12)); model.extraLayout = .rows; model.requests = ["codex"]; save(model, "8-tools-full", folder)
        model.requests = []; box.sample([], states: [:], allowed: [])
        for count in [4, 12] {
            model.customs = Array(samples.prefix(count)).sorted { ($0.state.rank, $0.id) < ($1.state.rank, $1.id) }
            for layout in ExtraLayout.allCases { model.extraLayout = layout; save(model, "6-\(layout)-\(count)", folder) }
        }
        model.requests = ["codex"]; save(model, "6-request", folder); model.requests = []
        model.mode = .apps; save(model, "6-apps", folder)
        for id in ["fly/deploy", "weather/now", "github/reviews"] {
            model.mode = .custom(id); save(model, "6-open-\(id.split(separator: "/")[0])", folder)
        }
        model.customs = []
        model.extraLayout = kept.0; model.sources = kept.1
        model.mode = .alert
        model.alert = Alert(badge: .jobs, title: "Failed", subtitle: "pnpm test in shop, 38s", action: .jump(terminal))
        model.alert?.mood = .sad; save(model, "4-alert", folder)
        model.alert = Alert(badge: .agents, title: "Finished", subtitle: "web", action: .jump(terminal), mood: .happy)
        save(model, "4-alert-finished", folder)
        model.alert = Alert(badge: .meeting, title: "In 10 min", subtitle: "Design review", action: .show(.meeting))
        save(model, "4-alert-meeting", folder)
        model.timer = nil; model.track = nil; model.art = nil; model.wash = nil; model.playhead = nil; model.agents = []; model.jobs = []; model.agentsConnected = []; model.commandInstalled = false
        model.hasNotch = false
        model.mode = .closed; save(model, "5-empty-closed", folder)
        for badge in [Badge.agents, .jobs, .timer, .music] { model.mode = .detail(badge); save(model, "5-empty-\(badge)", folder) }
    }

    private static let samples: [CustomBadge] = {
        func badge(_ source: String, _ name: String, _ title: String, _ subtitle: String, _ icon: String, _ tint: CustomBadge.Tint,
                   _ state: CustomBadge.State = .quiet, _ body: CustomBadge.Body = .text, _ actions: [CustomBadge.Action] = []) -> CustomBadge {
            CustomBadge(source: source, name: name, title: title, subtitle: subtitle, icon: icon, tint: tint, state: state, body: body,
                        actions: actions, expires: .now.addingTimeInterval(3600))
        }
        let page = CustomBadge.Action.link(label: "Open logs", url: URL(string: "https://fly.io/apps/shop")!)
        return [
            badge("codex", "ship", "Ship it?", "shop is ready to deploy", "hand.raised.fill", .purple, .needsYou),
            badge("fly", "deploy", "Deploying", "Step 3 of 5", "shippingbox.fill", .blue, .active, .progress(0.6), [page]),
            badge("github", "tests", "2 failing", "main, unit tests", "xmark.octagon.fill", .red, .failed),
            badge("model", "train", "Training", "Epoch 14 of 40", "chart.xyaxis.line", .green, .active, .progress(0.35)),
            badge("github", "reviews", "3 reviews", "Waiting on you", "arrow.triangle.pull", .orange, .quiet,
                  .list([.init(title: "Fix trip invites", subtitle: "shop, 2 hours ago"), .init(title: "Update packages", subtitle: "engine, yesterday")])),
            badge("weather", "now", "Accra", "Clear", "sun.max.fill", .teal, .quiet, .number("24°", caption: "Clear until evening")),
            badge("restic", "backup", "Backup", "12 GB to go", "externaldrive.fill", .blue, .active, .progress(0.8)),
            badge("search", "index", "Indexing", "Papers", "doc.text.magnifyingglass", .purple, .active, .progress(0.2)),
            badge("edgenotes", "release", "v0.2.1", "Notarised", "checkmark.seal.fill", .green, .done),
            badge("mail", "support", "4 new", "Support inbox", "tray.fill", .pink),
            badge("costs", "today", "$12.40", "API spend today", "creditcard.fill", .orange),
            badge("blender", "render", "Rendering", "Scene 2", "film.fill", .red, .active, .progress(0.5)),
        ]
    }()

    /// Pictures of the music badge opening, to see what shows on the way.
    static func opening(_ model: AppModel, _ folder: String) {
        NSApp.appearance = NSAppearance(named: .aqua)
        model.mode = .overview
        let host = NSHostingView(rootView: ZStack { Color(hex: 0xF2B233); RootView(model: model) }.frame(width: Layout.window.width, height: Layout.window.height))
        host.frame = NSRect(origin: .zero, size: Layout.window)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        // Drawing a picture takes longer than a frame, so each one opens it again and stops a little later.
        for frame in 1...9 {
            model.mode = .overview
            RunLoop.main.run(until: .now + 0.6)
            model.mode = .detail(.music)
            RunLoop.main.run(until: .now + 0.04 * Double(frame))
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/7-music-opening-\(frame).png"))
        }
        window.orderOut(nil)
    }

    private static func save(_ model: AppModel, _ name: String, _ folder: String) { save(RootView(model: model), name, folder) }

    private static func save(_ view: some View, _ name: String, _ folder: String) {
        let host = NSHostingView(rootView: ZStack { Color(hex: 0xF2B233); view }
            // Otherwise the picture can catch a panel halfway open.
            .transaction { $0.disablesAnimations = true }
            .frame(width: Layout.window.width, height: Layout.window.height))
        host.frame = NSRect(origin: .zero, size: Layout.window)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        // One view, switched while it's open, the way it happens when the system theme changes.
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now + 0.3)
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(theme).png"))
        }
    }
}
#endif
