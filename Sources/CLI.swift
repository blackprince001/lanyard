import Darwin
import Foundation

/// The same binary is the app, the `notch` command, and the hook agents call.
enum CLI {
    static let hookFlag = "--lanyard-agent-hook"

    static func wanted(_ arguments: [String]) -> Bool {
        (arguments[0] as NSString).lastPathComponent == "notch" || arguments.contains(hookFlag) || arguments.dropFirst().first == ToolGuard.flag
    }

    static func run(_ arguments: [String]) -> Int32 {
        StateFolder.prepare()
        if arguments.dropFirst().first == hookFlag {
            AgentHook.receive(FileHandle.standardInput.readDataToEndOfFile(), from: arguments.dropFirst(2).first.flatMap(AgentKind.init) ?? .claude)
            return 0
        }
        let command = Array(arguments.dropFirst())
        if command.first == ToolGuard.flag { ToolGuard.run(Array(command.dropFirst())) }
        // The same care as for agent below, so a program called tool still runs.
        if command.first == "tool", command.count > 1, ToolCommand.words.contains(command[1]) || command[1].hasPrefix("-") {
            return ToolCommand.run(Array(command.dropFirst()))
        }
        if command.first == "badge" { return BadgeCommand.run(Array(command.dropFirst())) }
        // Only with a state after it, so `notch agent "fix the tests"` can still run a program called agent.
        if command.first == "agent", command.count > 1, AgentCommand.states.keys.contains(command[1]) || command[1].hasPrefix("--") {
            return AgentCommand.run(Array(command.dropFirst()))
        }
        if command.isEmpty || ["-h", "--help"].contains(command[0]) {
            print("Usage: notch COMMAND [ARGUMENTS]\n\nRuns the command and shows in the notch when it passes or fails.\nExample: notch cargo build\n\nTo hang a badge of your own, see: notch badge --help\nTo show what an agent is doing, see: notch agent --help\nTo add a switch that runs a command, see: notch tool --help")
            return command.isEmpty ? 64 : 0
        }
        return runJob(command)
    }

    /// The program and, if it's a plain word, what follows it. Other arguments may hold secrets.
    static func jobName(_ command: [String]) -> String {
        let program = (command[0] as NSString).lastPathComponent
        guard command.count > 1, command[1].count <= 30,
              command[1].range(of: "^[A-Za-z][A-Za-z0-9:_.-]*$", options: .regularExpression) != nil
        else { return program }
        return program + " " + command[1]
    }

    private static func runJob(_ command: [String]) -> Int32 {
        var job = Job(id: UUID().uuidString, name: jobName(command),
                      project: (FileManager.default.currentDirectoryPath as NSString).lastPathComponent,
                      pid: getpid(), terminal: .current(), started: .now)

        // Ctrl-C belongs to the command. We stay alive to report how it ended.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for number in [SIGINT, SIGQUIT] {
            signal(number, SIG_IGN)
            sigaddset(&defaults, number)
        }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))

        var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) }
        argv.append(nil)
        var child: pid_t = 0
        let failure = posix_spawnp(&child, command[0], nil, &attributes, argv, environ)
        guard failure == 0 else {
            FileHandle.standardError.write(Data("notch: \(command[0]): \(String(cString: strerror(failure)))\n".utf8))
            return failure == ENOENT ? 127 : 126
        }
        StateFolder.write(job, id: job.id, in: StateFolder.jobs)

        var status: Int32 = 0
        while waitpid(child, &status, 0) < 0 && errno == EINTR {}
        let signalled = status & 0x7f
        let code = signalled == 0 ? (status >> 8) & 0xff : 128 + signalled
        job.ended = .now
        job.exitCode = code
        StateFolder.write(job, id: job.id, in: StateFolder.jobs)
        return code
    }
}

enum AgentHook {
    /// What an event means for the session. nil leaves it as it was.
    static func state(for event: [String: Any], current: AgentSession.State?) -> AgentSession.State? {
        switch event["hook_event_name"] as? String {
        case "SessionStart": return current ?? .done
        case "UserPromptSubmit": return .working
        case "PermissionRequest": return .waiting
        // Other tools can start while one waits for your answer.
        case "PreToolUse": return current == .waiting ? nil : .working
        case "Interrupt": return .done
        // A tool finishing after a question means you answered it.
        case "PostToolUse", "PostToolUseFailure": return current == .waiting || current == nil ? .working : nil
        case "Notification":
            switch event["notification_type"] as? String {
            case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input": return .waiting
            case "idle_prompt": return current == .waiting ? nil : .done
            default: return nil
            }
        case "Stop", "StopFailure":
            let tasks = event["background_tasks"] as? [[String: Any]] ?? []
            return tasks.contains { $0["status"] as? String == "running" } ? .working : .done
        default: return nil
        }
    }

