import Foundation

/// Jobs and agents are small JSON files. The `notch` command and agent hooks write them,
/// the app watches the folders. Nothing listens on a port, and it still works if the app is closed.
enum StateFolder {
    static var root: URL = {
        if let path = ProcessInfo.processInfo.environment["LANYARD_STATE"] { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lanyard", isDirectory: true)
    }()
    static var jobs: URL { root.appendingPathComponent("jobs", isDirectory: true) }
    static var agents: URL { root.appendingPathComponent("agents", isDirectory: true) }

    static func prepare() {
        for folder in [root, jobs, agents, BadgeFolder.root, ToolFolder.root, ToolRecord.folder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
    }

    /// Ids arrive from outside, so only plain ones may become file names.
    static func file(_ id: String, in folder: URL) -> URL? {
        guard !id.isEmpty, id.count <= 80,
              id.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") })
        else { return nil }
        return folder.appendingPathComponent(id + ".json")
    }

    static func write<T: Codable>(_ value: T, id: String, in folder: URL) {
        guard let url = file(id, in: folder), let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read<T: Codable>(_ type: T.Type, id: String, in folder: URL) -> T? {
        guard let url = file(id, in: folder), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func remove(id: String, in folder: URL) {
        if let url = file(id, in: folder) { try? FileManager.default.removeItem(at: url) }
    }

    static func all<T: Codable>(_ type: T.Type, in folder: URL) -> [T] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap {
            (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
    }
}

/// Calls back when files are added, replaced or removed in a folder.
final class FolderWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(_ folder: URL, changed: @escaping () -> Void) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}
