import Foundation

/// Where a job or agent was started, so a click can take you back there.
struct Terminal: Codable, Equatable {
    var bundleID: String?
    var program: String?
    var rexBlock: String?
    var rexServer: String?

    static func current(_ env: [String: String] = ProcessInfo.processInfo.environment) -> Terminal {
        Terminal(bundleID: env["__CFBundleIdentifier"], program: env["TERM_PROGRAM"],
                 rexBlock: env["REX_BLOCK"], rexServer: env["REX_SERVER"])
    }
}

struct AgentSession: Codable, Identifiable, Equatable {
    enum State: String, Codable { case working, waiting, done }
    var id: String
    var project: String
    var state: State
    var message: String?
    var pid: Int32
    var terminal: Terminal
    var updated: Date
    /// The agent's name, such as Codex.
    var agent: String?
    /// What the session is about: its own title, or how your first message starts.
    var title: String?
    /// The step it's on, such as "Editing Views.swift".
    var doing: String?
    /// When you last gave it something to do.
    var started: Date?
}

struct Job: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var project: String
    var pid: Int32
    var terminal: Terminal
    var started: Date
    var ended: Date?
    var exitCode: Int32?

    var running: Bool { ended == nil }
    var passed: Bool { exitCode == 0 }
}

struct Meeting: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var link: URL?
}

struct LocalServer: Identifiable, Equatable {
    var pid: Int32
    var port: Int
    var command: String
    var project: String
    /// When the process started. Checked again before stopping it, in case the pid was reused.
    var born: UInt64
    var isContainer: Bool

    var id: String { "\(pid):\(port)" }
    var isDatabase: Bool { [3306, 5432, 5433, 6379, 6380, 27017].contains(port) }
}

enum Format {
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s / 60 % 60)m"
    }

    /// For times that don't need the seconds.
    static func rough(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds)) / 60
        if minutes < 1 { return "under a minute" }
        return minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes / 1440)d"
    }

    static func minutes(until date: Date, now: Date = .now) -> Int {
        max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    }
}
