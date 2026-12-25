#if THRUFLOW_LOCAL_BETA || (DEBUG && os(macOS))
import Foundation
import SQLite3

/// The beta reads an imported SQLite file in its own sandbox. SwiftData mounts
/// only the returned working copy, so editing in the beta cannot modify the import.
nonisolated enum BetaProductionSnapshot {
    enum SnapshotError: Error {
        case invalidLocation
        case sqlite(Int32)
    }

    static func privateDirectory(in support: URL) throws -> URL {
        guard support.isFileURL else { throw SnapshotError.invalidLocation }
        var directory = support.appendingPathComponent("ThruFlow-beta200", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw SnapshotError.invalidLocation
        }
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        return directory
    }

    static func existingCopy(in directory: URL) throws -> URL? {
        let marker = directory.appendingPathComponent("current")
        guard FileManager.default.fileExists(atPath: marker.path) else { return nil }
        guard let id = UUID(uuidString: try String(contentsOf: marker, encoding: .utf8)) else {
            throw SnapshotError.invalidLocation
        }
        let generation = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        let copy = generation.appendingPathComponent("default.store")
        guard try generation.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              try copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw SnapshotError.invalidLocation
        }
        return copy
    }

    /// Publish only after SwiftData has opened the copy and saved any conversions.
    /// Moving a small marker keeps the URL of the open SQLite database stable.
    static func commit(copy: URL, in directory: URL) throws {
        let generation = copy.deletingLastPathComponent()
        let marker = generation.appendingPathComponent("current")
        try Data(generation.lastPathComponent.utf8).write(to: marker, options: .withoutOverwriting)
        try FileManager.default.moveItem(at: marker, to: directory.appendingPathComponent("current"))
    }

    /// Even a read-only SQLite open can update a WAL shared-memory file. Copy
    /// the exported files first and let SQLite rebuild the index only in staging.
    static func stageImport(source: URL, in directory: URL) throws -> URL {
        let files = FileManager.default
        let staging = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("staged.store")
        let wal = URL(fileURLWithPath: source.path + "-wal")
        let journal = URL(fileURLWithPath: source.path + "-journal")
        func stamps() throws -> [URLResourceValues?] {
            try [source, wal, journal].map { url in
                guard files.fileExists(atPath: url.path) else { return nil }
                let values = try URL(fileURLWithPath: url.path).resourceValues(
                    forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
                )
                guard values.isRegularFile == true else { throw SnapshotError.invalidLocation }
                return values
            }
        }
        let before = try stamps()
        guard before[0] != nil, before[2] == nil else { throw SnapshotError.invalidLocation }
        try files.copyItem(at: source, to: staged)
        if before[1] != nil {
            try files.copyItem(at: wal, to: URL(fileURLWithPath: staged.path + "-wal"))
        }
        let after = try stamps()
        guard zip(before, after).allSatisfy({
            $0?.fileSize == $1?.fileSize && $0?.contentModificationDate == $1?.contentModificationDate
        }) else { throw SnapshotError.invalidLocation }

        try withDatabase(at: staged, flags: SQLITE_OPEN_READONLY) { database in
            let sql = "SELECT ZID FROM ZDIRECTION LIMIT 0; SELECT ZID FROM ZTODO LIMIT 0"
            guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
                throw SnapshotError.sqlite(sqlite3_errcode(database))
            }
        }
        return try prepare(source: staged, in: directory)
    }

    static func prepare(source: URL, in directory: URL) throws -> URL {
        let files = FileManager.default
        guard source.isFileURL, directory.isFileURL else {
            throw SnapshotError.invalidLocation
        }

        return try withDatabase(at: source, flags: SQLITE_OPEN_READONLY) { sourceDatabase in
            guard sqlite3_db_readonly(sourceDatabase, "main") == 1 else {
                throw SnapshotError.invalidLocation
            }

            var generation = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let copy = generation.appendingPathComponent("default.store")
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
#if os(iOS)
            attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
#endif
            try files.createDirectory(at: generation, withIntermediateDirectories: true, attributes: attributes)
            do {
                var resources = URLResourceValues()
                resources.isExcludedFromBackup = true
                try generation.setResourceValues(resources)

                try withDatabase(at: copy, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) { destination in
                    guard let backup = sqlite3_backup_init(destination, "main", sourceDatabase, "main") else {
                        throw SnapshotError.sqlite(sqlite3_errcode(destination))
                    }
                    let result = sqlite3_backup_step(backup, -1)
                    let finish = sqlite3_backup_finish(backup)
                    guard result == SQLITE_DONE else { throw SnapshotError.sqlite(result) }
                    guard finish == SQLITE_OK else { throw SnapshotError.sqlite(finish) }
                }
                return copy
            } catch {
                try? files.removeItem(at: generation)
                throw error
            }
        }
    }

    private static func withDatabase<T>(
        at url: URL,
        flags: Int32,
        _ operation: (OpaquePointer) throws -> T
    ) throws -> T {
        var database: OpaquePointer?
        let result = url.withUnsafeFileSystemRepresentation { path in
            sqlite3_open_v2(path, &database, flags, nil)
        }
        defer { sqlite3_close(database) }
        guard result == SQLITE_OK, let database else { throw SnapshotError.sqlite(result) }
        return try operation(database)
    }
}
#endif
