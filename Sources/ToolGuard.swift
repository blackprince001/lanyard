import Darwin
import Foundation

/// The command a tool is running, so the next Lanyard can stop it if this one and the guard both get killed.
struct ToolRecord: Codable {
    var pid: Int32
    /// When it started, in case the pid now belongs to something else.
    var born: UInt64

    static var folder: URL { StateFolder.root.appendingPathComponent("running", isDirectory: true) }

    static func isRunning(_ id: String) -> Bool {
        StateFolder.read(ToolRecord.self, id: id, in: folder).map { Processes.born($0.pid) == $0.born } ?? false
    }

    /// Stops anything left over from a run that ended badly. Takes up to 5 seconds if it won't go.
    static func sweep(_ only: String? = nil) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for id in files.filter({ $0.pathExtension == "json" }).map({ $0.deletingPathExtension().lastPathComponent }) where only == nil || only == id {
            if let record = StateFolder.read(ToolRecord.self, id: id, in: folder), record.pid > 1, Processes.born(record.pid) == record.born {
                ToolGuard.end(group: record.pid) { Processes.born(record.pid) != record.born }
            }
            StateFolder.remove(id: id, in: folder)
        }
    }
}

/// What the guard tells Lanyard, one JSON line at a time.
struct ToolReport: Codable, Equatable {
    var started: Int32?
    /// Why it couldn't start.
    var problem: String?
    var code: Int32?
    var signal: Int32?
    /// The last thing it printed.
    var line: String?
}

/// Runs a tool's command and holds it. Lanyard keeps the other end of the guard's input open.
/// When that closes, because you turned the switch off or because Lanyard is gone, the command is stopped.
enum ToolGuard {
    static let flag = "--lanyard-tool-guard"
    static let grace = 5.0

    /// Asks a whole group to stop, then makes it.
    static func end(group: pid_t, isGone: () -> Bool) {
        kill(-group, SIGTERM)
        kill(-group, SIGCONT) // A paused process can't hear the first one.
        for _ in 0..<Int(grace * 20) {
            if isGone() { return }
            usleep(50_000)
        }
        kill(-group, SIGKILL)
    }

    static var environment: [String: String] {
        let mine = ProcessInfo.processInfo.environment
        return ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": mine["SHELL"] ?? "/bin/zsh",
                "TMPDIR": NSTemporaryDirectory(), "LANG": mine["LANG"] ?? "en_US.UTF-8",
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"]
    }

    private static func say(_ report: ToolReport) {
        guard var data = try? JSONEncoder().encode(report) else { return }
        data.append(10)
        try? FileHandle.standardOutput.write(contentsOf: data) // Lanyard may be gone already.
    }

    private static func fail(_ problem: String) -> Never { say(ToolReport(problem: problem)); exit(1) }

    private static var stopping = false
    private static var sources: [any DispatchSourceProtocol] = []

    static func run(_ arguments: [String]) -> Never {
        guard arguments.count >= 2, BadgeReader.isName(arguments[0]) else { exit(64) }
        let id = arguments[0], command = Array(arguments.dropFirst())
        signal(SIGPIPE, SIG_IGN)

        var output: [Int32] = [0, 0]
        guard pipe(&output) == 0 else { fail(String(cString: strerror(errno))) }
        _ = fcntl(output[0], F_SETFL, O_NONBLOCK)
        let pid = spawn(command, output: output[1])
        close(output[1])

        var tail = Data()
        func drain() {
            var buffer = [UInt8](repeating: 0, count: 65_536)
            // Bounded, so a command that never stops printing can't keep us here.
            for _ in 0..<64 {
                let count = read(output[0], &buffer, buffer.count)
                guard count > 0 else { return }
                tail = Data((tail + buffer[0..<count]).suffix(8192))
            }
        }
        func stop() {
            guard !stopping else { return }
            stopping = true
            kill(-pid, SIGTERM)
            kill(-pid, SIGCONT)
            DispatchQueue.main.asyncAfter(deadline: .now() + grace) { kill(-pid, SIGKILL) }
        }

        // The command is still paused, so none of these can miss anything.
        let ended = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        ended.setEventHandler {
            // Its pid stays ours until waitpid. First stop anything it started and left behind.
            end(group: pid) { drain(); return kill(-pid, 0) != 0 }
            drain()
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            if StateFolder.read(ToolRecord.self, id: id, in: ToolRecord.folder)?.pid == pid { StateFolder.remove(id: id, in: ToolRecord.folder) }
            let signal = status & 0x7f
            say(ToolReport(code: signal == 0 ? (status >> 8) & 0xff : nil, signal: signal == 0 ? nil : signal, line: lastLine(tail)))
            exit(0)
        }
        let leash = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        leash.setEventHandler {
            var byte: UInt8 = 0
            if read(STDIN_FILENO, &byte, 1) <= 0 { leash.cancel(); stop() }
        }
        let printed = DispatchSource.makeReadSource(fileDescriptor: output[0], queue: .main)
        printed.setEventHandler {
            drain()
            if printed.data == 0 { printed.cancel() } // It closed its output but is still running.
        }
        sources = [ended, leash, printed]
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { stop() }
            sources.append(source)
        }
        sources.forEach { $0.activate() }

