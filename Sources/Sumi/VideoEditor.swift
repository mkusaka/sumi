import AppKit
import AVFoundation
import AVKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

enum VideoIssue: LocalizedError {
    case invalidTime, invalidFile, unsupported, exportFailed

    var errorDescription: String? {
        switch self {
        case .invalidTime: return "Check the in and out points. Keep at least one frame."
        case .invalidFile: return "The recording has no playable video."
        case .unsupported: return "This project uses unsupported settings. The original is unchanged."
        case .exportFailed: return "Unable to create an MP4. Check your destination and free space."
        }
    }
}

struct VideoPlan: Codable, Equatable {
    enum Aspect: String, Codable, CaseIterable {
        case original = "Original"
        case wide = "16:9"
        case square = "1:1"
        case tall = "9:16"

        func canvas(_ size: CGSize) -> CGSize {
            switch self {
            case .original:
                return CGSize(width: max(2, floor(size.width / 2) * 2), height: max(2, floor(size.height / 2) * 2))
            case .wide: return CGSize(width: 1920, height: 1080)
            case .square: return CGSize(width: 1080, height: 1080)
            case .tall: return CGSize(width: 1080, height: 1920)
            }
        }
    }

    var version = 1
    var start = 0.0
    var end: Double
    var removeMiddle = false
    var cutIn = 0.0
    var cutOut = 0.0
    var aspect = Aspect.original
    var padding = 0.0
    var radius = 0.0
    var dark = false
    var cropX = 0.0
    var cropY = 0.0
    var caption = ""
    var effectStart = 0.0
    var effectEnd: Double
    var zoom = 1.0
    var focusX = 0.5
    var focusY = 0.5

    init(duration: Double) {
        end = duration
        cutIn = duration / 3
        cutOut = duration * 2 / 3
        effectEnd = duration
    }

    func ranges(duration: Double) throws -> [Range<Double>] {
        guard version == 1, (0 ... 0.25).contains(padding), (0 ... 0.2).contains(radius),
              (0 ... 0.45).contains(cropX), (0 ... 0.45).contains(cropY), (1 ... 4).contains(zoom),
              (0 ... 1).contains(focusX), (0 ... 1).contains(focusY), caption.count <= 200
        else { throw VideoIssue.unsupported }
        guard start >= 0, end <= duration, end - start >= 1 / 30,
              effectStart >= 0, effectStart < effectEnd, effectEnd <= duration
        else { throw VideoIssue.invalidTime }
        if !removeMiddle { return [start ..< end] }
        guard cutIn - start >= 1 / 30, cutIn < cutOut, end - cutOut >= 1 / 30
        else { throw VideoIssue.invalidTime }
        return [start ..< cutIn, cutOut ..< end]
    }

    // Effects are attached to source time, including when a cut precedes them.
    func sourceTime(_ output: Double) -> Double {
        start + output + (removeMiddle && output >= cutIn - start ? cutOut - cutIn : 0)
    }

    func magnification(at time: Double) -> Double {
        let ramp = min(0.35, (effectEnd - effectStart) / 2)
        guard ramp > 0 else { return 1 }
        let fraction = max(0, min(1, min(time - effectStart, effectEnd - time) / ramp))
        return 1 + (zoom - 1) * fraction * fraction * (3 - 2 * fraction)
    }

    static func read(_ file: URL, duration: Double) throws -> Self {
        guard FileManager.default.fileExists(atPath: file.path) else { return Self(duration: duration) }
        let plan = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        _ = try plan.ranges(duration: duration)
        return plan
    }
}

private struct VideoFrame {
    let plan: VideoPlan
    let canvas: CGRect
    let caption: CIImage?

