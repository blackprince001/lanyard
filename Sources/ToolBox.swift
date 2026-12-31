import Foundation
import Observation

/// Every tool, whether it's on, and what went wrong. The only way a command gets started is `press`.
@MainActor @Observable
final class ToolBox {
    enum State: Equatable { case off, starting, on(Date), stopping }

    private(set) var tools: [Tool] = []
    private(set) var problems: [String: String] = [:]
    private(set) var states: [String: State] = [:]
    /// The seal of each tool as it was when you allowed it.
    private(set) var allowed: [String: String] { didSet { defaults.set(allowed, forKey: "tools") } }

    @ObservationIgnored var post: (Alert) -> Void = { _ in }
    @ObservationIgnored var review: (String) -> Void = { _ in }
    @ObservationIgnored var removed: (String) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let binary: String?
    @ObservationIgnored private var runs: [String: (run: ToolRun, tool: Tool)] = [:]
    @ObservationIgnored private var seen: Set<String>?
    @ObservationIgnored private var loads = 0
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

    /// Safe to call as often as you like. Only the newest answer counts.
    func load() {
        loads += 1
        let load = loads, sweep = sweep()
        Task {
            await sweep.value
            let found = await Task.detached { ToolFolder.load() }.value
            if load == loads { apply(found) }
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
    }

    func remove(_ id: String) {
        do { try ToolFolder.remove(id) } catch {
            if FileManager.default.fileExists(atPath: ToolFolder.file(id).path) {
                problems[id] = "It couldn't be moved to the Trash."
                return
            }
        }
        stop(id)
        allowed[id] = nil
        problems[id] = nil
        tools.removeAll { $0.id == id }
        removed(id)
    }

    // MARK: On and off

    /// The switch. Does nothing while the last press is still being carried out.
    func press(_ id: String) {
        switch state(id) {
        case .on: stop(id)
        case .off: start(id)
        case .starting, .stopping: break
        }
    }

    private func start(_ id: String) {
        states[id] = .starting
        problems[id] = nil
        let sweep = sweep()
        Task {
            await sweep.value
            // Read again now, because what's on screen may be old.
            let (tool, missing) = await Task.detached { () -> (Tool?, String?) in
                let tool = ToolFolder.read(id)
                return (tool, tool?.run.first.flatMap(ToolFiles.problem))
            }.value
            guard let tool else { states[id] = .off; load(); return }
            if let at = tools.firstIndex(where: { $0.id == id }), tools[at] != tool { tools[at] = tool }
            if tool.broken != nil { return refuse(id, nil) }
            if let missing { return refuse(id, missing) }
            guard isAllowed(tool) else { return refuse(id, nil) }
            guard let binary else { return refuse(id, "Lanyard can't find itself. Open it again.") }
            launch(tool, binary)
        }
    }

    private func refuse(_ id: String, _ why: String?) {
        states[id] = .off
        problems[id] = why
        // Something changed under the switch, so show what.
        review(id)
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
        let how = report.problem ?? report.line ?? report.signal.map { "It was ended by signal \($0)." } ?? "It stopped with code \(report.code ?? -1)."
        problems[tool.id] = how
        post(Alert(badge: .jobs, title: "Stopped", subtitle: "\(tool.title): \(how)", action: .tool(tool.id), tint: tool.tint, mood: .sad))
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
    func sample(_ tools: [Tool], states: [String: State], allowed: [Tool], problems: [String: String] = [:]) {
        let saved = defaults.dictionary(forKey: "tools")
        self.tools = tools
        self.states = states
        self.problems = problems
        self.allowed = Dictionary(uniqueKeysWithValues: allowed.map { ($0.id, $0.seal) })
        defaults.set(saved, forKey: "tools")
    }
    #endif
}
