import Darwin
import Foundation

/// The same binary is the app, the `notch` command, and the hook agents call.
enum CLI {
    static let hookFlag = "--lanyard-agent-hook"

    static func wanted(_ arguments: [String]) -> Bool {
        (arguments[0] as NSString).lastPathComponent == "notch" || arguments.contains(hookFlag)
    }

    static func run(_ arguments: [String]) -> Int32 {
        StateFolder.prepare()
        if arguments.dropFirst().first == hookFlag {
            AgentHook.receive(FileHandle.standardInput.readDataToEndOfFile(), from: arguments.dropFirst(2).first.flatMap(AgentKind.init) ?? .claude)
            return 0
        }
        let command = Array(arguments.dropFirst())
        if command.first == "badge" { return BadgeCommand.run(Array(command.dropFirst())) }
        // Only with a state after it, so `notch agent "fix the tests"` can still run a program called agent.
        if command.first == "agent", command.count > 1, AgentCommand.states.keys.contains(command[1]) || command[1].hasPrefix("--") {
            return AgentCommand.run(Array(command.dropFirst()))
        }
        if command.isEmpty || ["-h", "--help"].contains(command[0]) {
            print("Usage: notch COMMAND [ARGUMENTS]\n\nRuns the command and shows in the notch when it passes or fails.\nExample: notch cargo build\n\nTo hang a badge of your own, see: notch badge --help\nTo show what an agent is doing, see: notch agent --help")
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
        if event["hook_event_name"] as? String == "SessionEnd" {
            return StateFolder.remove(id: id, in: StateFolder.agents)
        }
        let old = StateFolder.read(AgentSession.self, id: id, in: StateFolder.agents)
        guard let state = state(for: event, current: old?.state) else { return }
        let folder = event["cwd"] as? String ?? FileManager.default.currentDirectoryPath
        let asked = event["message"] as? String ?? (event["tool_name"] as? String).map { "\(kind.name) needs your permission to use \($0)" }
        let message = state == .waiting ? asked.map { String(BadgeReader.clean($0).prefix(160)) } : nil
        StateFolder.write(AgentSession(id: id, project: old?.project ?? (folder as NSString).lastPathComponent,
                                       state: state, message: message, pid: Processes.callerPastShells(),
                                       terminal: .current(), updated: .now, agent: kind.name),
                          id: id, in: StateFolder.agents)
    }
}

/// `notch agent`, for agents Lanyard has no hooks for.
enum AgentCommand {
    static let states: [String: AgentSession.State?] = ["working": .working, "waiting": .waiting, "done": .done, "end": nil as AgentSession.State?]
    static let usage = """
    Usage: notch agent STATE --from NAME [--message TEXT] [--id ID]

    STATE is working, waiting, done or end. Call it from your agent's hooks.
      --from NAME       the agent's name, such as Gemini
      --message TEXT    what it's waiting for
      --id ID           tells sessions apart. Without it, each running agent is one session.
    """

    static func run(_ arguments: [String]) -> Int32 {
        guard let word = arguments.first, let state = states[word] else { print(usage); return arguments.first == "--help" ? 0 : 64 }
        do {
            let options = try BadgeCommand.parse(arguments, allowed: ["from", "message", "id"]).1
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
            StateFolder.write(AgentSession(id: id, project: (folder as NSString).lastPathComponent, state: state,
                                           message: state == .waiting ? option("message").map { String($0.prefix(160)) } : nil,
                                           pid: pid, terminal: .current(), updated: .now, agent: name), id: id, in: StateFolder.agents)
            return 0
        } catch {
            let problem = error as? BadgeProblem ?? BadgeProblem("FAILED", error.localizedDescription)
            FileHandle.standardError.write(problem.json + Data("\n".utf8))
            return 64
        }
    }
}
