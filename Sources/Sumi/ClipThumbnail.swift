import AVFoundation
import ImageIO
import SwiftUI

/// History thumbnails always use the project revision visible to the editor.
struct ClipThumbnail: View {
    let clip: Clip

    var body: some View {
        let revision = try? clip.edits.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        ThumbnailView(clip: clip)
            .id(revision)
            .id(clip.id)
    }
}

private struct ThumbnailView: View {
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
        .accessibilityHidden(true)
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
private actor ThumbnailLoader {
    static let shared = ThumbnailLoader()

    static func load(_ clip: Clip) async throws -> (image: CGImage, seconds: Double?) {
        try await shared.read(clip)
    }

    private func read(_ clip: Clip) async throws -> (CGImage, Double?) {
        try Task.checkCancellation()
        let edited = FileManager.default.fileExists(atPath: clip.edits.path)
        if clip.video {
            let asset: AVAsset
            let effects: AVVideoComposition?
            if edited {
                let duration = try await VideoRender.duration(clip.source)
                let plan = try VideoPlan.read(clip.edits, duration: duration)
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
        if edited {
            let image = try ImageRender.render(source: clip.source, edits: clip.edits)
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
