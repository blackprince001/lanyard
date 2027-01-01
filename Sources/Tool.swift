import AppKit
import CryptoKit
import SwiftUI

/// A switch or slider that runs one command. docs/TOOLS.md describes the file it comes from.
struct Tool: Identifiable, Equatable {
    /// A switch keeps its command running. A slider runs it for a moment: as it is to read the level, and with a number on the end to set it.
    enum Kind: String, CaseIterable { case `switch`, slider }
    var id: String
    var title: String
    var kind = Kind.switch
    var subtitle = ""
    var icon = "switch.2"
    var tint = CustomBadge.Tint.blue
    /// The program's full path, then its arguments.
    var run: [String] = []
    /// What was in the tool's file, and in every file its command names. Allowing a tool allows exactly this.
    var definition = "", contents = ""
    /// Why the file can't be used.
    var broken: String?

    var seal: String { definition + "." + contents }
    /// The command with its edges visible, so an argument with a space can't pass for two.
    var command: String {
        run.map { part in
            part.range(of: "^[A-Za-z0-9_@%+=:,./-]+$", options: .regularExpression) != nil ? part
                : "'" + part.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

/// Unlike a badge, a tool with anything unknown in it is refused. The part we'd skip could be the part that made it safe.
enum ToolReader {
    static func read(_ data: Data, id: String) throws -> Tool {
        guard BadgeReader.isName(id) else { throw BadgeProblem("BAD_ID", "A tool's file name can use lowercase letters, digits and hyphens, up to 40.", field: "id") }
        guard data.count <= BadgeReader.maxBytes else { throw BadgeProblem("TOO_LARGE", "A tool can be 16 KB at most.") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw BadgeProblem("BAD_JSON", "This isn't a JSON object.") }
        guard json["lanyard"] as? Int == 1 else { throw BadgeProblem("UNSUPPORTED_VERSION", "lanyard must be 1.", field: "lanyard") }
        try only(["lanyard", "title", "subtitle", "icon", "color"] + Tool.Kind.allCases.map(\.rawValue), in: json, "")

        guard let title = try text(json, "title", 24), !title.isEmpty else { throw BadgeProblem("MISSING_FIELD", "A tool needs a title.", field: "title") }
        var tool = Tool(id: id, title: title)
        tool.subtitle = try text(json, "subtitle", 60) ?? ""
        if let icon = try text(json, "icon", 60) {
            guard NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else {
                throw BadgeProblem("UNKNOWN_VALUE", "\(icon) isn't an SF Symbols name.", field: "icon")
            }
            tool.icon = icon
        }
        if let color = try text(json, "color", 20) {
            guard let tint = CustomBadge.Tint(rawValue: color) else {
                throw BadgeProblem("UNKNOWN_VALUE", "color can be \(CustomBadge.Tint.allCases.map(\.rawValue).joined(separator: ", ")).", field: "color")
            }
            tool.tint = tint
        }
        let kinds = Tool.Kind.allCases.filter { json[$0.rawValue] != nil }
        guard kinds.count == 1, let body = json[kinds[0].rawValue] as? [String: Any] else {
            throw BadgeProblem("MISSING_FIELD", "A tool needs a switch or a slider, and only one of them.", field: "switch")
        }
        tool.kind = kinds[0]
        let field = tool.kind.rawValue + ".run"
        try only(["run"], in: body, tool.kind.rawValue + ".")
        guard let run = body["run"] as? [String], let program = run.first else {
            throw BadgeProblem("MISSING_FIELD", "\(field) is a list: the program's full path, then its arguments.", field: field)
        }
        guard program.hasPrefix("/"), !program.hasSuffix("/") else { throw BadgeProblem("BAD_PROGRAM", "Start with the program's full path, such as /usr/bin/caffeinate.", field: field) }
        tool.run = run
        // Counted as it's shown, quotes and all, so the page where you allow it always has room.
        guard run.count <= 20, tool.command.unicodeScalars.count <= 400 else {
            throw BadgeProblem("TOO_LONG", "A command can have 20 parts and 400 characters at most. Put longer ones in a script.", field: field)
        }
        guard run.allSatisfy(isVisible) else { throw BadgeProblem("HIDDEN_TEXT", "The command has characters you couldn't see.", field: field) }
        tool.definition = hex(SHA256.hash(data: data))
        return tool
    }

    private static func only(_ known: [String], in json: [String: Any], _ path: String) throws {
        if let extra = json.keys.filter({ !known.contains($0) }).sorted().first {
            throw BadgeProblem("UNKNOWN_FIELD", "Lanyard doesn't know \(BadgeReader.clean(String(path + extra.prefix(40)))).", field: path + extra)
        }
    }

    private static func text(_ json: [String: Any], _ field: String, _ limit: Int) throws -> String? {
        guard let value = json[field] else { return nil }
        guard let raw = value as? String else { throw BadgeProblem("BAD_TYPE", "\(field) must be text.", field: field) }
        let clean = BadgeReader.clean(raw)
        guard clean.count <= limit else { throw BadgeProblem("TOO_LONG", "\(field) is \(clean.count) characters. The most is \(limit).", field: field) }
        return clean
    }

    /// What you read when you allow a command has to be all of it.
    private static func isVisible(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
            case .spaceSeparator: $0 == " "
            default: !$0.properties.isDefaultIgnorableCodePoint
            }
        }
    }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}

/// The files a command names, checked before every run.
enum ToolFiles {
    /// Why the program can't run, or nil if it can.
    static func problem(_ program: String) -> String? {
        var info = stat()
        guard stat(program, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return "There's no program at \(program)." }
        guard access(program, X_OK) == 0 else { return "\(program) isn't a program you can run." }
        // Lanyard couldn't stop something running as another user.
        guard info.st_mode & (S_ISUID | S_ISGID) == 0 else { return "\(program) runs as another user, so Lanyard couldn't stop it." }
        return nil
    }

