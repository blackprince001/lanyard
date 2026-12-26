import AppKit
import Carbon.HIToolbox

if CLI.wanted(CommandLine.arguments) { exit(CLI.run(CommandLine.arguments)) }
#if DEBUG
if let at = CommandLine.arguments.firstIndex(of: "--snapshots") {
    MainActor.assumeIsolated { Snapshots.write(to: CommandLine.arguments[at + 1]) }
    exit(0)
}
// Tries play, pause and seek for real, then puts the song back where it was.
if CommandLine.arguments.contains("--check-music") {
    for player in Player.allCases where player.isRunning {
        let start = Date.now, before = player.current()
        print(player.name, before?.track.title ?? "nothing on", before?.track.playing == true ? "playing" : "not playing", "access:", player.access.rawValue)
        if let before, let playhead = before.playhead {
            for _ in 0..<2 {
                let worked = player.send(.toggle)
                usleep(500_000) // Spotify reports the change a moment late.
                print("  toggle", worked, player.current()?.track.playing == true ? "playing" : "paused")
            }
            print("  seek", player.seek(to: 30), player.current()?.playhead?.position ?? -1)
            print("  restore", player.seek(to: playhead.position))
        }
        print("  took", Date.now.timeIntervalSince(start))
    }
    exit(0)
}
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    var panel: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(model: model)
        model.start()
        #if DEBUG
        if CommandLine.arguments.contains("--open") { model.show(.overview) }
        #endif
        HotKey.register(key: kVK_ANSI_N, modifiers: controlKey | optionKey) { [weak self] in
            MainActor.assumeIsolated { self?.panel?.toggle() }
        }
    }
}

StateFolder.prepare()
let lock = open(StateFolder.root.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR, 0o600)
if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 {
    NSLog("Lanyard: another copy is already running; quitting")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
