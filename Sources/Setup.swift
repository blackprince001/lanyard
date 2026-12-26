import Foundation

/// Agents Lanyard can connect for you. Anything else can use `notch agent`.
enum AgentKind: String, CaseIterable, Identifiable {
    case claude, codex, opencode
    var id: String { rawValue }
    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
    private var folder: URL {
        let path = switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        case .opencode: ".config/opencode"
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path, isDirectory: true)
    }
    /// The one file connecting changes.
    var file: URL {
        let name = switch self {
        case .claude: "settings.json"
        case .codex: "hooks.json"
        case .opencode: "plugins/lanyard.js"
        }
        return folder.appendingPathComponent(name)
    }
    /// It has run on this Mac at least once.
    var isHere: Bool { FileManager.default.fileExists(atPath: folder.path) }
    var isConnected: Bool { AgentSetup.isConnected(file) }
    var isBehind: Bool { AgentSetup.isBehind(self, file) }

    /// Events we listen to. Claude Code and Codex use the same shape of hooks file.
    var events: [String] {
        switch self {
        case .claude: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Notification", "Stop", "StopFailure", "SessionEnd"]
        case .codex: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd"]
        case .opencode: []
        }
    }
    /// What's left for you to do after connecting.
    var nextStep: String {
        switch self {
        case .claude: "Claude Code is connected. Sessions already open may need a restart."
        case .codex: "One more step: type /hooks in Codex and trust the ones from Lanyard."
        case .opencode: "OpenCode is connected. Restart it if it's open."
        }
    }
}

enum AgentSetup {
    static func isConnected(_ url: URL) -> Bool {
        (try? String(contentsOf: url, encoding: .utf8))?.contains(CLI.hookFlag) ?? false
    }

