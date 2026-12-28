import AVFoundation
import CoreGraphics
import SwiftUI

/// The scrubber uses edited time. Colored bars show the corresponding source ranges.
struct VideoTimeline: View {
    let plan: VideoPlan
    let duration: Double
    let player: AVPlayer?
    let seek: (Double) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Source").font(.caption)
                GeometryReader { geometry in
                    let scale = geometry.size.width / duration
                    ZStack(alignment: .leading) {
                        Capsule().fill(.secondary.opacity(0.18))
                        if let ranges = try? plan.ranges(duration: duration) {
                            ForEach(ranges.indices, id: \.self) { index in
                                let range = ranges[index]
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.accentColor)
                                    .frame(width: scale * (range.upperBound - range.lowerBound))
                                    .offset(x: scale * range.lowerBound)
                            }
                        }
                    }
                }.frame(height: 10)
                Text(clock(duration))
            }
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let current = player?.currentTime().seconds ?? 0
                let position = current.isFinite ? min(plan.outputDuration, max(0, current)) : 0
                HStack {
                    Text(clock(position))
                    Slider(value: Binding(get: { position }, set: seek), in: 0 ... plan.outputDuration)
                        .accessibilityIdentifier("video.scrub")
                        .accessibilityLabel("Edited playback position")
                    Text(clock(plan.outputDuration)).accessibilityIdentifier("video.length")
                }
            }
        }
        .font(.caption.monospacedDigit())
        .padding(12)
    }

    private func clock(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}
