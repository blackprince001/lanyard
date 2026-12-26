import AppKit

struct Track: Equatable {
    var title: String
    var artist: String
    var album: String
    var player: Player
    var playing: Bool
    /// Spotify's own id for the song, used to find its cover.
    var link: String? = nil

    func isSameSong(as other: Track?) -> Bool {
        other.map { $0.player == player && $0.title == title && $0.artist == artist && $0.album == album } ?? false
    }
}

enum Player: String, CaseIterable {
    case spotify = "com.spotify.client", music = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Music" }
    var announcement: Notification.Name {
        .init(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }

    enum Command: String { case back = "previous track", toggle = "playpause", next = "next track" }

    enum Access: String { case allowed, notAsked, refused }

    /// What macOS said the last time we controlled this app. There's a system call that checks without trying,
    /// but Spotify can leave it waiting forever, so this remembers instead.
    private(set) var access: Access {
        get { UserDefaults.standard.string(forKey: "access-\(rawValue)").flatMap(Access.init) ?? .notAsked }
        nonmutating set { UserDefaults.standard.set(newValue.rawValue, forKey: "access-\(rawValue)") }
    }

    /// Runs AppleScript inside the app and returns what it printed, or nil if macOS or the app said no.
    /// The first time, macOS shows its prompt and this waits for your answer, so call it off the main thread.
    func run(_ script: String) -> String? {
        guard isRunning, let result = Processes.output("/usr/bin/osascript", ["-e", wrapped(script)]), result.status == 0 else { return nil }
        let text = String(decoding: result.data, as: UTF8.self), error = Self.error(in: text)
        if error == nil { access = .allowed } else if error == errAEEventNotPermitted { access = .refused }
        return error == nil ? text : nil
    }

    func wrapped(_ script: String) -> String {
        """
        try
            with timeout of \(access == .allowed ? 5 : 60) seconds
                tell application id "\(rawValue)"
                    \(script)
                end tell
            end timeout
        on error number n
            return "lanyard-error " & n
        end try
        """
    }

    static func error(in text: String) -> Int? {
        guard text.hasPrefix("lanyard-error ") else { return nil }
        return Int(text.dropFirst(14).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    func ask() -> Bool { run("return player state as text") != nil }

    /// Asks the app what's on. The first time, macOS asks you for permission.
    func current() -> (track: Track, playhead: Playhead?)? {
        // "song" is a word Music keeps for itself, so the variable can't be called that.
        let script = """
        if player state is stopped then return ""
        set theTrack to current track
        return (player state as text) & linefeed & (name of theTrack) & linefeed & (artist of theTrack) & linefeed & (album of theTrack) & linefeed & (player position as text) & linefeed & (duration of theTrack as text)\(self == .spotify ? " & linefeed & (id of theTrack)" : "")
        """
        guard let lines = run(script)?.components(separatedBy: "\n") else { return nil }
        guard lines.count >= 6 else { return nil }
        // Numbers come with a decimal comma in some languages.
        func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let playing = lines[0] == "playing", length = number(lines[5]) / (self == .spotify ? 1000 : 1)
        let track = Track(title: lines[1], artist: lines[2], album: lines[3], player: self, playing: playing,
                          link: self == .spotify && lines.count > 6 ? lines[6] : nil)
        return (track, length > 0 ? Playhead(position: number(lines[4]), duration: length, playing: playing, at: .now) : nil)
    }

    func seek(to seconds: TimeInterval) -> Bool { run("set player position to \(Int(seconds))") != nil }

    /// False when macOS or the app said no.
    func send(_ command: Command) -> Bool { run(command.rawValue) != nil }
}

/// Spotify and Music announce every change on this Mac, so there's nothing to poll and no permission to ask for.
enum MusicSource {
    static func watch(_ heard: @escaping @MainActor (Player, [AnyHashable: Any]) -> Void) {
        for player in Player.allCases {
            DistributedNotificationCenter.default().addObserver(forName: player.announcement, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { heard(player, note.userInfo ?? [:]) }
            }
        }
    }

    /// A player that pauses or stops doesn't push out one that's still playing.
    static func update(_ current: Track?, from player: Player, _ info: [AnyHashable: Any]) -> Track? {
        let state = (info["Player State"] as? String)?.lowercased()
        if state != "playing", let current, current.player != player, current.playing { return current }
        guard state == "playing" || state == "paused", let title = info["Name"] as? String, !title.isEmpty else {
            return current?.player == player ? nil : current
        }
        return Track(title: title, artist: info["Artist"] as? String ?? "", album: info["Album"] as? String ?? "",
                     player: player, playing: state == "playing", link: info["Track ID"] as? String)
    }
}
