import AppKit
import Observation
import SwiftUI

enum Badge: Int, CaseIterable, Identifiable {
    case meeting, agents, jobs, timer, servers, music, battery
    var id: Int { rawValue }

    var name: String { ["Next meeting", "Agents", "Jobs", "Timer", "Servers", "Music", "Battery"][rawValue] }
    var icon: String {
        ["calendar", "sparkles", "hammer.fill", "timer", "bolt.horizontal.fill", "music.note", "battery.75percent"][rawValue]
    }
    var color: Color { [Palette.blue, Palette.purple, Palette.orange, Palette.red, Palette.green, Palette.pink, Palette.teal][rawValue] }
    var ink: Color { self == .jobs ? Palette.ink : .white }
    var tilt: Double { [-3, 2, -2, 3, -2.5, 2.5, 2][rawValue] }
}

struct Alert: Equatable {
    var badge: Badge
    var title: String
    var subtitle: String
    var action: Action?
    /// Set for badges from other apps, which bring their own colour.
    var tint: CustomBadge.Tint?
    /// The companion's face while this shows.
    var mood = Companion.Mood.needsYou
    var color: Color { tint?.color ?? badge.color }
    var ink: Color { tint?.ink ?? badge.ink }
    enum Action: Equatable {
        case jump(Terminal), join(URL), show(Badge), custom(String), tool(String), review
        var label: String {
            switch self {
            case .jump: "Go to terminal"
            case .join: "Join"
            case .show(.timer): "Start another"
            case .show, .custom, .tool: "Show"
            case .review: "Decide"
            }
        }
    }
}

struct FocusTimer: Codable, Equatable {
    var length: TimeInterval
    var ends: Date
    /// Seconds left when paused.
    var paused: TimeInterval?
    func remaining(_ now: Date = .now) -> TimeInterval { paused ?? max(0, ends.timeIntervalSince(now)) }
    func fraction(_ now: Date = .now) -> Double { length > 0 ? min(1, remaining(now) / length) : 0 }
}

@MainActor @Observable
final class AppModel {
    enum Mode: Hashable { case closed, alert, overview, detail(Badge), custom(String), apps, tool(String), tools }

    var mode: Mode = .closed
    var alert: Alert?
    /// How tall each open badge needs to be, measured from its content.
    var heights: [Mode: CGFloat] = [:]
    /// Runs when the open panel changes size or content.
    @ObservationIgnored var resized: (() -> Void)?
    var notch = CGSize(width: 190, height: 32)
    var hasNotch = true

