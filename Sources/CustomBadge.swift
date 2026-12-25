import AppKit
import SwiftUI

/// A badge from another program. docs/PROTOCOL.md describes the file it comes from.
struct CustomBadge: Identifiable, Equatable {
    enum State: String, CaseIterable {
        case needsYou = "needs-you", failed, active, done, quiet
        var isUrgent: Bool { self == .needsYou || self == .failed }
        var rank: Int { Self.allCases.firstIndex(of: self)! }
    }
    enum Tint: String, CaseIterable {
        case purple, blue, orange, red, green, pink, teal
        var color: Color {
            switch self {
            case .purple: Palette.purple
            case .blue: Palette.blue
            case .orange: Palette.orange
            case .red: Palette.red
            case .green: Palette.green
            case .pink: Palette.pink
            case .teal: Palette.teal
            }
        }
        var ink: Color { self == .orange ? Palette.ink : .white }
    }
    struct ListRow: Equatable { var title: String, subtitle: String }
    enum Body: Equatable { case text, progress(Double), number(String, caption: String), list([ListRow]) }
    enum Action: Equatable { case link(label: String, url: URL), terminal(label: String) }

    var source: String
    var name: String
    var title: String
    var subtitle = ""
    var icon = "tag.fill"
    var tint = Tint.purple
    var state = State.quiet
    var body = Body.text
    var actions: [Action] = []
    var expires: Date
    var terminal: Terminal?

    var id: String { source + "/" + name }
    var progress: Double? { if case .progress(let value) = body { value } else { nil } }
}

struct BadgeProblem: Error, Equatable {
    var code: String, message: String, field: String?
    init(_ code: String, _ message: String, field: String? = nil) { self.code = code; self.message = message; self.field = field }

