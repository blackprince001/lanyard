import XCTest
@testable import Lanyard

final class LanyardTests: XCTestCase {
    func testReadsListenersOnceEach() {
        let found = ServerScan.parse("p57\ncnode\nf41\nn*:8081\nf42\nn[::1]:8081\np60\ncpython3\nf3\nn127.0.0.1:8000\n")
        XCTAssertEqual(found, [.init(pid: 57, command: "node", port: 8081), .init(pid: 60, command: "python3", port: 8000)])
    }

    func testListsDevServersButNotApps() {
        func yours(_ path: String, _ port: Int = 3000) -> Bool { ServerScan.isYours(path: path, port: port, home: "/Users/me") }
        XCTAssertTrue(yours("/opt/homebrew/bin/node"))
        XCTAssertTrue(yours("/opt/homebrew/Frameworks/Python.app/Contents/MacOS/Python"))
        XCTAssertTrue(yours("/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper", 5433))
        XCTAssertFalse(yours("/Applications/Spotify.app/Contents/MacOS/Spotify"))
        XCTAssertFalse(yours("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", 5000))
        XCTAssertFalse(yours("/opt/homebrew/bin/node", 60123))
    }

    func testJobNamesLeaveOutArgumentsThatCouldBeSecret() {
        XCTAssertEqual(CLI.jobName(["/usr/bin/cargo", "build", "--release"]), "cargo build")
        XCTAssertEqual(CLI.jobName(["curl", "https://me:pw@example.com"]), "curl")
        XCTAssertEqual(CLI.jobName(["mysql", "-psecret"]), "mysql")
    }

    func testAgentStates() {
        func next(_ name: String, _ extra: [String: Any] = [:], from: AgentSession.State? = .working) -> AgentSession.State? {
            AgentHook.state(for: extra.merging(["hook_event_name": name]) { a, _ in a }, current: from)
        }
        XCTAssertEqual(next("UserPromptSubmit", from: .done), .working)
        XCTAssertEqual(next("Notification", ["notification_type": "permission_prompt"]), .waiting)
        XCTAssertEqual(next("PostToolUse", from: .waiting), .working)
        XCTAssertNil(next("PostToolUse"))
        XCTAssertEqual(next("Stop"), .done)
        XCTAssertEqual(next("Stop", ["background_tasks": [["status": "running"]]]), .working)
        XCTAssertNil(next("Notification", ["notification_type": "auth_success"]))
    }

    private func after(_ event: [String: Any], _ old: AgentSession?, at time: Double = 0) -> AgentSession? {
        AgentHook.session(for: event.merging(["cwd": "/me/shop"]) { a, _ in a }, id: "a", old: old, kind: .claude, pid: 1, terminal: Terminal(),
                          now: Date(timeIntervalSince1970: time))
    }

    func testAgentsSayWhatTheyAreDoing() throws {
        let asked = try XCTUnwrap(after(["hook_event_name": "UserPromptSubmit", "prompt": "\n## Fix the **invites**\nthanks"], nil, at: 10))
        XCTAssertEqual(asked.title, "Fix the invites")
        XCTAssertEqual(asked.started, Date(timeIntervalSince1970: 10))
        let edit: [String: Any] = ["hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": ["file_path": "/me/shop/Mail.swift"]]
        let editing = try XCTUnwrap(after(edit, asked, at: 20))
        XCTAssertEqual(editing.status, "Editing Mail.swift")
        XCTAssertEqual(editing.started, asked.started, "a step doesn't restart the clock")
        XCTAssertNil(after(edit, editing, at: 30), "nothing new, nothing written")
        XCTAssertNil(after(["hook_event_name": "PreToolUse", "agent_id": "x", "tool_name": "Read"], editing), "subagents stay quiet")

        let waiting = try XCTUnwrap(after(["hook_event_name": "Notification", "notification_type": "permission_prompt", "message": "May I?"], editing))
        XCTAssertEqual(waiting.status, "May I?")
        let other = after(["hook_event_name": "PreToolUse", "tool_name": "Grep"], waiting)
        XCTAssertEqual(other?.state, .waiting, "another tool starting doesn't answer it")
        XCTAssertEqual(other?.message, "May I?")

        let done = try XCTUnwrap(after(["hook_event_name": "Stop", "last_assistant_message": "All `tests` pass.\nMore"], editing, at: 40))
        XCTAssertEqual(done.status, "All tests pass.")
        XCTAssertEqual(done.details(Date(timeIntervalSince1970: 160)), "shop, Claude Code, finished 2m ago")
        XCTAssertNil(after(["hook_event_name": "Notification", "notification_type": "idle_prompt"], done), "the ending stays")
    }

