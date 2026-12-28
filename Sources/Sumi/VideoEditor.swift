import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct VideoEditor: View {
    let source: URL
    let edits: URL
    let onSave: () -> Void

    @State private var duration = 0.0
    @State private var plan = VideoPlan(duration: 0)
    @State private var player: AVPlayer?
    @State private var poster: CGImage?
    @State private var timelineItem: AVPlayerItem?
    @State private var savedPlan: VideoPlan?
    @State private var progress = 0.0
    @State private var message = ""
    @State private var previewIssue = ""
    @State private var exportTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    preview
                    if duration > 0, (try? plan.ranges(duration: duration)) != nil {
                        VideoTimeline(plan: plan, duration: duration, player: player, seek: seek)
                            .disabled(timelineItem == nil)
                    }
                }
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
                try Task.checkCancellation()
                plan = try VideoPlan.read(edits, duration: length)
                savedPlan = plan
                duration = length
            } catch {
                message = error.localizedDescription
            }
        }
        .onChange(of: plan) {
            guard let savedPlan else { return }
            guard savedPlan != plan else {
                message = ""
                return
            }
            do {
                try save()
                message = "Saved automatically"
            } catch {
                player?.pause()
                message = "Not saved. " + error.localizedDescription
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
                    let length = try await asset.load(.duration)
                    try Task.checkCancellation()
                    if position.isNumeric, position < length {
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
                try Task.checkCancellation()
                previewIssue = ""
            } catch {
                if !Task.isCancelled {
                    previewIssue = savedPlan == plan ? error.localizedDescription : ""
                }
            }
        }
        .onDisappear {
            player?.pause()
            exportTask?.cancel()
        }
    }

    private var preview: some View {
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
    }

    private func seek(_ seconds: Double) {
        guard let timelineItem else { return }
        let playback = player ?? AVPlayer(playerItem: timelineItem)
        player = playback
        playback.pause()
        let time = CMTime(seconds: seconds, preferredTimescale: 60000)
        playback.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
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
                ProgressView(value: progress).frame(width: 116).accessibilityLabel("Export")
                Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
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
        try plan.save(to: edits, duration: duration)
        savedPlan = plan
        onSave()
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "Sumi.mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = plan
        progress = 0
        exportTask = Task {
            defer { exportTask = nil }
            do {
                try ExportPolicy.check(url, source: source)
                try save()
                message = "Exporting…"
                try await VideoRender.export(source: source, plan: snapshot, to: url) { fraction in
                    progress = max(progress, fraction)
                }
                message = "Exported " + url.lastPathComponent
            } catch {
                message = Task.isCancelled ? "Export cancelled" : error.localizedDescription
            }
        }
    }
}
