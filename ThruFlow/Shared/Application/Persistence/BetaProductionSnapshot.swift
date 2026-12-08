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