    static func receive(_ data: Data, from kind: AgentKind) {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = event["session_id"] as? String else { return }
        // Agents run several tools at once. Without taking turns, one hook could undo what another just wrote.
        let lock = open(StateFolder.root.appendingPathComponent("agents.lock").path, O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }
        if event["hook_event_name"] as? String == "SessionEnd" {
            return StateFolder.remove(id: id, in: StateFolder.agents)
        }
        let old = StateFolder.read(AgentSession.self, id: id, in: StateFolder.agents)
        guard let new = session(for: event, id: id, old: old, kind: kind, pid: Processes.callerPastShells(), terminal: .current()) else { return }
        StateFolder.write(new, id: id, in: StateFolder.agents)
    }

    /// The session after an event, or nil if there's nothing new to show.
    static func session(for event: [String: Any], id: String, old: AgentSession?, kind: AgentKind, pid: Int32, terminal: Terminal,
                        now: Date = .now) -> AgentSession? {
        let name = event["hook_event_name"] as? String
        // A subagent's steps would hide what the main one is doing.
        let step = name == "PreToolUse" || name == "PostToolUse", inner = event["agent_id"] != nil
        let next = state(for: event, current: old?.state)
        guard next != nil || old != nil, let state = next ?? old?.state else { return nil }
        let folder = event["cwd"] as? String ?? FileManager.default.currentDirectoryPath
        var new = old ?? AgentSession(id: id, project: (folder as NSString).lastPathComponent, state: state, pid: pid, terminal: terminal, updated: now)
        new.state = state
        new.pid = pid
        new.terminal = terminal
        new.agent = kind.name
        if name == "UserPromptSubmit" { new.started = now; new.doing = nil }
        if step, !inner, let doing = AgentStep.describe(event) { new.doing = doing }
        switch state {
        case .waiting:
            if next != nil {
                let asked = event["message"] as? String ?? (event["tool_name"] as? String).map { "\(kind.name) needs your permission to use \($0)" }
                new.message = asked.map { String(BadgeReader.clean($0).prefix(160)) }
            }
        case .working:
            new.message = nil
            if name == "Stop" { new.doing = "Waiting for background work" }
        case .done:
            new.doing = nil
            if let last = event["last_assistant_message"] as? String { new.message = AgentStep.firstLine(last, 160) }
            else if old?.state != .done { new.message = nil }
        }
        let given = event["title"] as? String ?? (kind == .claude ? (event["transcript_path"] as? String).flatMap(AgentStep.title) : nil)
        if let title = given.flatMap({ AgentStep.firstLine($0, 80) }) { new.title = title }
        else if new.title == nil, let prompt = event["prompt"] as? String { new.title = AgentStep.firstLine(prompt, 80) }
        guard new != old else { return nil }
        new.updated = now
        return new
    }
}

/// Puts an agent's events into a few plain words.
enum AgentStep {
    /// nil for tools that aren't worth a mention, which leaves the last step showing.
    static func describe(_ event: [String: Any]) -> String? {
        guard let tool = event["tool_name"] as? String, !tool.isEmpty else { return nil }
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let file = (input["file_path"] as? String ?? input["notebook_path"] as? String).map { ($0 as NSString).lastPathComponent }
        let about = (input["description"] as? String).flatMap { firstLine($0, 80) }
        let words: String
        switch tool.lowercased() {
        case "bash", "shell", "exec_command": words = about ?? command(input["command"] as? String)
        case "read": words = "Reading \(file ?? "a file")"
        case "edit", "write", "multiedit", "notebookedit", "patch": words = "Editing \(file ?? "a file")"
        case "apply_patch": words = "Editing files"
        case "grep", "glob", "list": words = "Searching the files"
        case "webfetch", "websearch", "web_search": words = "Looking online"
        case "task", "agent": words = about.map { "Subagent: \($0)" } ?? "Running a subagent"
        case "skill": words = "Reading a skill"
        case "askuserquestion", "question": words = "Asking you a question"
        case "exitplanmode": words = "Showing you its plan"
        case let name where name.hasPrefix("todo") || ["taskcreate", "taskupdate", "taskget", "tasklist", "toolsearch", "update_plan"].contains(name): return nil
        default:
            let parts = tool.components(separatedBy: "__")
            words = "Using " + (parts.first == "mcp" && parts.count > 2 ? parts[1] : tool).replacingOccurrences(of: "_", with: " ")
        }
        return String(BadgeReader.clean(words).prefix(100))
    }

