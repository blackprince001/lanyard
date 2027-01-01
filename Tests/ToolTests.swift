import SwiftUI
import XCTest
@testable import Lanyard

/// Real files, real processes and the real guard, in a folder of their own. Run with --parallel, since some wait out the 5 seconds.
@MainActor
final class ToolTests: XCTestCase {
    private var folder: URL!, defaults: UserDefaults!, suite = "", box: ToolBox!, alerts: [Lanyard.Alert] = []
    private var oldRoot: URL!

    override func setUp() async throws {
        oldRoot = StateFolder.root
        folder = URL(fileURLWithPath: "/tmp/lanyard-test-\(UUID().uuidString)")
        StateFolder.root = folder.appendingPathComponent("state")
        StateFolder.prepare()
        suite = "lanyard-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        box = makeBox()
        box.post = { [weak self] in self?.alerts.append($0) }
    }

    override func tearDown() async throws {
        box = nil // Lets go of every command.
        ToolRecord.sweep()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        StateFolder.root = oldRoot
    }

    private func makeBox() -> ToolBox {
        ToolBox(defaults: defaults, binary: Bundle(for: ToolTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Lanyard").path)
    }

    private func until(_ what: String, within seconds: Double = 15, _ done: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(seconds)
        while !done() {
            guard Date.now < end else { return XCTFail("never happened: \(what). \(box?.problems ?? [:])") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// `$1` in the script is a file it can leave notes in.
    private var note: URL { folder.appendingPathComponent("note") }
    private var script: URL { folder.appendingPathComponent("tool.sh") }
    private func noted() -> [String] { ((try? String(contentsOf: note, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    private func write(_ body: String) throws { try Data("#!/bin/sh\n\(body)\n".utf8).write(to: script) }

    private func add(_ run: [String], title: String = "Test") throws {
        try JSONSerialization.data(withJSONObject: ["lanyard": 1, "title": title, "switch": ["run": run]]).write(to: ToolFolder.file("test"), options: .atomic)
    }

    /// Adds the script as a tool, allows it and turns it on.
    private func turnOn(_ body: String) async throws -> Int32 {
        try write(body)
        try add(["/bin/sh", script.path, note.path])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        box.allow(box.tool("test")!)
        box.press("test")
        try await until("starts") { ToolRecord.isRunning("test") }
        return StateFolder.read(ToolRecord.self, id: "test", in: ToolRecord.folder)!.pid
    }

    private func isOn() -> Bool { if case .on = box.state("test") { true } else { false } }
    private let waits = "while :; do sleep 0.05; done"

    // MARK: Reading

    private func code(_ json: String, id: String = "a") -> String? {
        do { _ = try ToolReader.read(Data(json.utf8), id: id); return nil } catch { return (error as? BadgeProblem)?.code }
    }

    func testReadsTheExampleInTheDocs() throws {
        let tool = try ToolReader.read(Data(#"{"lanyard":1,"title":"Awake","subtitle":"Keeps this Mac and its screen awake","icon":"cup.and.saucer.fill","color":"teal","switch":{"run":["/usr/bin/caffeinate","-d","-i"]}}"#.utf8), id: "awake")
        XCTAssertEqual(tool.run, ["/usr/bin/caffeinate", "-d", "-i"])
        XCTAssertEqual(tool.kind, .switch)
        XCTAssertEqual(tool.tint, .teal)
    }

    func testRefusesAnythingItDoesNotFullyUnderstand() {
        func run(_ parts: String) -> String { #"{"lanyard":1,"title":"A","switch":{"run":\#(parts)}}"# }
        XCTAssertNil(code(run(#"["/bin/sleep","1"]"#)))
        XCTAssertEqual(code(run(#"["sleep","1"]"#)), "BAD_PROGRAM", "a bare name could find a different program")
        XCTAssertEqual(code(run(#"["~/x"]"#)), "BAD_PROGRAM")
        XCTAssertEqual(code(run("[]")), "MISSING_FIELD")
        XCTAssertEqual(code(run(#""/bin/sleep 1""#)), "MISSING_FIELD")
        XCTAssertEqual(code(run(#"["/bin/sleep",1]"#)), "MISSING_FIELD")
        for hidden in [#"\n"#, #"\u0000"#, #"\u202e"#, #"\u200b"#, #"\u00a0"#, #"\u3164"#] {
            XCTAssertEqual(code(run(#"["/bin/sleep","1\#(hidden)2"]"#)), "HIDDEN_TEXT", hidden)
        }
        XCTAssertEqual(code(run("[\"/bin/echo\",\"\(String(repeating: "a", count: 400))\"]")), "TOO_LONG")
        XCTAssertEqual(code(run("[\"/bin/echo\",\"\(String(repeating: "'", count: 150))\"]")), "TOO_LONG", "quotes take room on screen")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"A","switch":{"run":["/bin/sleep"],"confirm":true}}"#), "UNKNOWN_FIELD")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"A","shell":"x","switch":{"run":["/bin/sleep"]}}"#), "UNKNOWN_FIELD")
        XCTAssertEqual(code(run(#"["/bin/sleep"]"#), id: "../a"), "BAD_ID")
    }

    func testCommandShowsWhereEachPartEnds() {
        XCTAssertEqual(Tool(id: "a", title: "A", run: ["/bin/echo", "a b", "it's", ""]).command, #"/bin/echo 'a b' 'it'\''s' ''"#)
    }

    func testRefusesProgramsItCouldNotRunOrStop() {
        XCTAssertNil(ToolFiles.problem("/bin/sleep"))
        XCTAssertNotNil(ToolFiles.problem("/bin/nothing-here"))
        XCTAssertNotNil(ToolFiles.problem("/bin"))
        XCTAssertNotNil(ToolFiles.problem("/etc/hosts"))
        XCTAssertNotNil(ToolFiles.problem("/usr/bin/sudo"), "runs as root")
    }

    func testSealChangesWithAnyFileTheCommandNames() throws {
        try write("one")
        let runs = [["/bin/sh", script.path], ["/bin/echo", "--config=\(script.path)"], [script.path]]
        let before = runs.map { ToolFiles.seal($0) }
        XCTAssertEqual(before, runs.map { ToolFiles.seal($0) }, "nothing changed")
        try write("two")
        for (run, old) in zip(runs, before) { XCTAssertNotEqual(ToolFiles.seal(run), old, "\(run)") }
        XCTAssertNotEqual(ToolFiles.seal(["/bin/sh", "tool.sh"], home: folder.path), ToolFiles.seal(["/bin/sh", "tool.sh"], home: "/"), "relative to home")
    }

    // MARK: Allowing

    func testNothingRunsUntilAllowed() async throws {
        try write("echo ran >> \"$1\"; \(waits)")
        try add(["/bin/sh", script.path, note.path])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        box.press("test")
        try await until("refuses") { box.state("test") == .off }
        XCTAssertEqual(noted(), [])
        XCTAssertFalse(ToolRecord.isRunning("test"))
    }

    func testAChangedScriptHasToAskAgain() async throws {
        try write("echo old >> \"$1\"")
        try add(["/bin/sh", script.path, note.path])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        let shown = box.tool("test")!
        try write("echo new >> \"$1\"")
        box.allow(shown) // Allowed as it was on screen, a moment too late.
        var reviewed: [String] = []
        box.review = { reviewed.append($0) }
        box.press("test")
        try await until("refuses") { box.state("test") == .off }
        XCTAssertEqual(noted(), [])
        XCTAssertEqual(reviewed, ["test"])
        XCTAssertFalse(box.isAllowed(box.tool("test")!))
    }

    func testRemembersWhatYouAllowed() async throws {
        try add(["/bin/sleep", "60"])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        box.allow(box.tool("test")!)
        XCTAssertTrue(makeBox().isAllowed(box.tool("test")!))
        try add(["/bin/sleep", "61"])
        box.load()
        try await until("reloads") { box.tool("test")?.run.last == "61" }
        XCTAssertFalse(box.isAllowed(box.tool("test")!))
    }

    func testBrokenFilesSayWhyAndCannotRun() async throws {
        try Data("{".utf8).write(to: ToolFolder.file("test"))
        box.load()
        try await until("loads") { box.tool("test") != nil }
        XCTAssertEqual(box.tool("test")?.broken, "This isn't a JSON object.")
        box.allow(box.tool("test")!)
        XCTAssertFalse(box.isAllowed(box.tool("test")!))
    }

    func testOnlyNewToolsDropDown() async throws {
        try add(["/bin/sleep", "60"])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        XCTAssertEqual(alerts, [], "it was there when Lanyard opened")
        try FileManager.default.copyItem(at: ToolFolder.file("test"), to: ToolFolder.file("other"))
        box.load()
        try await until("drops") { !alerts.isEmpty }
        XCTAssertEqual(alerts.map(\.action), [.tool("other")])
    }

    // MARK: On and off

    func testTurnsOnAndOff() async throws {
        let pid = try await turnOn(waits)
        try await until("on") { isOn() }
        box.press("test")
        box.press("test") // The second press mustn't turn it back on.
        try await until("off") { box.state("test") == .off }
        XCTAssertFalse(Processes.isAlive(pid))
        XCTAssertFalse(ToolRecord.isRunning("test"))
        XCTAssertEqual(alerts, [], "you did this, so there's nothing to tell you")
        XCTAssertEqual(box.problems, [:])
        box.press("test")
        try await until("on again") { isOn() }
    }

    func testAMissingProgramSaysSo() async throws {
        try add([script.path])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        box.allow(box.tool("test")!)
        box.press("test")
        try await until("refuses") { box.state("test") == .off }
        XCTAssertEqual(box.problems["test"], "There's no program at \(script.path).")
    }

    func testAProgramThatWillNotStartSaysSo() async throws {
        try Data("not a program".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try add([script.path])
        box.load()
        try await until("loads") { box.tool("test") != nil }
        box.allow(box.tool("test")!)
        box.press("test")
        try await until("refuses") { box.state("test") == .off }
        XCTAssertTrue(box.problems["test"]?.hasPrefix("It couldn't start") == true, "\(box.problems)")
    }

    func testFailingByItselfShowsTheLastLine() async throws {
        _ = try await turnOn("echo starting; sleep 0.3; echo 'port 5433 is taken' >&2; exit 3")
        try await until("off") { box.state("test") == .off }
        XCTAssertEqual(box.problems["test"], "port 5433 is taken")
        XCTAssertEqual(alerts.map(\.title), ["Stopped"])
    }

    func testFinishingByItselfIsNotAProblem() async throws {
        _ = try await turnOn("sleep 0.3")
        try await until("off") { box.state("test") == .off }
        XCTAssertEqual(box.problems, [:])
        XCTAssertEqual(alerts.map(\.title), ["Finished"])
    }

    func testStopsACommandThatRefusesAndWhatItStarted() async throws {
        let pid = try await turnOn("trap '' TERM; (trap '' TERM; \(waits)) & echo $! >> \"$1\"; \(waits)")
        try await until("starts its child") { noted().count == 1 && isOn() }
        let child = try XCTUnwrap(Int32(noted()[0]))
        box.press("test")
        XCTAssertEqual(box.state("test"), .stopping)
        try await until("off") { box.state("test") == .off }
        XCTAssertFalse(Processes.isAlive(pid))
        XCTAssertFalse(Processes.isAlive(child))
    }

    func testStopsWhatAFinishedCommandLeftBehind() async throws {
        _ = try await turnOn("(\(waits)) & echo $! >> \"$1\"; sleep 0.3")
        try await until("off") { box.state("test") == .off }
        XCTAssertFalse(Processes.isAlive(try XCTUnwrap(Int32(noted()[0]))))
    }

    func testACommandThatNeverStopsPrintingStillStops() async throws {
        _ = try await turnOn("exec /usr/bin/yes")
        try await until("on") { isOn() }
        box.press("test")
        try await until("off", within: 4) { box.state("test") == .off }
    }

    func testChangingTheFileWhileOnTurnsItOff() async throws {
        let pid = try await turnOn(waits)
        try await until("on") { isOn() }
        try add(["/bin/sh", script.path, note.path], title: "Other")
        box.load()
        try await until("off") { box.state("test") == .off }
        XCTAssertFalse(Processes.isAlive(pid))
        XCTAssertFalse(box.isAllowed(box.tool("test")!))
    }

    // MARK: Things getting killed

    func testLettingGoStopsIt() async throws {
        let pid = try await turnOn(waits)
        box = nil
        try await until("stops") { !Processes.isAlive(pid) }
    }

    func testKillingTheGuardStopsItAndSaysSo() async throws {
        let pid = try await turnOn(waits)
        try await until("on") { isOn() }
        kill(try parent(of: pid), SIGKILL)
        try await until("off") { box.state("test") == .off }
        XCTAssertFalse(Processes.isAlive(pid))
        XCTAssertNotNil(box.problems["test"])
    }

    func testTheNextLanyardStopsWhatWasLeft() async throws {
        let left = Process()
        left.executableURL = URL(fileURLWithPath: "/bin/sleep")
        left.arguments = ["60"]
        try left.run()
        setpgid(left.processIdentifier, left.processIdentifier)
        StateFolder.write(ToolRecord(pid: left.processIdentifier, born: Processes.born(left.processIdentifier)!), id: "test", in: ToolRecord.folder)
        await Task.detached { ToolRecord.sweep() }.value
        try await until("stops") { !left.isRunning }
        XCTAssertNil(StateFolder.read(ToolRecord.self, id: "test", in: ToolRecord.folder))
    }

    func testNeverStopsAProcessThatOnlySharesThePid() throws {
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["60"]
        try other.run()
        defer { other.terminate() }
        StateFolder.write(ToolRecord(pid: other.processIdentifier, born: 1), id: "test", in: ToolRecord.folder)
        ToolRecord.sweep()
        XCTAssertTrue(other.isRunning)
    }

    // MARK: Sliding

    /// Keeps its level in `$N.level`, and notes every level it's given in `$N`.
    private let keeps = #"if [ -n "$1" ]; then echo "$1" >> "$N"; echo "$1" > "$N.level"; fi; cat "$N.level""#

    private func addSlider(_ body: String, at level: Int = 40) async throws {
        // Not named in the command, because Lanyard asks again when a file named there changes.
        try write("N='\(note.path)'\n\(body)")
        try Data("\(level)\n".utf8).write(to: note.appendingPathExtension("level"))
        try JSONSerialization.data(withJSONObject: ["lanyard": 1, "title": "Test", "slider": ["run": ["/bin/sh", script.path]]])
            .write(to: ToolFolder.file("test"), options: .atomic)
        box.load(reading: true)
        try await until("loads") { box.tool("test") != nil }
    }

    func testReadsASliderAndRefusesTwoKindsAtOnce() throws {
        XCTAssertEqual(try ToolReader.read(Data(#"{"lanyard":1,"title":"A","slider":{"run":["/bin/echo"]}}"#.utf8), id: "a").kind, .slider)
        XCTAssertEqual(code(#"{"lanyard":1,"title":"A","slider":{"run":["/bin/echo"]},"switch":{"run":["/bin/echo"]}}"#), "MISSING_FIELD")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"A","slider":{"run":["/bin/echo"],"max":5}}"#), "UNKNOWN_FIELD")
        XCTAssertEqual(code(#"{"lanyard":1,"title":"A"}"#), "MISSING_FIELD")
    }

    func testASliderRunsNothingUntilAllowedThenReadsItsLevel() async throws {
        try await addSlider("echo ran >> \"$N\"; \(keeps)")
        box.slide("test", to: 70)
        box.press("test")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(noted(), [])
        box.allow(box.tool("test")!)
        try await until("reads") { box.levels["test"] == 40 }
        XCTAssertEqual(noted(), ["ran"])
        XCTAssertFalse(ToolRecord.isRunning("test"))
    }

    func testSlidingAlwaysEndsOnTheLastLevel() async throws {
        try await addSlider("sleep 0.05; \(keeps)")
        box.allow(box.tool("test")!)
        try await until("reads") { box.levels["test"] == 40 }
        for level in 41...90 {
            box.slide("test", to: level)
            XCTAssertEqual(box.levels["test"], level, "it follows your hand at once")
            try await Task.sleep(for: .milliseconds(5))
        }
        try await until("arrives") { noted().last == "90" }
        XCTAssertLessThan(noted().count, 50, "levels passed while it was busy are skipped")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(box.levels["test"], 90)
        XCTAssertEqual(box.problems, [:])
    }

    func testASliderThatFailsSaysWhyAndCanRecover() async throws {
        try await addSlider(#"[ -e "$N.bad" ] && { echo 'no light' >&2; exit 1; }; \#(keeps)"#)
        box.allow(box.tool("test")!)
        try await until("reads") { box.levels["test"] == 40 }
        try Data().write(to: note.appendingPathExtension("bad"))
        box.slide("test", to: 50)
        try await until("says why") { box.problems["test"] == "no light" }
        XCTAssertNil(box.levels["test"])
        try FileManager.default.removeItem(at: note.appendingPathExtension("bad"))
        box.load(reading: true)
        try await until("recovers") { box.levels["test"] == 40 && box.problems.isEmpty }
    }

    func testASliderHasToAnswerWithALevel() async throws {
        try await addSlider("echo 101")
        box.allow(box.tool("test")!)
        try await until("says why") { box.problems["test"] == "It didn't answer with a number from 0 to 100." }
    }

    func testASliderThatNeverAnswersIsStopped() async throws {
        try await addSlider("echo $$ >> \"$N\"; \(waits)")
        box.allow(box.tool("test")!)
        try await until("says why") { box.problems["test"] == "It took too long to answer." }
        XCTAssertFalse(Processes.isAlive(try XCTUnwrap(Int32(noted()[0]))))
    }

    func testAChangedSliderHasToAskAgain() async throws {
        try await addSlider(keeps)
        box.allow(box.tool("test")!)
        try await until("reads") { box.levels["test"] == 40 }
        try write("echo new >> '\(note.path)'; echo 1")
        var reviewed: [String] = []
        box.review = { reviewed.append($0) }
        box.slide("test", to: 50)
        try await until("refuses") { reviewed == ["test"] }
        XCTAssertEqual(noted(), [])
        XCTAssertFalse(box.isAllowed(box.tool("test")!))
    }

    func testSlidersTakeTwoPlacesInTheRow() {
        func row(_ kinds: [Tool.Kind]) -> Int { ToolRow.fitting(kinds.enumerated().map { Tool(id: "\($0.offset)", title: "", kind: $0.element) }) }
        XCTAssertEqual(row([.switch, .switch, .slider]), 3)
        XCTAssertEqual(row([.slider, .slider]), 2)
        XCTAssertEqual(row([.switch, .switch, .switch, .switch]), 4)
        XCTAssertEqual(row([.switch, .switch, .slider, .switch]), 2, "the slider doesn't fit beside the more button")
        XCTAssertEqual(row([.switch, .slider, .slider]), 2)
    }

    /// Real mouse events, in a window off the edge of the screen.
    func testDraggingMovesTheSlider() async throws {
        try await addSlider(keeps)
        box.allow(box.tool("test")!)
        try await until("reads") { box.levels["test"] == 40 }
        let slider = ToolSlider(box: box, tool: box.tool("test")!, fill: .orange, ink: .black, text: .black)
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 300, height: Layout.tool), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: slider.frame(width: 300))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(100))
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 18), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        try send(.leftMouseDown, 150)
        try await until("a click goes straight there") { box.levels["test"] == 50 }
        try send(.leftMouseDragged, 222)
        try await until("follows") { box.levels["test"] == 75 }
        try send(.leftMouseDragged, 900)
        try await until("stops at the end") { box.levels["test"] == 100 }
        try send(.leftMouseUp, 900)
        try await until("reaches the command") { noted().last == "100" }
    }

    func testBothEndsOfASliderAreReachable() {
        XCTAssertEqual(ToolSlider.level(at: -20, width: 300, end: 11), 0)
        XCTAssertEqual(ToolSlider.level(at: 5, width: 300, end: 11), 0)
        XCTAssertEqual(ToolSlider.level(at: 150, width: 300, end: 11), 50)
        XCTAssertEqual(ToolSlider.level(at: 295, width: 300, end: 11), 100)
        XCTAssertEqual(ToolSlider.level(at: 400, width: 300, end: 11), 100)
    }

    // MARK: What it's given

    func testGetsNoneOfLanyardsSecretsOrPermissions() async throws {
        setenv("LANYARD_TEST_SECRET", "x", 1)
        defer { unsetenv("LANYARD_TEST_SECRET") }
        let pid = try await turnOn("env > \"$1\"; pwd >> \"$1\"; echo done >> \"$1\"; \(waits)")
        try await until("notes") { noted().last == "done" }
        XCTAssertFalse(noted().contains { $0.contains("LANYARD") }, "\(noted())")
        XCTAssertTrue(noted().contains(NSHomeDirectory()))
        // macOS charges permissions to this process. It must be the tool, never Lanyard.
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        let found = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"))
        let responsible = unsafeBitCast(found, to: Responsible.self)
        XCTAssertEqual(responsible(pid), pid)
        XCTAssertNotEqual(responsible(try parent(of: pid)), pid)
    }

    private func parent(of pid: Int32) throws -> Int32 {
        let out = try XCTUnwrap(Processes.output("/bin/ps", ["-o", "ppid=", "-p", "\(pid)"]))
        return try XCTUnwrap(Int32(String(decoding: out.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}