    static func seal(_ run: [String], home: String = NSHomeDirectory()) -> String {
        var all = SHA256()
        for part in run {
            // Also catches --config=/path/to/file.
            for name in [part, part.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init)].compactMap({ $0 }) {
                let path = name.hasPrefix("/") ? name : home + "/" + name
                var info = stat()
                guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                all.update(data: Data("\(path.utf8.count):\(path)\(contents(path, info))".utf8))
            }
        }
        return ToolReader.hex(all.finalize())
    }

    private static func contents(_ path: String, _ info: stat) -> String {
        // Reading something like a disk image every time would take too long. Its size and dates still give a change away.
        let summary = "\(info.st_ino) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        guard info.st_size <= 200 << 20, let file = FileHandle(forReadingAtPath: path) else { return summary }
        defer { try? file.close() }
        var hash = SHA256()
        do { while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) } } catch { return summary }
        return ToolReader.hex(hash.finalize())
    }
}

/// One file for each tool.
enum ToolFolder {
    static var root: URL { StateFolder.root.appendingPathComponent("tools", isDirectory: true) }
    static func file(_ id: String) -> URL { root.appendingPathComponent(id + ".json") }

    /// Broken files are kept, so you can see what's wrong. nil means there's no such file.
    static func read(_ id: String) -> Tool? {
        let file = file(id)
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return nil }
        do {
            guard info.isRegularFile == true else { throw BadgeProblem("NOT_A_FILE", "This has to be a plain file, not a link.") }
            guard info.fileSize ?? 0 <= BadgeReader.maxBytes else { throw BadgeProblem("TOO_LARGE", "A tool can be 16 KB at most.") }
            var tool = try ToolReader.read(Data(contentsOf: file), id: id)
            tool.contents = ToolFiles.seal(tool.run)
            return tool
        } catch {
            return Tool(id: id, title: id, icon: "exclamationmark.triangle.fill", broken: (error as? BadgeProblem)?.message ?? "Lanyard couldn't read this file.")
        }
    }

    static func load() -> [Tool] {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
            .filter(BadgeReader.isName).sorted().prefix(20).compactMap(read)
    }

    static func remove(_ id: String) throws { try FileManager.default.trashItem(at: file(id), resultingItemURL: nil) }
}

/// `notch tool add`, `check`, `list` and `remove`. There's no command to allow a tool or turn one on. Those are yours to press.
enum ToolCommand {
    static let words = ["add", "check", "list", "remove"]
    static let usage = """
    Usage:
      notch tool check FILE    says OK, or what's wrong with it
      notch tool add FILE      puts it in the notch, where you allow it
      notch tool list
      notch tool remove ID

    The file's name is the tool's id. For the format, see docs/TOOLS.md.
    """

    static func run(_ arguments: [String]) -> Int32 {
        do {
            switch (arguments.first, arguments.count) {
            case ("check", 2): _ = try checked(arguments[1]); print("OK")
            case ("add", 2):
                let (tool, data) = try checked(arguments[1])
                try data.write(to: ToolFolder.file(tool.id), options: .atomic)
                print("Added \(tool.title). Allow it in the notch before it can run.")
            case ("list", 1):
                for tool in ToolFolder.load() {
                    print([tool.id, tool.broken == nil ? tool.command : "broken: \(tool.broken!)", tool.kind == .slider ? "slider" : ToolRecord.isRunning(tool.id) ? "on" : "off"].joined(separator: "\t"))
                }
            case ("remove", 2):
                guard BadgeReader.isName(arguments[1]), FileManager.default.fileExists(atPath: ToolFolder.file(arguments[1]).path) else {
                    throw BadgeProblem("NO_TOOL", "There's no tool with that id.", field: "id")
                }
                try ToolFolder.remove(arguments[1])
            default:
                print(usage)
                return 64
            }
            return 0
        } catch {
            let problem = error as? BadgeProblem ?? BadgeProblem("CANT_WRITE", error.localizedDescription)
            FileHandle.standardError.write(problem.json + Data("\n".utf8))
            return problem.code == "CANT_WRITE" ? 73 : 64
        }
    }

    private static func checked(_ path: String) throws -> (Tool, Data) {
        let file = URL(fileURLWithPath: path)
        guard file.pathExtension == "json", let data = FileManager.default.contents(atPath: file.path) else { throw BadgeProblem("NO_FILE", "Give one .json file.") }
        let tool = try ToolReader.read(data, id: file.deletingPathExtension().lastPathComponent)
        if let problem = ToolFiles.problem(tool.run[0]) { throw BadgeProblem("BAD_PROGRAM", problem, field: tool.kind.rawValue + ".run") }
        return (tool, data)
    }
}