    func testStepsLeaveOutArgumentsThatCouldBeSecret() {
        func step(_ command: String) -> String? { AgentStep.describe(["tool_name": "Bash", "tool_input": ["command": command]]) }
        XCTAssertEqual(step("cargo build --release"), "Running cargo build")
        XCTAssertEqual(step("KEY=secret deploy"), "Running a command")
        XCTAssertEqual(step("curl https://me:pw@example.com"), "Running curl")
        XCTAssertEqual(AgentStep.describe(["tool_name": "mcp__google_docs__read"]), "Using google docs")
    }

    func testReadsClaudesTitle() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let ai = #"{"type":"ai-title","aiTitle":"Old"}"# + "\n" + #"{"type":"ai-title","aiTitle":"New"}"# + "\n"
        try Data(ai.utf8).write(to: file)
        XCTAssertEqual(AgentStep.title(file.path), "New")
        try Data((#"{"type":"custom-title","customTitle":"Mine"}"# + "\n" + ai).utf8).write(to: file)
        XCTAssertEqual(AgentStep.title(file.path), "Mine")
    }

    func testOnlyJoinsKnownMeetingServices() {
        XCTAssertEqual(MeetingLink.find(in: [nil, "Room 2", "Join: https://us02web.zoom.us/j/123"])?.host(), "us02web.zoom.us")
        XCTAssertNil(MeetingLink.find(in: ["https://zoom.us.evil.com/j/1", "http://zoom.us/j/1"]))
    }

    func testMusicFollowsWhicheverPlayerIsOn() {
        func info(_ state: String, _ name: String) -> [AnyHashable: Any] { ["Player State": state, "Name": name, "Artist": "A", "Album": "B"] }
        let playing = MusicSource.update(nil, from: .spotify, info("Playing", "One"))
        XCTAssertEqual(playing?.title, "One")
        XCTAssertEqual(MusicSource.update(playing, from: .music, info("Paused", "Two")), playing)
        XCTAssertEqual(MusicSource.update(playing, from: .music, info("Playing", "Two"))?.player, .music)
        XCTAssertEqual(MusicSource.update(playing, from: .spotify, info("Paused", "One"))?.playing, false)
        XCTAssertNil(MusicSource.update(playing, from: .spotify, ["Player State": "Stopped"]))
    }

    func testPlayheadKeepsCountBetweenAnnouncements() {
        let start = Date(timeIntervalSince1970: 1000), later = start.addingTimeInterval(30)
        let spotify = Playhead.update(nil, sameSong: false, playing: true, ["Duration": 200_000, "Playback Position": 12.5], date: start)!
        XCTAssertEqual(spotify.now(later), 42.5)
        XCTAssertEqual(spotify.now(start.addingTimeInterval(999)), 200, "never past the end")

        let music = Playhead.update(nil, sameSong: false, playing: true, ["Total Time": 180_000], date: start)!
        let paused = Playhead.update(music, sameSong: true, playing: false, ["Total Time": 180_000], date: later)!
        XCTAssertEqual(paused.now(later.addingTimeInterval(60)), 30, "stays put while paused")
        XCTAssertEqual(Playhead.update(paused, sameSong: false, playing: true, ["Total Time": 90_000], date: later)?.position, 0)
        XCTAssertNil(Playhead.update(nil, sameSong: false, playing: true, [:]))
    }

    func testPlayerScriptsReportErrorsInsteadOfHanging() throws {
        XCTAssertEqual(Player.error(in: "lanyard-error -1743\n"), Int(errAEEventNotPermitted))
        XCTAssertNil(Player.error(in: "playing\nOne\n"))
        for script in ["next track", "previous track", "playpause", "set player position to 5"] {
            XCTAssertTrue(Player.spotify.wrapped(script).contains("with timeout of"), script)
        }
    }

    func testArtOnlyComesFromSpotify() {
        XCTAssertTrue(Artwork.isSpotifyTrack("spotify:track:4uLU6hMCjMI75M1A2tKUQC"))
        XCTAssertFalse(Artwork.isSpotifyTrack("spotify:track:4uLU6hMCjMI75M1A2tKUQC&x=1"))
        XCTAssertTrue(Artwork.isSpotifyImage(URL(string: "https://i.scdn.co/image/a")!))
        XCTAssertFalse(Artwork.isSpotifyImage(URL(string: "https://scdn.co.evil.com/a")!))
    }

    func testCoverColorsStayReadable() throws {
        func cover(_ left: NSColor, _ right: NSColor) -> NSImage {
            NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
                left.setFill(); rect.fill()
                right.setFill(); NSRect(x: 50, y: 0, width: 50, height: 100).fill()
                return true
            }
        }
        func pixels(_ cover: NSImage) throws -> [SIMD3<Double>] {
            let wash = try XCTUnwrap(CoverColors.wash(cover)), data = try XCTUnwrap(wash.dataProvider?.data as Data?)
            return stride(from: 0, to: data.count, by: 4).map {
                SIMD3(CoverColors.linear(data[$0]), CoverColors.linear(data[$0 + 1]), CoverColors.linear(data[$0 + 2]))
            }
        }
        for pair in [(NSColor.white, NSColor.white), (.black, .black), (.white, .black), (.yellow, .blue)] {
            for color in try pixels(cover(pair.0, pair.1)) {
                let light = CoverColors.brightness(color)
                XCTAssertGreaterThanOrEqual(1.05 / (light + 0.05), 4.5, "white text on \(pair)")
                XCTAssertGreaterThan(light, 0.04, "still visible on a dark panel")
            }
        }
        let row = try pixels(cover(.red, .blue)).prefix(32)
        XCTAssertGreaterThan(row.first!.x, row.first!.z, "red stays on the left")
        XCTAssertGreaterThan(row.last!.z, row.last!.x, "blue stays on the right")
    }