    var json: Data {
        var error = ["code": code, "message": message]
        error["field"] = field
        return (try? JSONSerialization.data(withJSONObject: ["error": error], options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }
}

/// Everything in a badge file is untrusted, so it's all checked here, before anything is drawn.
enum BadgeReader {
    static let maxBytes = 16 * 1024

    static func isName(_ text: String) -> Bool {
        text.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil
    }

    /// `strict` refuses values Lanyard doesn't know. The app reads loosely instead, so badges
    /// written for a newer version still show.
    static func read(_ data: Data, source: String, name: String, written: Date, strict: Bool = false) throws -> CustomBadge {
        guard isName(source) else { throw BadgeProblem("BAD_SOURCE", "The source can use lowercase letters, digits and hyphens, up to 40.", field: "source") }
        guard isName(name) else { throw BadgeProblem("BAD_ID", "The id can use lowercase letters, digits and hyphens, up to 40.", field: "id") }
        guard data.count <= maxBytes else { throw BadgeProblem("TOO_LARGE", "A badge can be 16 KB at most.") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw BadgeProblem("BAD_JSON", "This isn't a JSON object.") }
        guard json["lanyard"] as? Int == 1 else { throw BadgeProblem("UNSUPPORTED_VERSION", "lanyard must be 1.", field: "lanyard") }

        func text(_ value: Any?, _ field: String, _ limit: Int) throws -> String? {
            guard let value else { return nil }
            guard let raw = value as? String else { throw BadgeProblem("BAD_TYPE", "\(field) must be text.", field: field) }
            let clean = clean(raw)
            guard clean.count <= limit else {
                throw BadgeProblem("TOO_LONG", "\(field) is \(clean.count) characters. The most is \(limit).", field: field)
            }
            return clean
        }
        func choice<T: RawRepresentable & CaseIterable>(_ field: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let value = json[field] else { return nil }
            if let known = (value as? String).flatMap(T.init(rawValue:)) { return known }
            guard strict else { return nil }
            throw BadgeProblem("UNKNOWN_VALUE", "\(field) can be \(T.allCases.map(\.rawValue).joined(separator: ", ")).", field: field)
        }

        guard let title = try text(json["title"], "title", 24), !title.isEmpty else {
            throw BadgeProblem("MISSING_FIELD", "A badge needs a title.", field: "title")
        }
        let start = min(written, .now)
        var badge = CustomBadge(source: source, name: name, title: title, expires: start.addingTimeInterval(3600))
        badge.subtitle = try text(json["subtitle"], "subtitle", 60) ?? ""
        badge.tint = try choice("color", CustomBadge.Tint.self) ?? .purple
        badge.state = try choice("state", CustomBadge.State.self) ?? .quiet
        if let icon = try text(json["icon"], "icon", 60) {
            if NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil { badge.icon = icon }
            else if strict { throw BadgeProblem("UNKNOWN_VALUE", "\(icon) isn't an SF Symbols name.", field: "icon") }
        }
        if let value = json["expires"] {
            guard let date = (value as? String).flatMap({ try? Date($0, strategy: .iso8601) }) else {
                throw BadgeProblem("BAD_DATE", "expires must look like 2026-12-25T18:00:00Z.", field: "expires")
            }
            badge.expires = min(date, start.addingTimeInterval(86_400))
        }
        if let body = json["body"] {
            guard let body = body as? [String: Any] else { throw BadgeProblem("BAD_TYPE", "body must be an object.", field: "body") }
            switch body["type"] as? String {
            case "progress":
                guard let value = (body["value"] as? NSNumber)?.doubleValue, (0...1).contains(value) else {
                    throw BadgeProblem("BAD_VALUE", "Progress goes from 0 to 1.", field: "body.value")
                }
                badge.body = .progress(value)
            case "number":
                guard let value = try text(body["value"], "body.value", 8), !value.isEmpty else {
                    throw BadgeProblem("MISSING_FIELD", "A number body needs a value, as text.", field: "body.value")
                }
                badge.body = .number(value, caption: try text(body["caption"], "body.caption", 60) ?? "")
            case "list":
                guard let rows = body["rows"] as? [[String: Any]], (1...10).contains(rows.count) else {
                    throw BadgeProblem("BAD_VALUE", "A list needs 1 to 10 rows.", field: "body.rows")
                }
                badge.body = .list(try rows.map {
                    .init(title: try text($0["title"], "body.rows.title", 40) ?? "", subtitle: try text($0["subtitle"], "body.rows.subtitle", 60) ?? "")
                })
            case let other:
                if strict { throw BadgeProblem("UNKNOWN_VALUE", "body.type \(other ?? "is missing"). It can be progress, number or list.", field: "body.type") }
            }
        }
        if let actions = json["actions"] {
            guard let actions = actions as? [[String: Any]], actions.count <= 3 else {
                throw BadgeProblem("BAD_VALUE", "actions is a list of up to three.", field: "actions")
            }
            for action in actions {
                let label = try text(action["label"], "actions.label", 24) ?? ""
                switch action["type"] as? String {
                case "link":
                    guard let url = (action["url"] as? String).flatMap(link) else {
                        throw BadgeProblem("BAD_LINK", "Links must be https, or http on localhost.", field: "actions.url")
                    }
                    badge.actions.append(.link(label: label.isEmpty ? "Open" : label, url: url))
                case "terminal": badge.actions.append(.terminal(label: label.isEmpty ? "Go to terminal" : label))
                case let other:
                    if strict { throw BadgeProblem("UNKNOWN_VALUE", "Action type \(other ?? "is missing"). It can be link or terminal.", field: "actions.type") }
                }
            }
        }
        if let saved = json["terminal"], let data = try? JSONSerialization.data(withJSONObject: ["t": saved]) {
            badge.terminal = (try? JSONDecoder().decode([String: Terminal].self, from: data))?["t"]
        }
        return badge
    }

    /// One line, with nothing invisible that could make it read differently from what was written.
    static func clean(_ text: String) -> String {
        let kept = text.unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: " "
            default: Character(scalar)
            }
        }
        let hidden: Set<Unicode.Scalar> = Set([0x200E, 0x200F, 0x061C].compactMap(Unicode.Scalar.init)
            + (0x202A...0x202E).compactMap(Unicode.Scalar.init) + (0x2066...0x2069).compactMap(Unicode.Scalar.init))
        var scalars = String.UnicodeScalarView()
        for character in kept { for scalar in character.unicodeScalars where !hidden.contains(scalar) { scalars.append(scalar) } }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    static func link(_ text: String) -> URL? {
        guard text.count <= 2000, let url = URL(string: text), let host = url.host()?.lowercased(), !host.isEmpty,
              url.user() == nil, url.password() == nil else { return nil }
        if url.scheme?.lowercased() == "https" { return url }
        return url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1"].contains(host) ? url : nil
    }
}

/// The badges folder: one folder for each source, one file for each badge.
enum BadgeFolder {
    static var root: URL { StateFolder.root.appendingPathComponent("badges", isDirectory: true) }

