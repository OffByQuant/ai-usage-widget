import Foundation

public struct SnapshotStore: Sendable {
    private let folder: URL
    private var file: URL { folder.appending(path: "snapshot.json") }

    public init(folder: URL) { self.folder = folder }

    /// The shared folder. Uses the account's real home, because the widget's sandbox reports a different one.
    public static func standard() -> SnapshotStore {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return SnapshotStore(folder: URL(filePath: home + "/Library/Application Support/UsageWidget"))
    }

    /// Nil if there is no snapshot, or it can't be understood.
    public func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data),
              s.version == Snapshot.currentVersion else { return nil }
        return s
    }

    /// Replaces the file in one step, so the widget never reads half a snapshot.
    public func save(_ s: Snapshot) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(s)
        let temporary = folder.appending(path: "snapshot.new")
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