    var agents: [AgentSession] = []
    var jobs: [Job] = []
    var meetings: [Meeting] = []
    var servers: [LocalServer] = []
    var timer: FocusTimer?
    var track: Track? { didSet { if track != oldValue { findArt() } } }
    var playhead: Playhead?
    /// Whether the player that's showing can be controlled.
    var musicAccess = Player.Access.allowed
    var art: NSImage?
    /// The cover's colours. The last song's stay until the next cover is in, so the badge fades straight from one to the other.
    var wash: CGImage?
    var power: Power?
    var showSong = UserDefaults.standard.object(forKey: "showSong") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSong, forKey: "showSong") }
    }
    var showTips = UserDefaults.standard.object(forKey: "showTips") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTips, forKey: "showTips") }
    }
    var showCompanion = UserDefaults.standard.object(forKey: "showCompanion") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCompanion, forKey: "showCompanion") }
    }
    var gaze = CGSize.zero
    var calendarAllowed = false
    var calendarRefused = false
    /// Agents found on this Mac, and the ones connected.
    var agentsHere: [AgentKind] = []
    var agentsConnected: [AgentKind] = []
    /// Connected before Lanyard listened for each step.
    var agentsBehind: [AgentKind] = []
    var commandInstalled = false
    var problem: String?

    /// Badges from other apps that you've allowed, most urgent first.
    var customs: [CustomBadge] = []
    /// New sources you haven't answered for yet.
    var requests: [String] = []
    enum SourceRule: String { case allowed, muted, blocked }
    var sources: [String: SourceRule] = (UserDefaults.standard.dictionary(forKey: "sources") as? [String: String] ?? [:]).compactMapValues(SourceRule.init) {
        didSet { UserDefaults.standard.set(sources.mapValues(\.rawValue), forKey: "sources") }
    }
    var extraLayout = ExtraLayout(rawValue: UserDefaults.standard.string(forKey: "extraLayout") ?? "") ?? .compact {
        didSet { UserDefaults.standard.set(extraLayout.rawValue, forKey: "extraLayout") }
    }
    /// Moves with the slow tick, so minute counts refresh.
    var now = Date.now

    let toolbox = ToolBox()

    @ObservationIgnored let calendar = MeetingSource()
    @ObservationIgnored private var watchers: [FolderWatcher] = []
    @ObservationIgnored private var slowTick: Timer?
    @ObservationIgnored private var timerEnd: Timer?
    @ObservationIgnored private var alertEnd: Timer?
    @ObservationIgnored private var serverTick: Timer?
    @ObservationIgnored private var scanning = false
    @ObservationIgnored private var announcedMeetings: Set<String> = []
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var badgeWatchers: [String: FolderWatcher] = [:]
    @ObservationIgnored private var badgeLoad: DispatchWorkItem?
    @ObservationIgnored private var badgesLoadedAt = Date.distantPast
    @ObservationIgnored private var badgesReady = false
    @ObservationIgnored private var droppedAt: [String: Date] = [:]
    @ObservationIgnored private var artSong: String?
    @ObservationIgnored private var answering = false
    @ObservationIgnored private var warnedAt: Int?

    /// Desktop Macs have no battery to show.
    var badges: [Badge] { Badge.allCases.filter { $0 != .battery || power != nil } }

    // MARK: Life

    func start() {
        StateFolder.prepare()
        watchers = [FolderWatcher(StateFolder.jobs) { [weak self] in self?.loadJobs() },
                    FolderWatcher(StateFolder.agents) { [weak self] in self?.loadAgents() },
                    FolderWatcher(ToolFolder.root) { [weak self] in self?.toolbox.load() },
                    FolderWatcher(BadgeFolder.root) { [weak self] in self?.loadBadgesSoon() }].compactMap { $0 }
        loadJobs()
        loadAgents()
        loadBadgesSoon()
        toolbox.post = { [weak self] in self?.post($0) }
        toolbox.review = { [weak self] in if let self, mode != .closed { perform(.tool($0)) } }
        toolbox.removed = { [weak self] in if self?.mode == .tool($0) { self?.show(.overview) } }
        toolbox.load()
        loaded = true
        refreshSetup()
        calendar.watch { [weak self] in self?.loadMeetings() }
        loadMeetings()
        startMusic()
        power = PowerSource.current()
        PowerSource.watch { [weak self] in self?.powerChanged() }
        if let data = UserDefaults.standard.data(forKey: "timer"),
           let saved = try? JSONDecoder().decode(FocusTimer.self, from: data), saved.remaining() > 0 {
            timer = saved
            scheduleTimerEnd()
        }
        let tick = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick.tolerance = 5
        RunLoop.main.add(tick, forMode: .common)
        slowTick = tick
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(); self?.loadMeetings(); self?.scheduleTimerEnd() }
        }
    }

    private func tick() {
        now = .now
        if agents.contains(where: { !Processes.isAlive($0.pid) }) { loadAgents() }
        if jobs.contains(where: { $0.running && !Processes.isAlive($0.pid) }) { loadJobs() }
        // The meeting list only reaches 12 hours ahead, so it needs topping up.
        if meetings.contains(where: { $0.end < now }) || Int(now.timeIntervalSince1970) % 900 < 20 { loadMeetings() }
        checkMeetings()
        if customs.contains(where: { $0.expires <= now }) { loadBadgesSoon() }
    }

    func refreshSetup() {
        agentsHere = AgentKind.allCases.filter(\.isHere)
        agentsConnected = agentsHere.filter(\.isConnected)
        agentsBehind = agentsConnected.filter(\.isBehind)
        commandInstalled = CommandSetup.isInstalled
        calendarAllowed = calendar.allowed
        calendarRefused = calendar.refused
    }

    // MARK: Panel

    func show(_ next: Mode) {
        guard mode != next else { return }
        if next != .alert { alertEnd?.invalidate() }
        problem = nil
        mode = next
        resized?()
        serverTick?.invalidate()
        serverTick = nil
        guard next != .closed, next != .alert else { return }
        now = .now
        refreshSetup()
        scanServers()
        syncPlayhead()
        toolbox.load(reading: true) // An editor can save a file without the folder noticing.
        let tick = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scanServers() }
        }
        RunLoop.main.add(tick, forMode: .common)
        serverTick = tick
    }

    func fit(_ open: Mode, height: CGFloat) {
        guard height > 0, heights[open] != height else { return }
        heights[open] = height
        if mode == open { resized?() }
    }

    func post(_ new: Alert) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(new.title). \(new.subtitle)",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
        // Don't pull away a panel someone is using. Its badges already show the change.
        guard mode == .closed || mode == .alert else { return }
        alert = new
        show(.alert)
        holdAlert(for: 6)
    }

    /// nil keeps the alert up, for as long as the pointer is on it.
    func holdAlert(for seconds: TimeInterval?) {
        alertEnd?.invalidate()
        guard let seconds else { return }
        alertEnd = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.mode == .alert { self?.show(.closed) } }
        }
    }

    func perform(_ action: Alert.Action) {
        switch action {
        case .jump(let terminal): Jump.to(terminal); show(.closed)
        case .join(let url): NSWorkspace.shared.open(url); show(.closed)
        case .show(let badge): show(.detail(badge))
        case .custom(let id): show(customs.contains { $0.id == id } ? .custom(id) : .overview)
        case .tool(let id): show(toolbox.tool(id) == nil ? .overview : .tool(id))
        case .review: show(.overview)
        }
    }

    func attempt(_ work: () throws -> Void) {
        do { try work(); problem = nil } catch { problem = error.localizedDescription }
        refreshSetup()
    }

    // MARK: Jobs and agents

    func loadJobs() {
        let old = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0) })
        var kept: [Job] = []
        for job in StateFolder.all(Job.self, in: StateFolder.jobs).sorted(by: { $0.started > $1.started }) {
            let stale = job.ended.map { $0.timeIntervalSinceNow < -7200 } ?? !Processes.isAlive(job.pid)
            if stale || kept.count >= 12 && !job.running { StateFolder.remove(id: job.id, in: StateFolder.jobs) } else { kept.append(job) }
        }
        jobs = kept
        guard loaded else { return }
        if let job = kept.first(where: { !$0.running && old[$0.id]?.running != false }) {
            let took = Format.duration(job.ended!.timeIntervalSince(job.started))
            post(Alert(badge: .jobs, title: job.passed ? "Passed" : "Failed",
                       subtitle: "\(job.name) in \(job.project), \(took)", action: .jump(job.terminal), mood: job.passed ? .happy : .sad))
        }
    }

    func clearFinishedJobs() {
        for job in jobs where !job.running { StateFolder.remove(id: job.id, in: StateFolder.jobs) }
        jobs.removeAll { !$0.running }
    }

    func loadAgents() {
        let old = Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0.state) })
        let rank: [AgentSession.State: Int] = [.waiting: 0, .working: 1, .done: 2]
        agents = StateFolder.all(AgentSession.self, in: StateFolder.agents).filter {
            if Processes.isAlive($0.pid) { return true }
            StateFolder.remove(id: $0.id, in: StateFolder.agents)
            return false
        }.sorted {
            // Working ones go by when they started, or rows would swap places at every step.
            func time(_ agent: AgentSession) -> Date { agent.state == .working ? agent.started ?? agent.updated : agent.updated }
            return (rank[$0.state]!, time($1), $0.id) < (rank[$1.state]!, time($0), $1.id)
        }
        guard loaded else { return }
        for agent in agents where old[agent.id] != agent.state {
            if agent.state == .waiting {
                post(Alert(badge: .agents, title: "Needs you", subtitle: "\(agent.name): \(agent.message ?? "waiting for an answer")",
                           action: .jump(agent.terminal)))
                return
            }
            // If you're already in that terminal, you can see it finished.
            if agent.state == .done, old[agent.id] == .working, !Jump.isInFront(agent.terminal) {
                post(Alert(badge: .agents, title: "Finished", subtitle: agent.title.map { "\($0), in \(agent.project)" } ?? agent.project, action: .jump(agent.terminal), mood: .happy))
                return
            }
        }
    }

    // MARK: Badges from other apps

    /// At most once a second, however often the files change.
    private func loadBadgesSoon() {
        guard badgeLoad == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.badgeLoad = nil
                self?.badgesLoadedAt = .now
                self?.loadBadges()
            }
        }
        badgeLoad = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, 1 + badgesLoadedAt.timeIntervalSinceNow), execute: item)
    }

    private func loadBadges() {
        let rules = sources
        Task { [weak self] in
            let (found, badges) = await Task.detached {
                let found = BadgeFolder.sources()
                return (found, BadgeFolder.load(found.filter { rules[$0] != .blocked }))
            }.value
            guard let self else { return }
            // A folder only reports its own files, so each source needs its own watcher.
            for gone in badgeWatchers.keys where !found.contains(gone) { badgeWatchers[gone] = nil }
            for new in found where badgeWatchers[new] == nil {
                badgeWatchers[new] = FolderWatcher(BadgeFolder.root.appendingPathComponent(new)) { [weak self] in self?.loadBadgesSoon() }
                // Catches anything written before the watcher was ready.
                loadBadgesSoon()
            }
            apply(badges)
        }
    }

    func apply(_ badges: [CustomBadge]) {
        let old = Dictionary(uniqueKeysWithValues: customs.map { ($0.id, $0.state) }), asked = Set(requests)
        let next = badges.filter { sources[$0.source] == .allowed || sources[$0.source] == .muted }
        let waiting = Set(badges.map(\.source)).filter { sources[$0] == nil }.sorted()
        if customs != next { customs = next }
        if requests != waiting { requests = waiting }
        if case .custom(let id) = mode, !next.contains(where: { $0.id == id }) { show(.overview) }
        defer { badgesReady = true }

        if let new = waiting.first(where: { !asked.contains($0) }), mayDrop("requests") {
            post(Alert(badge: .agents, title: "New badges", subtitle: "\(new) wants to hang badges here", action: .review))
        } else if badgesReady, let badge = next.first(where: {
            old[$0.id] != $0.state && [.needsYou, .failed, .done].contains($0.state) && sources[$0.source] == .allowed
        }), mayDrop(badge.source) {
            post(Alert(badge: .agents, title: badge.title, subtitle: badge.subtitle.isEmpty ? badge.source : "\(badge.source): \(badge.subtitle)",
                       action: .custom(badge.id), tint: badge.tint,
                       mood: badge.state == .done ? .happy : badge.state == .failed ? .sad : .needsYou))
        }
    }

    /// Each source can drop down once a minute.
    private func mayDrop(_ source: String) -> Bool {
        if let last = droppedAt[source], last.timeIntervalSinceNow > -60 { return false }
        droppedAt[source] = .now
        return true
    }

    /// nil forgets the source, so it has to ask again.
    func setSource(_ source: String, _ rule: SourceRule?) {
        sources[source] = rule
        requests.removeAll { $0 == source }
        if rule == nil || rule == .blocked { customs.removeAll { $0.source == source } }
        if rule != nil { loadBadges() }
    }

    func remove(_ badge: CustomBadge) {
        try? FileManager.default.removeItem(at: BadgeFolder.file(badge.source, badge.name))
        customs.removeAll { $0.id == badge.id }
        show(.overview)
    }

    // MARK: Meetings

    func loadMeetings() {
        calendarAllowed = calendar.allowed
        meetings = calendar.upcoming()
        checkMeetings()
    }

    func askForCalendar() {
        if calendar.refused {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        Task {
            _ = await calendar.ask()
            refreshSetup()
            loadMeetings()
        }
    }

    /// The next one, or one that began in the last five minutes and could still be joined.
    var nextMeeting: Meeting? {
        meetings.first { $0.end > now && $0.start > now.addingTimeInterval(-300) }
    }

    private func checkMeetings() {
        guard let next = nextMeeting else { return }
        let minutes = Format.minutes(until: next.start)
        guard minutes <= 10 else { return }
        // Once at ten minutes, and again at one.
        let key = next.id + (minutes <= 1 ? "|now" : "|soon")
        guard announcedMeetings.insert(key).inserted else { return }
        post(Alert(badge: .meeting, title: minutes == 0 ? "Now" : "In \(minutes) min", subtitle: next.title,
                   action: next.link.map { .join($0) } ?? .show(.meeting)))
    }

    // MARK: Timer

    func startTimer(minutes: Int) {
        timer = FocusTimer(length: Double(minutes) * 60, ends: .now.addingTimeInterval(Double(minutes) * 60))
        scheduleTimerEnd()
    }

    func pauseOrResume() {
        guard var current = timer else { return }
        if let left = current.paused {
            current.ends = .now.addingTimeInterval(left)
            current.paused = nil
        } else {
            current.paused = current.remaining()
        }
        timer = current
        scheduleTimerEnd()
    }

    func stopTimer() {
        timer = nil
        scheduleTimerEnd()
    }

    private func scheduleTimerEnd() {
        timerEnd?.invalidate()
        UserDefaults.standard.set(timer.flatMap { try? JSONEncoder().encode($0) }, forKey: "timer")
        guard let timer, timer.paused == nil else { return }
        let end = Timer(timeInterval: max(0.01, timer.remaining()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let done = self.timer else { return }
                self.stopTimer()
                NSSound(named: "Glass")?.play()
                self.post(Alert(badge: .timer, title: "Time's up", subtitle: "\(Int(done.length / 60)) minutes done", action: .show(.timer), mood: .happy))
            }
        }
        RunLoop.main.add(end, forMode: .common)
        timerEnd = end
    }

    // MARK: Music

    private func startMusic() {
        MusicSource.watch { [weak self] player, info in
            guard let self else { return }
            let next = MusicSource.update(track, from: player, info)
            // Ignore a player that isn't the one showing.
            if next == nil { playhead = nil } else if let next, next.player == player {
                playhead = Playhead.update(playhead, sameSong: next.isSameSong(as: track), playing: next.playing, info)
            }
            track = next
            if mode != .closed { syncPlayhead() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let id, self?.track?.player.rawValue == id { self?.track = nil; self?.playhead = nil } }
        }
        findMusic(asking: false)
    }

    /// Announcements only come when something changes, so this catches a song that was already on.
    func findMusic(asking: Bool) {
        Task {
            let found = await Task.detached {
                Player.allCases.filter { $0.isRunning && (asking || $0.access == .allowed) }.compactMap { $0.current() }
            }.value
            if track == nil, let best = found.first(where: \.track.playing) ?? found.first {
                track = best.track
                playhead = best.playhead
            }
            if asking, track == nil { problem = "Nothing's playing, or macOS blocked it. Check Automation in Privacy & Security." }
        }
    }

    /// Gets the exact position, and catches skips the player didn't announce. Never shows a prompt.
    private func syncPlayhead() {
        guard let player = track?.player else { return }
        Task {
            let (access, found) = await Task.detached {
                let found = player.access == .allowed ? player.current() : nil
                return (player.access, found)
            }.value
            guard track?.player == player else { return }
            musicAccess = access
            if let found, found.track.isSameSong(as: track) { playhead = found.playhead }
        }
    }

    /// Asks once for control of the player, then does the work. Everything that controls music goes through here.
    private func control(_ work: @escaping @Sendable (Player) -> Bool, failed: @escaping () -> Void = {}) {
        guard let player = track?.player, !answering else { return }
        let before = player.access
        // macOS may be showing its prompt. More presses would only queue up behind it.
        answering = before != .allowed
        Task {
            let (access, worked) = await Task.detached {
                let worked = work(player)
                return (player.access, worked)
            }.value
            answering = false
            musicAccess = access
            if !worked { failed() }
            problem = access == .refused ? "macOS is blocking control of \(player.name)."
                : worked ? nil : "\(player.name) didn't respond."
            if access == .allowed, before != .allowed {
                artSong = nil // Apple Music's cover needs this permission too.
                findArt()
                syncPlayhead()
            }
        }
    }

    func allowMusic() {
        if musicAccess == .refused {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
        } else {
            control { $0.ask() }
        }
    }

    func music(_ command: Player.Command) { control { $0.send(command) } }

    func seek(to seconds: TimeInterval) {
        guard let old = playhead else { return }
        playhead?.position = seconds
        playhead?.at = .now
        control { $0.seek(to: seconds) } failed: { [weak self] in
            self?.playhead = Playhead(position: old.now(), duration: old.duration, playing: old.playing, at: .now)
        }
    }

    private func findArt() {
        let song = track.map { "\($0.player)|\($0.title)|\($0.artist)|\($0.album)" }
        guard song != artSong else { return }
        artSong = song
        art = nil
        guard let track else { wash = nil; return }
        Task {
            let found = await Artwork.find(for: track)
            let colors = await Task.detached { found.flatMap(CoverColors.wash) }.value
            if artSong == song { art = found; wash = colors }
        }
    }

    // MARK: Battery

    private func powerChanged() {
        power = PowerSource.current()
        guard let power, power.isLow else { warnedAt = nil; return }
        // Once at 20 percent, and again at 10.
        let step = power.percent <= 10 ? 10 : 20
        guard warnedAt == nil || step < warnedAt! else { return }
        warnedAt = step
        post(Alert(badge: .battery, title: "\(power.percent)% left", subtitle: "Time to plug in", action: nil, mood: .sad))
    }

    // MARK: Servers

    func scanServers() {
        guard !scanning else { return }
        scanning = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { ServerScan.run() }.value
            if servers != found { servers = found }
            scanning = false
        }
    }

    func stop(_ server: LocalServer) {
        ServerScan.stop(server)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.scanServers() }
    }

    // MARK: Around the closed notch

    /// Whether a badge has something going on, which makes its tip hang lower.
    func isActive(_ badge: Badge) -> Bool {
        switch badge {
        case .meeting: nextMeeting.map { Format.minutes(until: $0.start, now: now) <= 10 } ?? false
        case .agents: agents.contains { $0.state != .done }
        case .jobs: jobs.contains(where: \.running)
        case .timer: timer != nil && timer?.paused == nil
        case .servers: false // Only scanned while the panel is open, so the tip could be wrong.
        case .music: track?.playing == true
        case .battery: power.map { $0.isLow || $0.charging } ?? false
        }
    }

    /// The song badge that hangs under the closed notch.
    var songHangs: Bool { showSong && track?.playing == true }

    struct Wing: Equatable { var icon: String, color: Color, ink: Color, text: String, spoken: String }

    var wing: Wing? {
        let waiting = agents.filter { $0.state == .waiting }.count
        if waiting > 0 {
            return Wing(icon: Badge.agents.icon, color: Badge.agents.color, ink: .white, text: "\(waiting)", spoken: "\(waiting) agents need you")
        }
        let asking = customs.filter { $0.state == .needsYou && sources[$0.source] != .muted }
        if let first = asking.first {
            return Wing(icon: first.icon, color: first.tint.color, ink: first.tint.ink, text: "\(asking.count)", spoken: "\(first.source) needs you")
        }
        if let next = nextMeeting {
            let minutes = Format.minutes(until: next.start, now: now)
            if minutes <= 10 {
                let text = minutes == 0 ? "Now" : "\(minutes)m"
                return Wing(icon: Badge.meeting.icon, color: Badge.meeting.color, ink: .white, text: text, spoken: "Next meeting: \(text)")
            }
        }
        return nil
    }
}