    static func file(_ source: String, _ name: String) -> URL {
        root.appendingPathComponent(source, isDirectory: true).appendingPathComponent(name + ".json")
    }

    static func sources() -> [String] {
        let found = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return Array(found.filter {
            let kind = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return kind?.isDirectory == true && kind?.isSymbolicLink != true && BadgeReader.isName($0.lastPathComponent)
        }.map(\.lastPathComponent).sorted().prefix(30))
    }

    /// Bad files are skipped. Expired ones are deleted.
    static func load(_ sources: [String], now: Date = .now) -> [CustomBadge] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        return sources.flatMap { source -> [CustomBadge] in
            let folder = root.appendingPathComponent(source, isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
            let badges = files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.prefix(20).compactMap { file -> CustomBadge? in
                guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                      let size = info.fileSize, size <= BadgeReader.maxBytes, let data = try? Data(contentsOf: file),
                      let badge = try? BadgeReader.read(data, source: source, name: file.deletingPathExtension().lastPathComponent,
                                                        written: info.contentModificationDate ?? now) else { return nil }
                guard badge.expires > now else { try? FileManager.default.removeItem(at: file); return nil }
                return badge
            }
            return badges
        }.sorted { ($0.state.rank, $0.id) < ($1.state.rank, $1.id) }
    }
}

/// `notch badge set`, `remove` and `check`.
enum BadgeCommand {
    static let usage = """
    Usage:
      notch badge set ID --from SOURCE --title TEXT [options]
      notch badge remove ID --from SOURCE
      notch badge check FILE

    Options for set:
      --subtitle TEXT       up to 60 characters
      --icon NAME           an SF Symbols name
      --color NAME          purple, blue, orange, red, green, pink, teal
      --state NAME          quiet, active, needs-you, done, failed
      --progress NUMBER     from 0 to 1
      --number TEXT         one big value, up to 8 characters
      --caption TEXT        goes with --number
      --link LABEL=URL      a button that opens a page (up to three buttons)
      --terminal LABEL      a button that comes back to this terminal
      --minutes NUMBER      how long the badge stays, 60 by default and 1440 at most
    """

    static func run(_ arguments: [String]) -> Int32 {
        do {
            switch arguments.first {
            case "set": try set(Array(arguments.dropFirst()))
            case "remove":
                let (name, options) = try parse(Array(arguments.dropFirst()), allowed: ["from"])
                let source = try source(options)
                guard BadgeReader.isName(name) else { throw BadgeProblem("BAD_ID", "That isn't a badge id.", field: "id") }
                try? FileManager.default.removeItem(at: BadgeFolder.file(source, name))
            case "check":
                guard arguments.count == 2, let data = FileManager.default.contents(atPath: arguments[1]) else {
                    throw BadgeProblem("NO_FILE", "Give one file to check.")
                }
                _ = try BadgeReader.read(data, source: "check", name: "check", written: .now, strict: true)
                print("OK")
            default:
                print(usage)
                return ["-h", "--help"].contains(arguments.first) ? 0 : 64
            }
            return 0
        } catch {
            let problem = error as? BadgeProblem ?? BadgeProblem("CANT_WRITE", error.localizedDescription)
            FileHandle.standardError.write(problem.json + Data("\n".utf8))
            return problem.code == "CANT_WRITE" ? 73 : 64
        }
    }

