import Foundation
import SQLite3

/// The capture directories are authoritative. The database is a disposable index.
final class Library {
    let root: URL
    private let indexStore: HistoryIndex
    private let fm = FileManager.default
    private(set) var pendingFolders = Set<URL>()

    init(root: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try EntryKind.read(root) == .directory else { throw CocoaError(.fileReadNoPermission) }
        self.root = root
        let path = root.appendingPathComponent("history.sqlite")
        let folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
        var candidates = Set<URL>()
        func open() throws -> HistoryIndex {
            let index = try HistoryIndex(path)
            try index.reconcile(folders, pending: &candidates)
            return index
        }
        do {
            indexStore = try open()
        } catch HistoryIndex.Failure.corrupt {
            // Only a confirmed corrupt index may be quarantined. Permission,
            // locking, disk-full and newer schema errors must propagate unchanged.
            try HistoryIndex.quarantine(path)
            indexStore = try open()
        }
        pendingFolders = candidates
    }

    func forgetPending(_ folder: URL) { pendingFolders.remove(folder) }

    func create(video: Bool) throws -> Clip {
        guard try EntryKind.read(root) == .directory else { throw CocoaError(.fileWriteNoPermission) }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        if video { pendingFolders.insert(folder) }
        return Clip(folder: folder, video: video, date: Date())
    }

    private func validate(_ clip: Clip) throws {
        guard UUID(uuidString: clip.id) != nil,
              clip.folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              try EntryKind.read(root) == .directory,
              try EntryKind.read(clip.folder) == .directory else { throw CocoaError(.fileWriteNoPermission) }
    }

    func index(_ clip: Clip) throws {
        try validate(clip)
        let recipe = try EntryKind.read(clip.edits)
        guard try EntryKind.read(clip.source) == .file, recipe == .file || recipe == .missing else {
            throw CocoaError(.fileReadNoPermission)
        }
        try indexStore.insert(clip)
        pendingFolders.remove(clip.folder)
    }

    func list() throws -> [Clip] { try indexStore.list() }

    func delete(_ clip: Clip) throws {
        try validate(clip)
        try fm.removeItem(at: clip.folder)
        try indexStore.remove(clip.id)
        pendingFolders.remove(clip.folder)
    }
}
