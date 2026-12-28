import AppKit
import SQLite3

struct Clip: Identifiable, Equatable {
    let folder: URL
    let video: Bool
    let date: Date
    var id: String { folder.lastPathComponent }
    var source: URL { folder.appendingPathComponent(video ? "original.mp4" : "original.png") }
    var edits: URL { folder.appendingPathComponent("project.json") }
    var output: URL { folder.appendingPathComponent(video ? "Sumi.mp4" : "Sumi.png") }

    func render() async throws -> URL {
        if video && !FileManager.default.fileExists(atPath: edits.path) {
            if !FileManager.default.fileExists(atPath: output.path) {
                try FileManager.default.copyItem(at: source, to: output)
            }
            return output
        }
        let temp = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(output.pathExtension)
        defer { try? FileManager.default.removeItem(at: temp) }
        let revision = try? Data(contentsOf: edits)
        if video {
            try await VideoRender.export(source: source, edits: edits, to: temp)
        } else {
            try ImageRender.export(source: source, edits: edits, to: temp)
        }
        guard revision == (try? Data(contentsOf: edits)) else { throw CancellationError() }
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: output)
        }
        return output
    }
}

final class Library {
    let root: URL
    private var db: OpaquePointer?
    private let fm = FileManager.default
    init(root: URL) throws {
        self.root = root
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(root.appendingPathComponent("history.sqlite").path, &db) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        try execute("CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, video INTEGER, created REAL)")
        try execute("BEGIN")
        do {
            try execute("DELETE FROM clips")
            for dir in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey]) {
                guard UUID(uuidString: dir.lastPathComponent) != nil else { continue }
                let clip = Clip(folder: dir, video: fm.fileExists(atPath: dir.appendingPathComponent("original.mp4").path),
                                date: try dir.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date())
                if fm.fileExists(atPath: clip.source.path) { try index(clip) }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    func create(video: Bool) throws -> Clip {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        return Clip(folder: folder, video: video, date: Date())
    }

    func index(_ clip: Clip) throws {
        guard UUID(uuidString: clip.id) != nil else { throw CocoaError(.fileReadCorruptFile) }
        try execute("INSERT OR REPLACE INTO clips VALUES ('\(clip.id)', \(clip.video ? 1 : 0), \(clip.date.timeIntervalSince1970))")
    }

    func list() throws -> [Clip] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id,video,created FROM clips ORDER BY created DESC", -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_finalize(statement) }
        var items = [Clip]()
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(statement, 0))
            guard UUID(uuidString: id) != nil else { continue }
            items.append(Clip(folder: root.appendingPathComponent(id), video: sqlite3_column_int(statement, 1) == 1,
                              date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))))
        }
        return items
    }

    func delete(_ clip: Clip) throws {
        guard UUID(uuidString: clip.id) != nil, clip.folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fm.removeItem(at: clip.folder)
        try execute("DELETE FROM clips WHERE id = '\(clip.id)'")
    }
}