    private func read(_ json: String, strict: Bool = false, written: Date = .now) throws -> CustomBadge {
        try BadgeReader.read(Data(json.utf8), source: "fly", name: "deploy", written: written, strict: strict)
    }

    func testReadsABadge() throws {
        let badge = try read(#"{"lanyard":1,"title":"Deploying","color":"blue","state":"needs-you","body":{"type":"progress","value":0.6},"actions":[{"type":"link","label":"Logs","url":"https://fly.io/x"}]}"#)
        XCTAssertEqual(badge.id, "fly/deploy")
        XCTAssertEqual(badge.progress, 0.6)
        XCTAssertEqual(badge.state, .needsYou)
        XCTAssertEqual(badge.actions, [.link(label: "Logs", url: URL(string: "https://fly.io/x")!)])
    }

    func testNewerBadgesStillShowButCheckCatchesTypos() throws {
        let json = #"{"lanyard":1,"title":"Hi","color":"bleu","state":"x","body":{"type":"map"},"actions":[{"type":"answer"}],"later":true}"#
        let badge = try read(json)
        XCTAssertEqual(badge.body, .text)
        XCTAssertEqual(badge.actions, [])
        XCTAssertThrowsError(try read(json, strict: true)) { XCTAssertEqual(($0 as? BadgeProblem)?.field, "color") }
    }

    func testRefusesBadBadges() {
        func code(_ json: String) -> String? {
            do { _ = try read(json); return nil } catch { return (error as? BadgeProblem)?.code }
        }
        XCTAssertEqual(code("nope"), "BAD_JSON")
        XCTAssertEqual(code(#"{"lanyard":2,"title":"Hi"}"#), "UNSUPPORTED_VERSION")
        XCTAssertEqual(code(#"{"lanyard":1}"#), "MISSING_FIELD")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"\#(String(repeating: "a", count: 25))"}"#), "TOO_LONG")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"Hi","body":{"type":"progress","value":7}}"#), "BAD_VALUE")
        XCTAssertFalse(BadgeReader.isName("../x"))
    }

    func testBadgeLinksAndTextCantMislead() {
        for bad in ["http://fly.io", "file:///etc/passwd", "javascript:alert(1)", "https://fly.io@evil.com", "ssh://host"] {
            XCTAssertNil(BadgeReader.link(bad), bad)
        }
        XCTAssertNotNil(BadgeReader.link("http://localhost:3000"))
        XCTAssertEqual(BadgeReader.clean("one\ntwo\u{202E}three"), "one twothree")
    }

    func testBadgesNeverOutstayADay() throws {
        let written = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(try read(#"{"lanyard":1,"title":"Hi"}"#, written: written).expires, written.addingTimeInterval(3600))
        XCTAssertEqual(try read(#"{"lanyard":1,"title":"Hi","expires":"2099-01-01T00:00:00Z"}"#, written: written).expires, written.addingTimeInterval(86_400))
    }

    func testCommandWritesWhatTheAppReads() throws {
        let made = try BadgeCommand.json(["deploy", "--from", "fly", "--title", "Deploying", "--progress", "0.6", "--link", "Logs=https://fly.io/?a=b"], terminal: Terminal())
        let badge = try BadgeReader.read(made.data, source: made.source, name: made.name, written: .now)
        XCTAssertEqual(badge.actions, [.link(label: "Logs", url: URL(string: "https://fly.io/?a=b")!)])
        XCTAssertThrowsError(try BadgeCommand.json(["deploy", "--title", "x"], terminal: Terminal()))
        XCTAssertThrowsError(try BadgeCommand.json(["deploy", "--from", "fly", "--titel", "x"], terminal: Terminal()))
    }

    @MainActor func testNothingShowsUntilYouAllowIt() {
        let model = AppModel(), saved = model.sources
        defer { model.sources = saved }
        model.sources = ["muted-one": .muted, "blocked-one": .blocked]
        func badge(_ source: String) -> CustomBadge { CustomBadge(source: source, name: "a", title: "Hi", state: .needsYou, expires: .distantFuture) }
        model.apply([badge("muted-one"), badge("blocked-one"), badge("new-one")])
        XCTAssertEqual(model.customs.map(\.source), ["muted-one"])
        XCTAssertEqual(model.requests, ["new-one"])
        XCTAssertNil(model.wing, "muted badges don't sit beside the notch")
    }

    func testCompactLayoutShowsOrCountsEveryBadge() {
        for total in 0...40 { for urgent in 0...total {
            let plan = ExtraLayout.compactPlan(urgent: urgent, total: total)
            let left = total - plan.cards - plan.chips
            XCTAssertGreaterThanOrEqual(left, 0)
            XCTAssertNotEqual(left, 1, "a More button should never hide just one")
        } }
    }

    @MainActor func testCompanionLooksAtThePointer() {
        let home = CGPoint(x: 800, y: 1000)
        XCTAssertEqual(AppModel.gaze(from: home, to: home), .zero)
        XCTAssertEqual(AppModel.gaze(from: home, to: CGPoint(x: 0, y: 0)), CGSize(width: -1, height: 1)) // Down and to the left.
    }

    @MainActor func testCompanionShowsWhatIsGoingOn() {
        let model = AppModel()
        XCTAssertEqual(model.mood, .calm)
        func agent(_ state: AgentSession.State) -> AgentSession {
            AgentSession(id: "a", project: "shop", state: state, pid: 1, terminal: Terminal(), updated: .now)
        }
        model.agents = [agent(.working)]
        XCTAssertEqual(model.mood, .working)
        model.agents = [agent(.waiting)]
        XCTAssertEqual(model.mood, .needsYou)
        model.mode = .alert
        model.alert = Alert(badge: .agents, title: "", subtitle: "", mood: .happy)
        XCTAssertEqual(model.mood, .happy)
    }

    func testStateFilesRejectPaths() {
        XCTAssertNil(StateFolder.file("../../x", in: StateFolder.jobs))
        XCTAssertNotNil(StateFolder.file("ses_4f2", in: StateFolder.agents), "OpenCode's ids")
        XCTAssertNotNil(StateFolder.file(UUID().uuidString, in: StateFolder.jobs))
    }

    func testConnectingKeepsOtherHooksAndUndoes() throws {
        for kind in [AgentKind.claude, .codex] { try checkHooks(kind) }
    }

    private func checkHooks(_ kind: AgentKind) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        let original = #"{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"theirs"}]}]},"a":1}"#
        try Data(original.utf8).write(to: file)
        func json() throws -> NSDictionary { try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! NSDictionary }
        let before = try json()

        try AgentSetup.change(kind, connect: true, binary: "/Apps/It's here/Lanyard", file: file)
        try AgentSetup.change(kind, connect: true, binary: "/Apps/It's here/Lanyard", file: file)
        XCTAssertTrue(AgentSetup.isConnected(file))
        XCTAssertFalse(AgentSetup.isBehind(kind, file))
        var older = try json() as! [String: Any], hooks = older["hooks"] as! [String: Any]
        hooks["PreToolUse"] = nil
        older["hooks"] = hooks
        let copy = folder.appendingPathComponent("older.json")
        try JSONSerialization.data(withJSONObject: older).write(to: copy)
        XCTAssertTrue(AgentSetup.isBehind(kind, copy))
        let stop = (try json()["hooks"] as! [String: [Any]])["Stop"]!
        XCTAssertEqual(stop.count, 2, "theirs and ours, with no duplicate")

        try AgentSetup.change(kind, connect: false, binary: "", file: file)
        XCTAssertEqual(try json(), before)
    }

    func testOpenCodePluginOnlyTouchesItsOwnFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/lanyard.js")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try AgentSetup.change(.opencode, connect: true, binary: "/Apps/It's here/Lanyard", file: file)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains(#"spawn("/Apps/It's here/Lanyard", ["--lanyard-agent-hook", "opencode"]"#))
        try AgentSetup.change(.opencode, connect: false, binary: "", file: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        try Data("theirs".utf8).write(to: file)
        XCTAssertThrowsError(try AgentSetup.change(.opencode, connect: true, binary: "/x", file: file))
        XCTAssertThrowsError(try AgentSetup.change(.opencode, connect: false, binary: "", file: file))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "theirs")
    }

    func testCodexEvents() {
        func state(_ name: String) -> AgentSession.State? { AgentHook.state(for: ["hook_event_name": name], current: .working) }
        XCTAssertEqual(state("PermissionRequest"), .waiting)
        XCTAssertEqual(state("Interrupt"), .done)
        XCTAssertEqual(AgentHook.state(for: ["hook_event_name": "PostToolUse"], current: .waiting), .working)
    }
}