    /// Only the program and a plain word after it, because the rest may hold secrets.
    private static func command(_ text: String?) -> String {
        let words = (text ?? "").split(whereSeparator: \.isWhitespace).prefix(2).map(String.init)
        guard let program = words.first, !["cd", "export", "env"].contains(program),
              program.range(of: "^[A-Za-z0-9_./-]+$", options: .regularExpression) != nil else { return "Running a command" }
        return "Running " + CLI.jobName(words)
    }

    /// The first line with words in it, without Markdown marks. Lines that start with a tag were put there by a program.
    static func firstLine(_ text: String, _ limit: Int) -> String? {
        for line in text.split(whereSeparator: \.isNewline).prefix(50) {
            let plain = BadgeReader.clean(line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""))
                .trimmingCharacters(in: CharacterSet(charactersIn: "#>*- ").union(.whitespaces))
            if plain.hasPrefix("<") { return nil }
            if !plain.isEmpty { return plain.count > limit ? plain.prefix(limit - 1) + "…" : plain }
        }
        return nil
    }

    /// Claude Code keeps the session's title in its transcript and repeats it as it goes, so the end is enough.
    /// A name you gave it with /rename wins.
    static func title(_ path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        guard let data = try? file.readToEnd() else { return nil }
        var titles: [String: String] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) where line.count < 2000 {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = entry["type"] as? String else { continue }
            if type == "ai-title", let title = entry["aiTitle"] as? String { titles[type] = title }
            if type == "custom-title", let title = entry["customTitle"] as? String { titles[type] = title }
        }
        return titles["custom-title"] ?? titles["ai-title"]
    }
}

/// `notch agent`, for agents Lanyard has no hooks for.
enum AgentCommand {
    static let states: [String: AgentSession.State?] = ["working": .working, "waiting": .waiting, "done": .done, "end": nil as AgentSession.State?]
    static let usage = """
    Usage: notch agent STATE --from NAME [--title TEXT] [--message TEXT] [--id ID]

    STATE is working, waiting, done or end. Call it from your agent's hooks.
      --from NAME       the agent's name, such as Gemini
      --title TEXT      what the session is about. It stays until you change it.
      --message TEXT    what it's doing, what it's waiting for, or how it ended
      --id ID           tells sessions apart. Without it, each running agent is one session.
    """

    static func run(_ arguments: [String]) -> Int32 {
        guard let word = arguments.first, let state = states[word] else { print(usage); return arguments.first == "--help" ? 0 : 64 }
        do {
            let options = try BadgeCommand.parse(arguments, allowed: ["from", "title", "message", "id"]).1
            func option(_ key: String) -> String? { options.last { $0.0 == key }.map { BadgeReader.clean($0.1) } }
            guard let name = option("from"), !name.isEmpty, name.count <= 24 else {
                throw BadgeProblem("MISSING_FIELD", "Say which agent with --from, in 24 characters or fewer.", field: "from")
            }
            let pid = Processes.callerPastShells()
            let slug = String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
            let id = "\(slug)-\(option("id") ?? String(pid))"
            guard StateFolder.file(id, in: StateFolder.agents) != nil else {
                throw BadgeProblem("BAD_ID", "The id can use letters, digits, hyphens and underscores.", field: "id")
            }
            guard let state else { StateFolder.remove(id: id, in: StateFolder.agents); return 0 }
            let folder = FileManager.default.currentDirectoryPath
            let old = StateFolder.read(AgentSession.self, id: id, in: StateFolder.agents)
            let message = option("message").map { String($0.prefix(160)) }
            StateFolder.write(AgentSession(id: id, project: (folder as NSString).lastPathComponent, state: state,
                                           message: state == .working ? nil : message, pid: pid, terminal: .current(), updated: .now, agent: name,
                                           title: option("title").map { String($0.prefix(80)) } ?? old?.title,
                                           doing: state == .working ? message : nil,
                                           // Working again after an answer is still the same piece of work.
                                           started: state == .working && old?.state == .done ? .now : old?.started ?? .now),
                              id: id, in: StateFolder.agents)
            return 0
        } catch {
            let problem = error as? BadgeProblem ?? BadgeProblem("FAILED", error.localizedDescription)
            FileHandle.standardError.write(problem.json + Data("\n".utf8))
            return 64
        }
    }
}