    /// Connected by an older Lanyard, which didn't ask to hear about each step.
    static func isBehind(_ kind: AgentKind, _ url: URL) -> Bool {
        guard isConnected(url), let data = try? Data(contentsOf: url) else { return false }
        if kind == .opencode { return !String(decoding: data, as: UTF8.self).contains("PreToolUse") }
        let hooks = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["hooks"] as? [String: Any]
        return !kind.events.allSatisfy { event in
            (hooks?[event] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(CLI.hookFlag) == true }
            }
        }
    }

    static func change(_ kind: AgentKind, connect: Bool, binary: String, file: URL? = nil) throws {
        let file = file ?? kind.file
        if kind == .opencode { try changePlugin(file, connect: connect, binary: binary) }
        else { try changeHooks(kind, file, connect: connect, binary: binary) }
    }

    /// The hook never prints and never fails, so it can't get in the agent's way.
    static func command(_ kind: AgentKind, binary: String) -> String {
        "'" + binary.replacingOccurrences(of: "'", with: "'\\''") + "' \(CLI.hookFlag) \(kind.rawValue) >/dev/null 2>&1 || true"
    }

    /// jq keeps the rest of the file in order.
    private static func changeHooks(_ kind: AgentKind, _ file: URL, connect: Bool, binary: String) throws {
        let url = file.resolvingSymlinksInPath()
        let jq = "/usr/bin/jq"
        guard FileManager.default.isExecutableFile(atPath: jq) else { throw Problem("This needs /usr/bin/jq, which comes with macOS 15 and later.") }

        let exists = FileManager.default.fileExists(atPath: url.path)
        if !exists {
            guard connect else { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}\n".utf8).write(to: url)
        }
        // Codex allows three seconds at most for some events.
        let program = """
        def clean: map(.hooks = ((.hooks // []) | map(select((.command // "") | contains($flag) | not))))
                   | map(select(.hooks | length > 0));
        reduce ($events | split(","))[] as $e (.;
          ((.hooks[$e] // []) | clean) as $kept
          | (if $connect == "yes" then $kept + [{hooks: [{type: "command", command: $cmd, timeout: 3}]}] else $kept end) as $new
          | if ($new | length) > 0 then .hooks[$e] = $new else del(.hooks[$e]) end)
        """
        guard let result = Processes.output(jq, ["--arg", "flag", CLI.hookFlag, "--arg", "events", kind.events.joined(separator: ","),
                                                 "--arg", "connect", connect ? "yes" : "no",
                                                 "--arg", "cmd", command(kind, binary: binary), program, url.path]),
              result.status == 0, !result.data.isEmpty
        else { throw Problem("\(kind.name)'s settings file couldn't be read, so nothing was changed.") }

        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        if exists {
            let backup = url.appendingPathExtension("lanyard-backup")
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: url, to: backup)
        }
        try result.data.write(to: url, options: .atomic)
        if let permissions { try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    /// OpenCode loads plugins from a folder, so this is a file of our own.
    private static func changePlugin(_ file: URL, connect: Bool, binary: String) throws {
        let files = FileManager.default
        if files.fileExists(atPath: file.path), !isConnected(file) { throw Problem("\(file.path) belongs to something else, so nothing was changed.") }
        guard connect else { return try files.fileExists(atPath: file.path) ? files.removeItem(at: file) : () }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = String(decoding: try JSONSerialization.data(withJSONObject: binary, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
        try Data(plugin.replacingOccurrences(of: "BINARY", with: path).utf8).write(to: file, options: .atomic)
    }

    private static let plugin = """
    // Written by Lanyard. Tells the notch when OpenCode is working, finished or waiting for you.
    // Disconnect OpenCode in Lanyard's settings to remove it.
    import { spawn } from "node:child_process"

    const send = (event) => new Promise((done) => {
      const child = spawn(BINARY, ["\(CLI.hookFlag)", "opencode"], { stdio: ["pipe", "ignore", "ignore"] })
      child.on("error", done)
      child.on("close", done)
      child.stdin.on("error", () => {})
      child.stdin.end(JSON.stringify(event))
    })

    const server = async ({ directory }) => {
      const last = new Map(), titles = new Map(), children = new Set()
      let queue = Promise.resolve()
      const tell = (id, name, message) => {
        if (!id || children.has(id) || last.get(id) === name) return
        name === "SessionEnd" ? last.delete(id) : last.set(id, name)
        // One at a time, so a quick finish can't arrive before its start.
        post(id, { hook_event_name: name, message })
      }
      const post = (id, event) => {
        queue = queue.then(() => send({ session_id: id, cwd: directory, title: titles.get(id), ...event })).catch(() => {})
      }
      const steps = new Set()
      return {
        event: async ({ event }) => {
          const p = event.properties ?? {}, id = p.sessionID ?? p.info?.id
          switch (event.type.replace(".v2.", ".")) {
            case "session.created":
              if (p.info?.parentID) children.add(id)
              else tell(id, "SessionStart")
              break
            case "session.updated":
              if (p.info?.title && !p.info.title.startsWith("New session")) titles.set(id, p.info.title)
              break
            case "message.part.updated": {
              const part = p.part, session = part?.sessionID
              if (part?.type !== "tool" || part.state?.status !== "running" || !session || children.has(session) || steps.has(part.callID)) break
              steps.add(part.callID)
              const { command, description, filePath } = part.state.input ?? {}
              post(session, { hook_event_name: "PreToolUse", tool_name: part.tool, tool_input: { command, description, file_path: filePath } })
              break
            }
            case "session.status":
              if (p.status?.type === "idle") tell(id, "Stop")
              else if (last.get(id) !== "PermissionRequest") tell(id, "UserPromptSubmit")
              break
            case "session.idle": tell(id, "Stop"); break
            case "session.deleted": tell(id, "SessionEnd"); break
            case "permission.asked": tell(id, "PermissionRequest", "OpenCode needs your permission" + (p.permission ? " to use " + p.permission : "")); break
            case "question.asked": tell(id, "PermissionRequest", "OpenCode has a question"); break
            case "permission.replied": case "question.replied": case "question.rejected": tell(id, "UserPromptSubmit"); break
          }
        },
      }
    }

    export default { id: "lanyard", server }

    """
}

/// Puts `notch` in ~/.local/bin as a link to the app.
enum CommandSetup {
    static var link: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/notch") }

    static var isInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == Bundle.main.executablePath
    }

    static func install() throws {
        guard let binary = Bundle.main.executablePath else { return }
        let files = FileManager.default
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let old = try? files.destinationOfSymbolicLink(atPath: link.path) {
            guard old.hasSuffix("/Lanyard") else { throw Problem("Another notch command is already at \(link.path).") }
            try files.removeItem(at: link)
        } else if files.fileExists(atPath: link.path) {
            throw Problem("Another notch command is already at \(link.path).")
        }
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: binary)
    }
}

struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