    init(plan: VideoPlan, size: CGSize) {
        self.plan = plan
        canvas = CGRect(origin: .zero, size: plan.aspect.canvas(size))
        let label = NSAttributedString(string: plan.caption, attributes: [
            .font: NSFont.systemFont(ofSize: max(12, canvas.height * 0.045), weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        caption = plan.caption.isEmpty ? nil : CIFilter(
            name: "CIAttributedTextImageGenerator",
            parameters: ["inputText": label, "inputScaleFactor": 1]
        )?.outputImage
    }

    func render(_ frame: CIImage, at output: Double) -> CIImage {
        let time = plan.sourceTime(output)
        let source = frame.extent.insetBy(dx: frame.extent.width * plan.cropX, dy: frame.extent.height * plan.cropY)
        let area = canvas.insetBy(dx: canvas.width * plan.padding, dy: canvas.height * plan.padding)
        let fit = min(area.width / source.width, area.height / source.height)
        let width = source.width * fit
        let height = source.height * fit
        let box = CGRect(x: canvas.midX - width / 2, y: canvas.midY - height / 2, width: width, height: height)
        let zoom = plan.magnification(at: time)
        let x = box.minX - width * (zoom - 1) * plan.focusX
        let y = box.minY - height * (zoom - 1) * (1 - plan.focusY)
        let transform = CGAffineTransform(translationX: x, y: y)
            .scaledBy(x: fit * zoom, y: fit * zoom)
            .translatedBy(x: -source.minX, y: -source.minY)
        let fill = plan.dark ? CIColor(red: 0.08, green: 0.09, blue: 0.12) : CIColor(red: 0.91, green: 0.93, blue: 0.96)
        var backdrop = CIImage(color: fill).cropped(to: canvas)
        var image = frame.transformed(by: transform).cropped(to: box)
        if plan.radius > 0 || plan.padding > 0 {
            let unit = min(width, height)
            if let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: box), "inputRadius": unit * plan.radius, "inputColor": CIColor.white
            ])?.outputImage {
                let clear = CIImage(color: .clear).cropped(to: canvas)
                image = image.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: clear
                ])
                if plan.padding > 0 {
                    let shadow = mask.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.32)
                    ]).applyingGaussianBlur(sigma: unit * 0.018)
                        .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.012))
                    backdrop = shadow.composited(over: backdrop)
                }
            }
        }
        var result = image.composited(over: backdrop)
        if let caption, time >= plan.effectStart, time < plan.effectEnd, caption.extent.width > 0 {
            let scale = min(1, canvas.width * 0.85 / caption.extent.width)
            let text = caption.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let positioned = text.transformed(by: CGAffineTransform(
                translationX: canvas.midX - text.extent.midX, y: canvas.height * 0.08 - text.extent.minY
            ))
            let plate = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.72))
                .cropped(to: positioned.extent.insetBy(dx: -12, dy: -6))
            result = positioned.composited(over: plate.composited(over: result))
        }
        return result.cropped(to: canvas)
    }
}

enum VideoRender {
    static func duration(_ url: URL) async throws -> Double {
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw VideoIssue.invalidFile }
        return seconds
    }

    static func composition(source: URL, plan: VideoPlan) async throws -> (AVComposition, AVVideoComposition) {
        let input = AVURLAsset(url: source)
        let duration = try await input.load(.duration)
        let ranges = try plan.ranges(duration: duration.seconds)
        let timeline = AVMutableComposition()
        for range in ranges {
            let start = CMTime(seconds: range.lowerBound, preferredTimescale: 60000)
            let end = range.upperBound == duration.seconds ? duration : CMTime(seconds: range.upperBound, preferredTimescale: 60000)
            try await timeline.insertTimeRange(CMTimeRange(start: start, end: end), of: input, at: timeline.duration)
        }
        guard let track = try await timeline.loadTracks(withMediaType: .video).first else { throw VideoIssue.invalidFile }
        let size = try await track.load(.naturalSize)
        guard size.width > 0, size.height > 0 else { throw VideoIssue.invalidFile }
        let renderer = VideoFrame(plan: plan, size: size)
        let effects = AVMutableVideoComposition(asset: timeline, applyingCIFiltersWithHandler: { request in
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

    static func export(source: URL, plan: VideoPlan, to destination: URL) async throws {
        guard destination.standardizedFileURL != source.standardizedFileURL else { throw VideoIssue.exportFailed }
        let (timeline, effects) = try await composition(source: source, plan: plan)
        guard let session = AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetHighestQuality)
        else { throw VideoIssue.exportFailed }
        session.videoComposition = effects
        let manager = FileManager.default
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? manager.removeItem(at: temporary) }
        try await session.export(to: temporary, as: .mp4)
        _ = try await duration(temporary)
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: destination)
        }
    }
}

struct VideoEditor: View {
    let source: URL
    let edits: URL
    let onSave: () -> Void

