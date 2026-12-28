import Foundation
import Darwin

/// Inspect the entry itself. A dangling symlink is not equivalent to an absent edit file.
enum EntryKind {
    case missing, file, directory, other

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return .missing }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        switch Int32(info.st_mode) & Int32(S_IFMT) {
        case Int32(S_IFREG): return .file
        case Int32(S_IFDIR): return .directory
        default: return .other
        }
    }
}

enum ExportPolicy {
    /// An editor can save anywhere outside the private library. Resolve the parent
    /// independently because a newly chosen file frequently does not exist yet.
    static func check(_ destination: URL, source: URL) throws {
        let folder = source.deletingLastPathComponent().resolvingSymlinksInPath()
        let library = folder.deletingLastPathComponent()
        let managed = try EntryKind.read(library.appendingPathComponent("history.sqlite")) != .missing
        let root = managed ? library : folder
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let kind = try EntryKind.read(destination)
        guard kind == .missing || kind == .file else { throw CocoaError(.fileWriteNoPermission) }
        var directory = parent.standardizedFileURL
        while directory.path != "/" {
            if directory.path.caseInsensitiveCompare(root.path) == .orderedSame {
                throw CocoaError(.fileWriteNoPermission)
            }
            let ancestor = directory.deletingLastPathComponent()
            guard ancestor.path != directory.path else { throw CocoaError(.fileWriteNoPermission) }
            directory = ancestor
        }
    }
}

struct Clip: Identifiable, Equatable {
    let folder: URL
    let video: Bool
    let date: Date
    var id: String { folder.lastPathComponent }
    var source: URL { folder.appendingPathComponent(video ? "original.mp4" : "original.png") }
    var edits: URL { folder.appendingPathComponent("project.json") }
    var output: URL { folder.appendingPathComponent(video ? "Sumi.mp4" : "Sumi.png") }

    func checkedExportDestination(_ destination: URL) throws {
        try ExportPolicy.check(destination, source: source)
    }

    func revision() throws -> Data? {
        guard try EntryKind.read(folder) == .directory,
              try EntryKind.read(source) == .file else { throw CocoaError(.fileReadNoPermission) }
        switch try EntryKind.read(edits) {
        case .missing: return nil
        case .file: return try Data(contentsOf: edits)
        default: throw CocoaError(.fileReadNoPermission)
        }
    }

    func checkRevision(_ expected: Data?) throws {
        try Task.checkCancellation()
        guard try revision() == expected else { throw CancellationError() }
    }

    /// Snapshot the recipe before any work. The renderer must never re-read a
    /// moving target, even if an edit is undone before the export finishes.
    func render(freshCapture: Bool = false) async throws -> URL {
        let manager = FileManager.default
        let snapshot = try revision()
        try Task.checkCancellation()
        let stage = folder.appendingPathComponent(".render-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        let recipe = stage.appendingPathComponent("project.json")
        try snapshot?.write(to: recipe, options: .atomic)
        let temporary = stage.appendingPathComponent(output.lastPathComponent)
        if snapshot == nil && (video || freshCapture) {
            // Newly captured PNGs are already encoded by Sumi. Preserve an independent
            // drag copy without a second decode, full-size canvas and encode.
            try manager.copyItem(at: source, to: temporary)
        } else if video {
            try await VideoRender.export(source: source, edits: recipe, to: temporary)
        } else {
            try ImageRender.export(source: source, edits: recipe, to: temporary)
        }
        try checkRevision(snapshot)
        switch try EntryKind.read(output) {
        case .file: _ = try manager.replaceItemAt(output, withItemAt: temporary)
        case .missing: try manager.moveItem(at: temporary, to: output)
        default: throw CocoaError(.fileWriteNoPermission)
        }
        return output
    }
}
