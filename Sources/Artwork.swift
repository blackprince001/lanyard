import AppKit

/// Finds a song's cover. Spotify's comes from its public lookup, which needs no account or permission.
/// Apple Music's comes from the app itself, once you've allowed that.
enum Artwork {
    static func find(for track: Track) async -> NSImage? {
        switch track.player {
        case .spotify: await spotify(track.link)
        case .music: await Task.detached { fromMusic() }.value
        }
    }

    static func isSpotifyTrack(_ link: String) -> Bool {
        link.range(of: "^spotify:track:[A-Za-z0-9]{22}$", options: .regularExpression) != nil
    }

    static func isSpotifyImage(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com")
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 8
        return URLSession(configuration: settings)
    }()

    private struct Lookup: Decodable { var thumbnail_url: URL }

    private static func spotify(_ link: String?) async -> NSImage? {
        guard let link, isSpotifyTrack(link), let url = URL(string: "https://open.spotify.com/oembed?url=\(link)"),
              let (found, _) = try? await session.data(from: url),
              let image = try? JSONDecoder().decode(Lookup.self, from: found).thumbnail_url, isSpotifyImage(image),
              let (data, _) = try? await session.data(from: image), data.count < 5_000_000
        else { return nil }
        return NSImage(data: data)
    }

    private static func fromMusic() -> NSImage? {
        let script = "tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track"
        guard Player.music.isRunning, Player.music.mayAsk,
              let result = Processes.output("/usr/bin/osascript", ["-e", script]), result.status == 0 else { return nil }
        return image(fromScript: String(decoding: result.data, as: UTF8.self))
    }

    /// AppleScript prints raw data as «data tdtaFFD8...»: a four letter type, then hex.
    static func image(fromScript text: String) -> NSImage? {
        guard let start = text.range(of: "«data "), let end = text.range(of: "»") , start.upperBound < end.lowerBound else { return nil }
        let hex = Array(text[start.upperBound..<end.lowerBound].dropFirst(4).utf8)
        var data = Data(capacity: hex.count / 2)
        for i in stride(from: 0, to: hex.count - 1, by: 2) {
            guard let byte = UInt8(String(decoding: hex[i...i + 1], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        return NSImage(data: data)
    }
}
