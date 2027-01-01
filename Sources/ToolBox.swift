import Foundation
import Observation

/// Every tool, whether it's on, and what went wrong. A switch's command starts only with `press`.
/// An allowed slider's runs when you slide it, and when the panel opens, to read the level.
@MainActor @Observable
final class ToolBox {
    enum State: Equatable { case off, starting, on(Date), stopping }

    private(set) var tools: [Tool] = []
    private(set) var problems: [String: String] = [:]
    private(set) var states: [String: State] = [:]
    /// Where each slider is, 0 to 100, once its command has said.
    private(set) var levels: [String: Int] = [:]
    /// The seal of each tool as it was when you allowed it.
    private(set) var allowed: [String: String] { didSet { defaults.set(allowed, forKey: "tools") } }

    @ObservationIgnored var post: (Alert) -> Void = { _ in }
    @ObservationIgnored var review: (String) -> Void = { _ in }
    @ObservationIgnored var removed: (String) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let binary: String?
    @ObservationIgnored private var runs: [String: (run: ToolRun, tool: Tool)] = [:]
    /// Sliders whose command is busy, its run once it has one, and the newest level still to send it.
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var asks: [String: ToolRun] = [:]
    @ObservationIgnored private var wanted: [String: Int] = [:]
    @ObservationIgnored private var seen: Set<String>?
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private var toRead = false
    @ObservationIgnored private var swept: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, binary: String? = Bundle.main.executablePath) {
        self.defaults = defaults
        self.binary = binary
        allowed = defaults.dictionary(forKey: "tools") as? [String: String] ?? [:]
    }

    func tool(_ id: String) -> Tool? { tools.first { $0.id == id } }
    func state(_ id: String) -> State { states[id] ?? .off }
    func isAllowed(_ tool: Tool) -> Bool { tool.broken == nil && allowed[tool.id] == tool.seal }
    var anyOn: Bool { states.values.contains { $0 != .off } }

    // MARK: Files

    /// Safe to call as often as you like. Only the newest answer counts. `reading` also asks each slider for its level.
    func load(reading: Bool = false) {
        if reading { toRead = true }
        loads += 1
        let load = loads, sweep = sweep()
        Task {
            await sweep.value
            let found = await Task.detached { ToolFolder.load() }.value
            guard load == loads else { return }
            apply(found)
            if toRead { toRead = false; for tool in tools where tool.kind == .slider && isAllowed(tool) { ask(tool.id) } }
        }
    }

    /// Once, before anything can start: stops what a killed Lanyard left running.
    private func sweep() -> Task<Void, Never> {
        if let swept { return swept }
        let task = Task.detached { ToolRecord.sweep() }
        swept = task
        return task
    }

    func apply(_ found: [Tool]) {
        for (id, running) in runs where found.first(where: { $0.id == id })?.definition != running.tool.definition {
            stop(id)
            problems[id] = "It changed while it was on, so Lanyard turned it off."
        }
        if tools != found { tools = found }
        let ids = Set(found.map(\.id))
        for id in problems.keys where !ids.contains(id) { problems[id] = nil }
        for id in levels.keys where !ids.contains(id) { levels[id] = nil }
        if let new = found.first(where: { seen?.contains($0.id) == false && !isAllowed($0) }) {
            post(Alert(badge: .jobs, title: "New tool", subtitle: new.broken == nil ? "\(new.title) wants to run a command" : "\(new.id) has something wrong with it",
                       action: .tool(new.id), tint: new.tint))
        }
        seen = (seen ?? []).union(ids)
    }

    /// Allows the tool as it was shown. If it has changed since, it still won't match.
    func allow(_ tool: Tool) {
        guard tool.broken == nil else { return }
        allowed[tool.id] = tool.seal
        problems[tool.id] = nil
        if tool.kind == .slider { ask(tool.id) }
    }

    func remove(_ id: String) {
        do { try ToolFolder.remove(id) } catch {
            if FileManager.default.fileExists(atPath: ToolFolder.file(id).path) {
                problems[id] = "It couldn't be moved to the Trash."
                return
            }
        }
        stop(id)
        wanted[id] = nil
        allowed[id] = nil
        problems[id] = nil
        levels[id] = nil
        tools.removeAll { $0.id == id }
        removed(id)
    }

    // MARK: On and off

    /// The switch. Does nothing while the last press is still being carried out.
    func press(_ id: String) {
        switch state(id) {
        case .on: stop(id)
        case .off: if tool(id)?.kind != .slider { start(id) }
        case .starting, .stopping: break
        }
    }

    private func start(_ id: String) {
        states[id] = .starting
        problems[id] = nil
        Task {
            guard let (tool, binary) = await ready(id, .switch) else { states[id] = .off; return }
            launch(tool, binary)
        }
    }

    /// The tool and Lanyard's own path, if it can run right now. If not, it says why, and `showing` opens its page.
    private func ready(_ id: String, _ kind: Tool.Kind, showing: Bool = true) async -> (Tool, String)? {
        await sweep().value
        // Read again now, because what's on screen may be old.
        let (found, missing) = await Task.detached { () -> (Tool?, String?) in
            let tool = ToolFolder.read(id)
            return (tool, tool?.run.first.flatMap(ToolFiles.problem))
        }.value
        guard let tool = found else { load(); return nil }
        if let at = tools.firstIndex(where: { $0.id == id }), tools[at] != tool { tools[at] = tool }
        let why = tool.broken != nil ? nil : missing ?? (binary == nil ? "Lanyard can't find itself. Open it again." : nil)
        guard let binary, missing == nil, isAllowed(tool), tool.kind == kind else {
            problems[id] = why
            // Something changed under your hand, so show what.
            if showing { review(id) }
            return nil
        }
        return (tool, binary)
    }

    private func launch(_ tool: Tool, _ binary: String) {
        let id = tool.id
        var ended = false
        do {
            let run = try ToolRun(id: id, command: tool.run, binary: binary) { [weak self] report in
                guard let self else { return }
                switch report {
                case let report? where report.started != nil:
                    if state(id) == .starting { states[id] = .on(.now) }
                case let report?:
                    ended = true
                    finish(tool, report)
                case nil:
                    runs[id] = nil
                    if ended { states[id] = .off } else { lost(tool) }
                }
            }
            runs[id] = (run, tool)
        } catch {
            states[id] = .off
            problems[id] = "Lanyard has moved or been replaced. Quit it and open it again."
            return
        }
        // macOS can take a while to check a program the first time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, state(id) == .starting else { return }
            stop(id)
            problems[id] = "It took too long to start."
        }
    }

    private func stop(_ id: String) {
        guard let run = runs[id]?.run, state(id) != .stopping else { return }
        states[id] = .stopping
        run.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + ToolGuard.grace * 2 + 2) { [weak self] in
            guard let self, runs[id]?.run === run else { return }
            problems[id] = "It won't stop. Restarting the Mac will end it."
        }
    }

    /// The command ended. If you didn't ask for that, say so.
    private func finish(_ tool: Tool, _ report: ToolReport) {
        guard state(tool.id) != .stopping else { return }
        if report.code == 0 {
            return post(Alert(badge: .jobs, title: "Finished", subtitle: "\(tool.title) turned itself off", action: .tool(tool.id), tint: tool.tint, mood: .happy))
        }
        let how = how(report)
        problems[tool.id] = how
        post(Alert(badge: .jobs, title: "Stopped", subtitle: "\(tool.title): \(how)", action: .tool(tool.id), tint: tool.tint, mood: .sad))
    }

    // MARK: Sliding

    /// Moves a slider. Its command gets one level at a time. Levels you pass while it's busy are skipped, never the last one.
    func slide(_ id: String, to level: Int) {
        guard let tool = tool(id), tool.kind == .slider, isAllowed(tool) else { return }
        let level = min(100, max(0, level))
        guard levels[id] != level || problems[id] != nil else { return }
        levels[id] = level
        wanted[id] = level
        ask(id)
    }

    /// Sends the newest level, or reads the current one if there's nothing to send.
    private func ask(_ id: String) {
        guard asking.insert(id).inserted else { return }
        Task {
            guard let (tool, binary) = await ready(id, .slider, showing: wanted[id] != nil) else { return answered(id, nil) }
            send(wanted.removeValue(forKey: id), to: tool, binary)
        }
    }

    private func send(_ level: Int?, to tool: Tool, _ binary: String) {
        let id = tool.id
        var answer: ToolReport?, late = false
        do {
            let run = try ToolRun(id: id, command: tool.run + (level.map { ["\($0)"] } ?? []), binary: binary) { [weak self] report in
                if let report {
                    if report.started == nil { answer = report }
                } else if late {
                    self?.answered(id, ToolReport(problem: "It took too long to answer."))
                } else if let answer {
                    self?.answered(id, answer)
                } else {
                    self?.unanswered(id)
                }
            }
            asks[id] = run
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak run] in
                guard let self, let run, asks[id] === run else { return }
                late = true
                run.stop()
            }
        } catch {
            answered(id, ToolReport(problem: "Lanyard has moved or been replaced. Quit it and open it again."))
        }
    }

    /// The guard went without a word, so the command may still be running.
    private func unanswered(_ id: String) {
        Task {
            await Task.detached { ToolRecord.sweep(id) }.value
            answered(id, ToolReport(problem: "Something ended Lanyard's guard, so Lanyard stopped it."))
        }
    }

    /// nil means it never ran, and `ready` has already said why.
    private func answered(_ id: String, _ report: ToolReport?) {
        asking.remove(id)
        asks[id] = nil
        guard tool(id) != nil else { wanted[id] = nil; return }
        guard let report else { wanted[id] = nil; levels[id] = nil; return }
        if report.code == 0, let level = report.line.flatMap(Double.init), 0...100 ~= level {
            problems[id] = nil
            if wanted[id] == nil { levels[id] = Int(level.rounded()) }
        } else {
            wanted[id] = nil
            levels[id] = nil
            problems[id] = report.problem ?? (report.code == 0 ? "It didn't answer with a number from 0 to 100." : how(report))
        }
        if wanted[id] != nil { ask(id) }
    }

    private func how(_ report: ToolReport) -> String {
        report.problem ?? report.line ?? report.signal.map { "It was ended by signal \($0)." } ?? "It stopped with code \(report.code ?? -1)."
    }

    /// The guard went without saying how it ended, so the command may still be running.
    private func lost(_ tool: Tool) {
        let asked = state(tool.id) == .stopping
        states[tool.id] = .stopping
        Task {
            await Task.detached { ToolRecord.sweep(tool.id) }.value
            states[tool.id] = .off
            if !asked { finish(tool, ToolReport(problem: "Something ended Lanyard's guard, so Lanyard stopped it.")) }
        }
    }

    #if DEBUG
    /// For pictures. Saves nothing.
    func sample(_ tools: [Tool], states: [String: State], allowed: [Tool], problems: [String: String] = [:], levels: [String: Int] = [:]) {
        let saved = defaults.dictionary(forKey: "tools")
        self.tools = tools
        self.states = states
        self.problems = problems
        self.levels = levels
        self.allowed = Dictionary(uniqueKeysWithValues: allowed.map { ($0.id, $0.seal) })
        defaults.set(saved, forKey: "tools")
    }
    #endif
}
