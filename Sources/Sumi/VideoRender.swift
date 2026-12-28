import AVFoundation
import CoreGraphics
import CoreImage

enum VideoRender {
    static func duration(_ url: URL) async throws -> Double {
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw VideoIssue.invalidFile }
        return seconds
    }

    static func composition(source: URL, plan: VideoPlan, exporting: Bool = false) async throws -> (AVComposition, AVVideoComposition?) {
        try Task.checkCancellation()
        let input = AVURLAsset(url: source)
        let duration = try await input.load(.duration)
        let ranges = try plan.ranges(duration: duration.seconds)
        let timeline = AVMutableComposition()
        var cursor = CMTime.zero
        for range in ranges {
            try Task.checkCancellation()
            let start = CMTime(seconds: range.lowerBound, preferredTimescale: 60000)
            let end = range.upperBound == duration.seconds ? duration : CMTime(seconds: range.upperBound, preferredTimescale: 60000)
            let segment = CMTimeRange(start: start, end: end)
            try await timeline.insertTimeRange(segment, of: input, at: cursor)
            cursor = CMTimeAdd(cursor, segment.duration)
        }
        guard let track = try await timeline.loadTracks(withMediaType: .video).first else { throw VideoIssue.invalidFile }
        let size = try await track.load(.naturalSize)
        guard size.width > 0, size.height > 0 else { throw VideoIssue.invalidFile }
        try Task.checkCancellation()
        // Keep the timeline edits, including cuts, but avoid a per-frame filter
        // callback when no pixels change. Sumi records native, upright H.264.
        if plan.aspect == .original, plan.padding == 0, plan.radius == 0,
           plan.cropX == 0, plan.cropY == 0, plan.zoom == 1, plan.caption.isEmpty {
            return (timeline, nil)
        }
        let renderer = VideoFrame(plan: plan, size: size, exporting: exporting)
        let effects = try await AVMutableVideoComposition.videoComposition(with: timeline, applyingCIFiltersWithHandler: { request in
            let result = renderer.render(request.sourceImage, at: request.compositionTime.seconds)
            request.finish(with: result, context: nil)
        })
        effects.renderSize = renderer.canvas.size
        effects.frameDuration = CMTime(value: 1, timescale: 30)
        return (timeline, effects)
    }

    static func export(source: URL, edits: URL, to destination: URL) async throws {
        let duration = try await VideoRender.duration(source)
        let plan = try VideoPlan.read(edits, duration: duration)
        try await export(source: source, plan: plan, to: destination)
    }

    static func export(
        source: URL,
        plan: VideoPlan,
        to destination: URL,
        progress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws {
        guard destination.standardizedFileURL != source.standardizedFileURL else { throw VideoIssue.exportFailed }
        let (timeline, effects) = try await composition(source: source, plan: plan, exporting: true)
        guard let session = AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetHighestQuality)
        else { throw VideoIssue.exportFailed }
        session.videoComposition = effects
        let manager = FileManager.default
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? manager.removeItem(at: temporary) }
        let updates = session.states(updateInterval: 0.2)
        let monitor = Task {
            guard let progress else { return }
            for await state in updates {
                guard !Task.isCancelled else { return }
                if case let .exporting(value) = state {
                    await progress(min(0.99, max(0, value.fractionCompleted)))
                }
            }
        }
        defer { monitor.cancel() }
        try Task.checkCancellation()
        try await session.export(to: temporary, as: .mp4)
        monitor.cancel()
        _ = try await duration(temporary)
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: destination)
        }
        await progress?(1)
    }
}
