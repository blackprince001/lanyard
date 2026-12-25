import AppKit
import Carbon.HIToolbox

if CLI.wanted(CommandLine.arguments) { exit(CLI.run(CommandLine.arguments)) }
#if DEBUG
if let at = CommandLine.arguments.firstIndex(of: "--snapshots") {
    MainActor.assumeIsolated { Snapshots.write(to: CommandLine.arguments[at + 1]) }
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
