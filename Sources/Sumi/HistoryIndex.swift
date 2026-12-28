import Darwin
import Foundation
import SQLite3

/// Stores only validated capture IDs, media kind and creation time. No paths or image data.
final class HistoryIndex {
    enum Failure: LocalizedError {
        case corrupt, newerSchema, database(Int32)

        var errorDescription: String? {
            switch self {
            case .corrupt: return "The history index is damaged."
            case .newerSchema: return "Open this library with a newer version of Sumi."
            case let .database(code): return "Cannot access the history index (SQLite \(code))."
            }
        }
    }

    private let root: URL
    private var db: OpaquePointer?
    private static let suffixes = ["", "-journal", "-wal", "-shm"]

    init(_ path: URL) throws {
        root = path.deletingLastPathComponent()
        for suffix in Self.suffixes {
            let kind = try EntryKind.read(URL(fileURLWithPath: path.path + suffix))
            guard kind == .missing || kind == .file else { throw CocoaError(.fileReadNoPermission) }
        }
        let status = sqlite3_open(path.path, &db)
        try check(status)
        sqlite3_busy_timeout(db, 1500)
        try execute("PRAGMA trusted_schema = OFF")
        var version: Int32 = 0
        try query("PRAGMA user_version") { version = sqlite3_column_int($0, 0) }
        guard version <= 1 else { throw Failure.newerSchema }
        try execute("CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, video INTEGER, created REAL)")
        try execute("CREATE INDEX IF NOT EXISTS clips_by_date ON clips(created DESC, id)")
        if version == 0 { try execute("PRAGMA user_version = 1") }
    }

    deinit { sqlite3_close(db) }

    static func quarantine(_ path: URL) throws {
        let manager = FileManager.default
        let backup = path.deletingLastPathComponent().appendingPathComponent("damaged-index-" + UUID().uuidString)
        try manager.createDirectory(at: backup, withIntermediateDirectories: false)
        for suffix in suffixes {
            let file = URL(fileURLWithPath: path.path + suffix)
            if try EntryKind.read(file) == .file {
                try manager.moveItem(at: file, to: backup.appendingPathComponent(file.lastPathComponent))
            }
        }
    }

    private func check(_ code: Int32) throws {
        switch code {
        case SQLITE_OK: return
        case SQLITE_NOTADB, SQLITE_CORRUPT: throw Failure.corrupt
        default: throw Failure.database(code)
        }
    }

    private func execute(_ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    private func query(_ sql: String, visit: (OpaquePointer?) throws -> Void) throws {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW else { try check(status); return }
            try visit(statement)
        }
    }

    func list() throws -> [Clip] {
        var items = [Clip]()
        try query("SELECT id,video,created FROM clips ORDER BY created DESC, id") { row in
            guard let text = sqlite3_column_text(row, 0) else { throw Failure.corrupt }
            let id = String(cString: text)
            let date = sqlite3_column_double(row, 2)
            guard UUID(uuidString: id) != nil, date.isFinite else { throw Failure.corrupt }
            let folder = root.appendingPathComponent(id, isDirectory: true)
            items.append(Clip(folder: folder, video: sqlite3_column_int(row, 1) == 1,
                              date: Date(timeIntervalSince1970: date)))
        }
        return items
    }

    private struct Record {
        let id: String
        let video: Bool
        let timestamp: Double
    }

    func insert(_ clip: Clip) throws {
        try insertRows([Record(id: clip.id, video: clip.video, timestamp: clip.date.timeIntervalSince1970)])
    }

    private func insertRows(_ records: [Record]) throws {
        guard !records.isEmpty else { return }
        var statement: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO clips(id,video,created) VALUES (?,?,?)"
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        for record in records {
            guard UUID(uuidString: record.id) != nil, record.timestamp.isFinite else { throw CocoaError(.fileWriteUnknown) }
            try record.id.withCString { id in
                // The static binding is cleared while the string is still alive.
                defer { sqlite3_clear_bindings(statement) }
                try check(sqlite3_bind_text(statement, 1, id, -1, nil))
                try check(sqlite3_bind_int(statement, 2, record.video ? 1 : 0))
                try check(sqlite3_bind_double(statement, 3, record.timestamp))
                let result = sqlite3_step(statement)
                guard result == SQLITE_DONE else { try check(result); return }
                try check(sqlite3_reset(statement))
            }
        }
    }

    func remove(_ id: String) throws {
        guard UUID(uuidString: id) != nil else { throw CocoaError(.fileWriteUnknown) }
        try execute("DELETE FROM clips WHERE id = '\(id)'")
    }

    /// Reconcile only differences. A normal relaunch performs no row writes
    /// and preserves capture dates even when directories were copied.
    func reconcile(_ folders: [String], pending: inout Set<URL>) throws {
        // Read only index metadata, without materializing thousands of duplicate file URLs.
        // A damaged index must not trap on duplicate keys before it can be quarantined.
        var existing = [String: Bool](minimumCapacity: folders.count)
        try query("SELECT id,video,created FROM clips") { row in
            guard let text = sqlite3_column_text(row, 0) else { throw Failure.corrupt }
            let id = String(cString: text)
            let kind = sqlite3_column_int(row, 1)
            guard UUID(uuidString: id) != nil, sqlite3_column_bytes(row, 0) == 36,
                  kind == 0 || kind == 1, sqlite3_column_double(row, 2).isFinite,
                  existing.updateValue(kind == 1, forKey: id) == nil else { throw Failure.corrupt }
        }
        var additions = [Record]()
        let prefix = root.path + "/"
        for id in folders where UUID(uuidString: id) != nil {
            // Pin the directory while inspecting all of its children. Avoid constructing
            // file URLs or fetching creation dates for unchanged entries.
            let directory = Darwin.open(prefix + id, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else {
                if errno == ENOENT || errno == ELOOP || errno == ENOTDIR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            defer { Darwin.close(directory) }
            let image = try fileKind("original.png", in: directory)
            let movie = try fileKind("original.mp4", in: directory)
            let recipe = try fileKind("project.json", in: directory)
            guard recipe == .file || recipe == .missing else { continue }
            if movie == .missing && image == .missing {
                if try fileKind("pending.mp4", in: directory) == .file {
                    pending.insert(root.appendingPathComponent(id, isDirectory: true))
                }
                continue
            }
            guard (image == .file && movie == .missing) || (image == .missing && movie == .file) else { continue }
            let video = movie == .file
            if existing.removeValue(forKey: id) == video { continue }
            var info = stat()
            guard fstat(directory, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let birth = info.st_birthtimespec
            let timestamp = Double(birth.tv_sec) + Double(birth.tv_nsec) / 1_000_000_000
            additions.append(Record(id: id, video: video, timestamp: timestamp > 0 ? timestamp : Date().timeIntervalSince1970))
        }
        guard !existing.isEmpty || !additions.isEmpty else { return }
        try execute("BEGIN IMMEDIATE")
        do {
            for id in existing.keys { try remove(id) }
            try insertRows(additions)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func fileKind(_ name: String, in directory: Int32) throws -> EntryKind {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return .missing }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return Int32(info.st_mode) & Int32(S_IFMT) == Int32(S_IFREG) ? .file : .other
    }
}
