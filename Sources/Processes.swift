import Darwin
import Foundation

enum Processes {
    static func isAlive(_ pid: Int32) -> Bool { pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }

    private static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func born(_ pid: Int32) -> UInt64? {
        info(pid).map { $0.pbi_start_tvsec * 1_000_000 + $0.pbi_start_tvusec }
    }

    static func path(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    static func folder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    /// The nearest ancestor that isn't a shell. For a hook, that's the agent itself.
    static func callerPastShells() -> Int32 {
        var pid = getppid()
        while pid > 1, let info = info(pid) {
            let name = (path(pid) as NSString).lastPathComponent
            if !["sh", "bash", "zsh", "dash", "fish"].contains(name) { return pid }
            pid = Int32(info.pbi_ppid)
        }
        return getppid()
    }

    /// Runs a program directly, with no shell, and returns what it printed.
    static func output(_ program: String, _ arguments: [String], input: Data? = nil) -> (status: Int32, data: Data)? {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

enum ServerScan {
    struct Listener: Equatable { var pid: Int32; var command: String; var port: Int }

    /// Reads `lsof -F pcn`: a p line, a c line, then an n line for each socket.
    static func parse(_ text: String) -> [Listener] {
        var pid: Int32 = 0, command = "", found: [Listener] = []
        for line in text.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0; command = ""
            case "c": command = value
            case "n":
                guard let port = value.split(separator: ":").last.flatMap({ Int($0) }) else { continue }
                let listener = Listener(pid: pid, command: command, port: port)
                if !found.contains(listener) { found.append(listener) }
            default: break
            }
        }
        return found
    }

    static func isContainerHost(_ path: String) -> Bool {
        path.contains("/OrbStack.app/") || path.contains("/Docker.app/")
    }

    /// Keeps things you started, and leaves out macOS and the apps you have open.
    static func isYours(path: String, port: Int, home: String = NSHomeDirectory()) -> Bool {
        guard (1024..<49152).contains(port), !path.isEmpty else { return false }
        if isContainerHost(path) { return port != 32222 } // OrbStack's own SSH port
        let others = ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/", "/Applications/",
                      home + "/Applications/", home + "/Library/Application Support/"]
        return !others.contains { path.hasPrefix($0) }
    }

    static func run() -> [LocalServer] {
        guard let result = Processes.output("/usr/sbin/lsof", ["-nP", "-a", "-u", "\(getuid())",
                                                               "-iTCP", "-sTCP:LISTEN", "-F", "pcn"])
        else { return [] }
        return parse(String(decoding: result.data, as: UTF8.self)).compactMap { item in
            let path = Processes.path(item.pid)
            guard isYours(path: path, port: item.port), let born = Processes.born(item.pid) else { return nil }
            let container = isContainerHost(path)
            let folder = Processes.folder(item.pid).map { ($0 as NSString).lastPathComponent } ?? ""
            return LocalServer(pid: item.pid, port: item.port, command: container ? "container" : item.command,
                               project: container ? "Container" : (folder.isEmpty || folder == "/" ? item.command : folder),
                               born: born, isContainer: container)
        }.sorted { $0.port < $1.port }
    }

    /// Asks the process to quit, but only if it's still the one that was listed.
    static func stop(_ server: LocalServer) {
        guard !server.isContainer, server.pid > 1, Processes.born(server.pid) == server.born else { return }
        kill(server.pid, SIGTERM)
    }
}
