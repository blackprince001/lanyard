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

    enum Access { case allowed, notAsked, refused }

    /// Whether macOS lets us control this app. With `asking`, it shows its prompt if you haven't answered yet,
    /// and waits, so call that off the main thread.
    func access(asking: Bool) -> Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: rawValue)
        switch Int(AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, asking)) {
        case Int(noErr): return .allowed
        case errAEEventNotPermitted: return .refused
        default: return .notAsked
        }
    }

    var mayAsk: Bool { access(asking: false) == .allowed }

    /// Asks the app what's on. The first time, macOS asks you for permission.
    func current() -> (track: Track, playhead: Playhead?)? {
        let script = """
        tell application id "\(rawValue)"
            if player state is stopped then return ""
            set song to current track
            return (player state as text) & linefeed & (name of song) & linefeed & (artist of song) & linefeed & (album of song) & linefeed & (player position as text) & linefeed & (duration of song as text)\(self == .spotify ? " & linefeed & (id of song)" : "")
        end tell
        """
        guard isRunning, let result = Processes.output("/usr/bin/osascript", ["-e", script]), result.status == 0 else { return nil }
        let lines = String(decoding: result.data, as: UTF8.self).components(separatedBy: "\n")
        guard lines.count >= 6 else { return nil }
        // Numbers come with a decimal comma in some languages.
        func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let playing = lines[0] == "playing", length = number(lines[5]) / (self == .spotify ? 1000 : 1)
        let track = Track(title: lines[1], artist: lines[2], album: lines[3], player: self, playing: playing,
                          link: self == .spotify && lines.count > 6 ? lines[6] : nil)
        return (track, length > 0 ? Playhead(position: number(lines[4]), duration: length, playing: playing, at: .now) : nil)
    }

    func seek(to seconds: TimeInterval) -> Bool {
        isRunning && Processes.output("/usr/bin/osascript", ["-e", "tell application id \"\(rawValue)\" to set player position to \(Int(seconds))"])?.status == 0
    }

    /// False when macOS or the app said no.
    func send(_ command: Command) -> Bool {
        isRunning && Processes.output("/usr/bin/osascript", ["-e", "tell application id \"\(rawValue)\" to \(command.rawValue)"])?.status == 0
    }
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