    @State private var duration = 0.0
    @State private var plan = VideoPlan(duration: 0)
    @State private var player: AVPlayer?
    @State private var poster: CGImage?
    @State private var timelineItem: AVPlayerItem?
    @State private var message = ""
    @State private var previewIssue = ""
    @State private var exportTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    Color.black
                    if let player {
                        VideoPlayer(player: player)
                    } else {
                        if let poster {
                            Image(decorative: poster, scale: 1).resizable().scaledToFit()
                        }
                        Button {
                            guard let timelineItem else { return }
                            let playback = AVPlayer(playerItem: timelineItem)
                            player = playback
                            playback.play()
                        } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 50))
                                .foregroundStyle(.white).shadow(radius: 3)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Play preview")
                        .disabled(timelineItem == nil)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("video.preview")
                .frame(minWidth: 360, minHeight: 300)
                Divider()
                inspector.frame(width: 300)
                    .disabled(duration == 0 || exportTask != nil)
            }
            Divider()
            actions.padding(12)
        }
        .frame(minWidth: 720, minHeight: 480)
        .task {
            do {
                let length = try await VideoRender.duration(source)
                plan = try VideoPlan.read(edits, duration: length)
                duration = length
            } catch {
                message = error.localizedDescription
            }
        }
        .task(id: plan) {
            guard duration > 0 else { return }
            let snapshot = plan
            do {
                try await Task.sleep(for: .milliseconds(180))
                let (asset, effects) = try await VideoRender.composition(source: source, plan: snapshot)
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: asset)
                item.videoComposition = effects
                timelineItem = item
                if let player {
                    let position = player.currentTime()
                    player.pause()
                    player.replaceCurrentItem(with: item)
                    if position.isNumeric, position < asset.duration {
                        _ = await player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                } else {
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.videoComposition = effects
                    generator.maximumSize = CGSize(width: 1280, height: 1280)
                    let frame = try await generator.image(at: .zero)
                    try Task.checkCancellation()
                    poster = frame.image
                }
                previewIssue = ""
            } catch {
                if !Task.isCancelled { previewIssue = error.localizedDescription }
            }
        }
        .onDisappear {
            player?.pause()
            exportTask?.cancel()
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Section("Trim · source seconds") {
                    control("In", $plan.start, 0 ... max(duration, 0.01))
                    control("Out", $plan.end, 0 ... max(duration, 0.01))
                    Toggle("Remove middle", isOn: $plan.removeMiddle)
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("video.cut")
                    if plan.removeMiddle {
                        control("From", $plan.cutIn, 0 ... duration)
                        control("To", $plan.cutOut, 0 ... duration)
                    }
                }
                Section("Frame") {
                    Picker("Canvas", selection: $plan.aspect) {
                        ForEach(VideoPlan.Aspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    control("Crop sides", $plan.cropX, 0 ... 0.45)
                    control("Crop ends", $plan.cropY, 0 ... 0.45)
                    control("Padding", $plan.padding, 0 ... 0.25)
                    control("Corners", $plan.radius, 0 ... 0.2)
                    Toggle("Dark background", isOn: $plan.dark)
                }
                Section("Callout · source seconds") {
                    TextField("Caption", text: $plan.caption)
                        .accessibilityIdentifier("video.caption")
                    control("Zoom", $plan.zoom, 1 ... 4)
                    if plan.zoom > 1 {
                        control("Focus X", $plan.focusX, 0 ... 1)
                        control("Focus Y", $plan.focusY, 0 ... 1)
                    }
                    if plan.zoom > 1 || !plan.caption.isEmpty {
                        control("From", $plan.effectStart, 0 ... duration)
                        control("To", $plan.effectEnd, 0 ... duration)
                    }
                }
            }.padding()
        }
    }

    private func control(_ label: String, _ value: Binding<Double>, _ limits: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).font(.caption).frame(width: 65, alignment: .leading)
            Slider(value: value, in: limits.upperBound > limits.lowerBound ? limits : 0 ... 1).accessibilityLabel(label)
            TextField(label, value: value, format: .number.precision(.fractionLength(0 ... 3)))
                .labelsHidden()
                .monospacedDigit()
                .frame(width: 68)
        }
    }

    private var actions: some View {
        HStack {
            Text(previewIssue.isEmpty ? message : previewIssue).font(.callout).lineLimit(3)
                .accessibilityIdentifier(message == "Edits saved" ? "video.saved" : "video.status")
            Spacer()
            if let exportTask {
                ProgressView().controlSize(.small)
                Button("Cancel Export") { exportTask.cancel() }
            } else {
                Group {
                    Button("Reset") { plan = VideoPlan(duration: duration) }
                    Button("Save Edits") {
                        do {
                            try save()
                            message = "Edits saved"
                        } catch {
                            message = error.localizedDescription
                        }
                    }.keyboardShortcut("s").accessibilityIdentifier("video.save")
                    Button("Export MP4…", action: export)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("video.export")
                }.disabled(duration == 0)
            }
        }
    }

    private func save() throws {
        _ = try plan.ranges(duration: duration)
        try JSONEncoder().encode(plan).write(to: edits, options: .atomic)
        onSave()
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "Sumi.mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = plan
        exportTask = Task {
            defer { exportTask = nil }
            do {
                try save()
                message = "Exporting…"
                try await VideoRender.export(source: source, plan: snapshot, to: url)
                message = "Exported " + url.lastPathComponent
            } catch {
                message = Task.isCancelled ? "Export cancelled" : error.localizedDescription
            }
        }
    }
}
