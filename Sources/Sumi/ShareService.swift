import AppKit
import UniformTypeIdentifiers

/// Every destination gets a single, consistent edit revision, including after a save panel.
@MainActor
final class ShareService: ObservableObject {
    @Published private(set) var active = Set<String>()

    func share(_ clip: Clip, copy: Bool) async throws {
        guard active.insert(clip.id).inserted else { return }
        defer { active.remove(clip.id) }
        let revision = try clip.revision()
        let destination: URL?
        if copy {
            destination = nil
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = clip.video ? [.mpeg4Movie] : [.png]
            panel.nameFieldStringValue = clip.output.lastPathComponent
            NSApp.activate()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try clip.checkRevision(revision)
            try clip.checkedExportDestination(url)
            destination = url
        }

        let file = try await clip.render()
        try clip.checkRevision(revision)
        if let destination {
            try await Self.publish(file, to: destination, clip: clip, revision: revision)
        } else {
            let board = NSPasteboard.general
            let success: Bool
            if clip.video {
                board.clearContents()
                success = board.writeObjects([file as NSURL])
            } else {
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                board.clearContents()
                success = board.setData(data, forType: .png)
            }
            if !success { throw CocoaError(.fileWriteUnknown) }
        }
    }

    nonisolated static func publish(_ file: URL, to destination: URL, clip: Clip, revision: Data?) async throws {
        try clip.checkedExportDestination(destination)
        let fm = FileManager.default
        let temp = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.copyItem(at: file, to: temp)
        defer { try? fm.removeItem(at: temp) }
        try clip.checkedExportDestination(destination)
        try clip.checkRevision(revision)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: destination)
        }
    }
}