    private static func source(_ options: [(String, String)]) throws -> String {
        guard let source = options.last(where: { $0.0 == "from" })?.1 else {
            throw BadgeProblem("MISSING_FIELD", "Say who the badge is from with --from.", field: "source")
        }
        guard BadgeReader.isName(source) else {
            throw BadgeProblem("BAD_SOURCE", "The source can use lowercase letters, digits and hyphens, up to 40.", field: "source")
        }
        return source
    }

    static func parse(_ arguments: [String], allowed: Set<String>) throws -> (String, [(String, String)]) {
        guard let name = arguments.first, !name.hasPrefix("-") else { throw BadgeProblem("MISSING_FIELD", "Give the badge an id.", field: "id") }
        var options: [(String, String)] = [], rest = arguments.dropFirst()
        while let flag = rest.popFirst() {
            let key = String(flag.dropFirst(2))
            guard flag.hasPrefix("--"), allowed.contains(key) else { throw BadgeProblem("UNKNOWN_OPTION", "\(flag) isn't an option here.") }
            guard let value = rest.popFirst() else { throw BadgeProblem("MISSING_VALUE", "\(flag) needs a value.") }
            options.append((key, value))
        }
        return (name, options)
    }

    /// Builds the same JSON anyone could write, and puts it through the same checks.
    static func json(_ arguments: [String], terminal: Terminal, now: Date = .now) throws -> (source: String, name: String, data: Data) {
        let (name, options) = try parse(arguments, allowed: ["from", "title", "subtitle", "icon", "color", "state", "progress", "number",
                                                             "caption", "link", "terminal", "minutes"])
        let source = try source(options)
        var json: [String: Any] = ["lanyard": 1], actions: [[String: Any]] = [], body: [String: Any]?
        for (key, value) in options {
            switch key {
            case "title", "subtitle", "icon", "color", "state": json[key] = value
            case "progress":
                guard let number = Double(value), number.isFinite else { throw BadgeProblem("BAD_VALUE", "Progress goes from 0 to 1.", field: "body.value") }
                body = ["type": "progress", "value": number]
            case "number": body = ["type": "number", "value": value, "caption": options.last { $0.0 == "caption" }?.1 ?? ""]
            case "link":
                guard let split = value.firstIndex(of: "=") else { throw BadgeProblem("BAD_LINK", "Write links as LABEL=URL.", field: "actions") }
                actions.append(["type": "link", "label": String(value[..<split]), "url": String(value[value.index(after: split)...])])
            case "terminal":
                actions.append(["type": "terminal", "label": value])
                json["terminal"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(terminal))
            case "minutes":
                guard let minutes = Double(value), minutes > 0, minutes <= 1440 else { throw BadgeProblem("BAD_VALUE", "Minutes go from 1 to 1440.", field: "expires") }
                json["expires"] = now.addingTimeInterval(minutes * 60).formatted(.iso8601)
            default: break
            }
        }
        if let body { json["body"] = body }
        if !actions.isEmpty { json["actions"] = actions }
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        _ = try BadgeReader.read(data, source: source, name: name, written: now, strict: true)
        return (source, name, data)
    }

    private static func set(_ arguments: [String]) throws {
        let badge = try json(arguments, terminal: .current())
        let file = BadgeFolder.file(badge.source, badge.name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try badge.data.write(to: file, options: .atomic)
    }
}