        if let born = Processes.born(pid) { StateFolder.write(ToolRecord(pid: pid, born: born), id: id, in: ToolRecord.folder) }
        guard ToolRecord.isRunning(id) else {
            kill(-pid, SIGKILL)
            fail("Lanyard couldn't note that it's running, so it didn't start it.")
        }
        kill(pid, SIGCONT)
        say(ToolReport(started: pid))
        dispatchMain()
    }

    static func lastLine(_ data: Data) -> String? {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { BadgeReader.clean(String($0)) }.last { !$0.isEmpty }
            .map { String($0.prefix(160)) }
    }

    /// Starts the command paused, in a group of its own, with nothing of ours but its output pipe.
    private static func spawn(_ command: [String], output: Int32) -> pid_t {
        var attributes: posix_spawnattr_t?, files: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&files)
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
            | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_START_SUSPENDED))
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&files, output, 1)
        posix_spawn_file_actions_adddup2(&files, output, 2)
        posix_spawn_file_actions_addchdir_np(&files, NSHomeDirectory())

        // Makes macOS ask about this program by its own name. Otherwise it would get the calendar and music
        // control you gave Lanyard. It isn't in Apple's headers, so if it ever goes, tools stop working instead.
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"),
              unsafeBitCast(found, to: Disclaim.self)(&attributes, 1) == 0
        else { fail("This version of macOS won't let Lanyard keep its permissions to itself, so tools are off.") }

        let argv = command.map { strdup($0) } + [nil], env = environment.map { strdup("\($0)=\($1)") } + [nil]
        var pid: pid_t = 0
        let failure = posix_spawn(&pid, command[0], &files, &attributes, argv, env)
        guard failure == 0, pid > 1 else { fail("It couldn't start: \(String(cString: strerror(failure))).") }
        return pid
    }
}

/// Lanyard's side of one run. Letting go of it stops the command.
final class ToolRun {
    private let process = Process(), leash = Pipe(), reports = Pipe()

    /// `report` gets each line from the guard on the main thread, then nil once the guard has gone.
    init(id: String, command: [String], binary: String, report: @escaping @MainActor (ToolReport?) -> Void) throws {
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = [ToolGuard.flag, id] + command
        var environment = ToolGuard.environment
        environment["LANYARD_STATE"] = StateFolder.root.path
        process.environment = environment
        process.standardInput = leash
        process.standardOutput = reports
        process.standardError = FileHandle.nullDevice
        // Any other program holding this open would keep the command alive after Lanyard has gone.
        _ = fcntl(leash.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        try process.run()
        let handle = reports.fileHandleForReading
        Thread.detachNewThread {
            var pending = Data()
            while true {
                let data = handle.availableData
                pending.append(data)
                while let end = pending.firstIndex(of: 10) {
                    if let next = try? JSONDecoder().decode(ToolReport.self, from: Data(pending[..<end])) {
                        DispatchQueue.main.async { MainActor.assumeIsolated { report(next) } }
                    }
                    pending = Data(pending[(end + 1)...])
                }
                if data.isEmpty { break }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { report(nil) } }
        }
    }

    func stop() { try? leash.fileHandleForWriting.close() }

    /// Foundation holds on to the pipe while the guard runs, so it has to be closed by hand.
    deinit { stop() }
}
