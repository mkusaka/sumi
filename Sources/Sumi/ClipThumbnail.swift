import AVFoundation
import ImageIO
import SwiftUI

/// LibraryView keys each row by capture and edit generation. Keep file I/O off the UI thread.
struct ClipThumbnail: View {
    let clip: Clip
    @State private var image: CGImage?
    @State private var duration: String?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable().scaledToFit()
            } else {
                Image(systemName: clip.video ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 110, height: 68)
        .overlay(alignment: .bottomTrailing) {
            if let duration {
                Text(duration)
                    .monospacedDigit().font(.caption2)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .task {
            do {
                let thumbnail = try await ThumbnailLoader.load(clip)
                try Task.checkCancellation()
                image = thumbnail.image
                if let seconds = thumbnail.seconds, seconds.isFinite, seconds >= 0, seconds < 1e9 {
                    let whole = Int(seconds.rounded())
                    duration = String(format: "%d:%02d", whole / 60, whole % 60)
                }
            } catch {
                // Never fall back to the original when an edit cannot be rendered.
                image = nil
            }
        }
    }
}

// Serialize full-resolution redaction renders to bound peak memory during scrolling.
actor ThumbnailLoader {
    static let shared = ThumbnailLoader()

    static func load(_ clip: Clip) async throws -> (image: CGImage, seconds: Double?) {
        try await shared.read(clip)
    }

    // Only keep reduced images in memory. Originals are immutable within a capture.
    private final class Entry {
        let revision: Data?
        let result: (CGImage, Double?)

        init(_ revision: Data?, _ result: (CGImage, Double?)) {
            self.revision = revision
            self.result = result
        }
    }

    private let cache = NSCache<NSURL, Entry>()

    init() {
        cache.countLimit = 128
        cache.totalCostLimit = 12 * 1024 * 1024
    }

    func invalidate(_ folders: [URL]) {
        for folder in folders { cache.removeObject(forKey: folder as NSURL) }
    }

    func read(_ clip: Clip) async throws -> (CGImage, Double?) {
        try Task.checkCancellation()
        let revision = try clip.revision()
        let key = clip.folder as NSURL
        if let entry = cache.object(forKey: key), entry.revision == revision {
            return entry.result
        }
        let result = try await decode(clip, revision: revision)
        try clip.checkRevision(revision)
        let cost = result.0.bytesPerRow * result.0.height + (revision?.count ?? 0)
        cache.setObject(Entry(revision, result), forKey: key, cost: cost)
        return result
    }

    private func decode(_ clip: Clip, revision: Data?) async throws -> (CGImage, Double?) {
        if clip.video {
            let asset: AVAsset
            let effects: AVVideoComposition?
            if let revision {
                let duration = try await VideoRender.duration(clip.source)
                let plan = try JSONDecoder().decode(VideoPlan.self, from: revision)
                _ = try plan.ranges(duration: duration)
                let result = try await VideoRender.composition(source: clip.source, plan: plan)
                asset = result.0
                effects = result.1
            } else {
                asset = AVURLAsset(url: clip.source)
                effects = nil
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.videoComposition = effects
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 220, height: 136)
            let duration = try await asset.load(.duration)
            let (image, _) = try await generator.image(at: .zero)
            return (image, duration.seconds)
        }
        if let revision {
            let recipe = try JSONDecoder().decode(ImageRecipe.self, from: revision)
            let image = try ImageRender.compose(ImageRender.original(clip.source), recipe: recipe)
            let scale = min(220 / CGFloat(image.width), 136 / CGFloat(image.height), 1)
            let width = max(1, Int(CGFloat(image.width) * scale))
            let height = max(1, Int(CGFloat(image.height) * scale))
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw CocoaError(.fileReadUnknown) }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let preview = context.makeImage() else { throw CocoaError(.fileReadUnknown) }
            return (preview, nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 220,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(clip.source as CFURL, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return (preview, nil)
    }
}