@MainActor
enum Jump {
    static func bundleID(_ terminal: Terminal) -> String? {
        if let id = terminal.bundleID { return id }
        switch terminal.program {
        case "rex": return rexApp.flatMap { Bundle(url: $0)?.bundleIdentifier }
        case "Apple_Terminal": return "com.apple.Terminal"
        case "iTerm.app": return "com.googlecode.iterm2"
        case "ghostty": return "com.mitchellh.ghostty"
        case "WezTerm": return "com.github.wez.wezterm"
        case "vscode": return "com.microsoft.VSCode"
        case "zed": return "dev.zed.Zed"
        default: return nil
        }
    }

    /// A badge file could name any app, so its button only works for terminals and editors with one.
    static func isTerminal(_ terminal: Terminal) -> Bool {
        let known = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.github.wez.wezterm", "com.microsoft.VSCode",
                     "dev.zed.Zed", "net.kovidgoyal.kitty", "org.alacritty", "dev.warp.Warp-Stable", "com.todesktop.230313mzl4w4u92"]
        return terminal.program == "rex" || bundleID(terminal).map(known.contains) ?? false
    }

    private static let rexApp: URL? = {
        let url = URL(fileURLWithPath: "/Applications/Rex.app")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }()

    static func isInFront(_ terminal: Terminal) -> Bool {
        guard let id = terminal.program == "rex" ? bundleID(Terminal(program: "rex")) : bundleID(terminal) else { return false }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
    }

    static func to(_ terminal: Terminal) {
        // Rex can go to the exact pane. Other terminals just come to the front.
        if let block = terminal.rexBlock,
           block.range(of: "^block:[0-9a-f-]{36}$", options: .regularExpression) != nil {
            let rex = NSHomeDirectory() + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
            var arguments = ["focus", block, "-s", block, "--timeout", "3s"]
            if let server = terminal.rexServer, server.hasPrefix("unix://") { arguments += ["-S", server] }
            Task.detached { _ = Processes.output(rex, arguments) }
        }
        let id = terminal.rexBlock != nil ? bundleID(Terminal(program: "rex")) : bundleID(terminal)
        guard let id, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}
