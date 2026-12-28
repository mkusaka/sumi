import AVFoundation
import Foundation

extension Library {
    /// Run once at startup before enabling new recordings. Never modify invalid or ambiguous media.
    @MainActor
    func recoverPending() async throws -> [Clip] {
        let manager = FileManager.default
        let directories = pendingFolders
        var recovered: [Clip] = []
        for folder in directories {
            try Task.checkCancellation()
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let metadata = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]),
                  metadata.isDirectory == true, metadata.isSymbolicLink != true else { continue }
            let pending = folder.appendingPathComponent("pending.mp4")
            let clip = Clip(folder: folder, video: true, date: metadata.creationDate ?? Date())
            guard try EntryKind.read(clip.source) == .missing,
                  try EntryKind.read(folder.appendingPathComponent("original.png")) == .missing,
                  let file = try? pending.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  file.isRegularFile == true, file.isSymbolicLink != true else { continue }

            do {
                let movie = AVURLAsset(url: pending)
                guard try await movie.load(.isPlayable) else { continue }
                let duration = try await movie.load(.duration)
                guard duration.seconds.isFinite, duration.seconds > 0 else { continue }
                let tracks = try await movie.loadTracks(withMediaType: .video)
                guard !tracks.isEmpty else { continue }
                let generator = AVAssetImageGenerator(asset: movie)
                generator.maximumSize = CGSize(width: 160, height: 160)
                _ = try await generator.image(at: .zero)
            } catch {
                try Task.checkCancellation()
                continue
            }

            try Task.checkCancellation()
            // A move never overwrites a committed original. If indexing fails, the next launch rebuilds it.
            try manager.moveItem(at: pending, to: clip.source)
            try index(clip)
            recovered.append(clip)
        }
        return recovered.sorted { $0.date > $1.date }
    }
}
