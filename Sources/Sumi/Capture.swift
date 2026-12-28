import AppKit
import AVFoundation
import ScreenCaptureKit

enum CaptureMode: String, CaseIterable {
    case region, window, display
}

enum CaptureGeometry {
    static func region(from start: CGPoint, to end: CGPoint, within bounds: CGRect) -> CGRect {
        CGRect(
            x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y
        ).standardized.integral.intersection(bounds)
    }

    static func displayOrigin(_ frame: CGRect, primary: CGRect) -> CGPoint {
        CGPoint(x: frame.minX, y: primary.maxY - frame.maxY)
    }

    // Keep stills at native resolution. H.264 requires even dimensions within the encoder limits.
    static func outputSize(_ size: CGSize, pixels: CGFloat, video: Bool) -> CGSize {
        let scale = video ? min(pixels, 3840 / max(size.width, size.height), 2160 / min(size.width, size.height)) : pixels
        func dimension(_ value: CGFloat) -> Int {
            let count = Int((value * scale).rounded())
            return video ? max(2, count - count % 2) : max(1, count)
        }
        return CGSize(width: dimension(size.width), height: dimension(size.height))
    }
}

private enum CaptureError: LocalizedError {
    case busy, unavailable, microphone, timeout, interrupted, invalidFile

    var errorDescription: String? {
        switch self {
        case .busy: return "Finish the current capture first."
        case .unavailable: return "The selected screen or window is no longer available."
        case .microphone: return "Enable microphone access in System Settings and connect an input device."
        case .timeout: return "The recording did not finish saving in time."
        case .interrupted: return "Screen recording ended unexpectedly."
        case .invalidFile: return "The recording contains no playable video."
        }
    }
}

@MainActor
final class CaptureEngine: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    // ScreenCaptureKit holds this color through an unowned reference.
    private static let clearBackground = CGColor(gray: 0, alpha: 0)
    private var selecting = false
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var destination: URL?
    private var completion: CheckedContinuation<Void, Error>?
    private var watchdog: Task<Void, Never>?
    private(set) var lastMode = CaptureMode.display
    private(set) var lastScreen: NSScreen?
    var onFailure: ((Error) -> Void)?

    func screenshot(_ mode: CaptureMode) async throws -> CGImage {
        guard !selecting, stream == nil else { throw CaptureError.busy }
        selecting = true
        defer { selecting = false }
        let (filter, config) = try await prepare(mode, video: false)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    func start(_ mode: CaptureMode, url: URL, systemAudio: Bool, microphone: Bool) async throws {
        guard !selecting, stream == nil else { throw CaptureError.busy }
        selecting = true
        defer { selecting = false }
        if microphone {
            guard await AVCaptureDevice.requestAccess(for: .audio),
                  AVCaptureDevice.default(for: .audio) != nil else { throw CaptureError.microphone }
        }
        let (filter, config) = try await prepare(mode, video: true)
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = microphone
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)

        let settings = SCRecordingOutputConfiguration()
        settings.outputURL = url
        settings.videoCodecType = .h264
        settings.outputFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let writer = SCRecordingOutput(configuration: settings, delegate: self)
        let session = SCStream(filter: filter, configuration: config, delegate: self)
        try session.addRecordingOutput(writer)
        stream = session
        output = writer
        destination = url
        do {
            try await session.startCapture()
            guard stream === session else { throw CaptureError.interrupted }
        } catch {
            if stream === session { reset() }
            throw error
        }
    }

    func stop() async throws {
        guard !selecting, let session = stream, let url = destination, completion == nil else {
            throw CaptureError.busy
        }
        // The file only becomes usable after the recording output delegate confirms finalization.
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            watchdog = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard self?.stream === session else { return }
                self?.fail(CaptureError.timeout)
            }
            Task { [weak self] in
                do {
                    try await session.stopCapture()
                } catch {
                    if self?.stream === session { self?.fail(error) }
                }
            }
        }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty, try await asset.load(.isPlayable) else { throw CaptureError.invalidFile }
    }

    private func reset() {
        watchdog?.cancel()
        watchdog = nil
        stream = nil
        output = nil
        destination = nil
        completion = nil
    }

    private func fail(_ error: Error) {
        let pending = completion
        let active = stream
        reset()
        if let active { Task { try? await active.stopCapture() } }
        if let pending {
            pending.resume(throwing: error)
        } else if !selecting {
            onFailure?(error)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if self.stream === stream { self.fail(error) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            if self.output === recordingOutput { self.fail(error) }
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        // The caller tracks the start of the stream. Only finalization needs a continuation.
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard self.output === recordingOutput else { return }
            guard let pending = self.completion else {
                self.fail(CaptureError.interrupted)
                return
            }
            self.reset()
            pending.resume()
        }
    }

    private func prepare(_ mode: CaptureMode, video: Bool) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ordered = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let rows = ordered as? [[String: Any]] ?? []
        let ids = rows.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        let windows = content.windows.filter {
            $0.owningApplication?.processID != ownPID && $0.windowLayer == 0 &&
                $0.frame.width > 1 && $0.frame.height > 1
        }.sorted {
            order[$0.windowID, default: Int.max] < order[$1.windowID, default: Int.max]
        }
        let selection: Selection
        if mode == .display {
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else {
                throw CaptureError.unavailable
            }
            selection = Selection(screen: screen)
        } else {
            selection = try await CapturePicker(windows: windows, mode: mode).pick()
        }
        try Task.checkCancellation()
        let config = SCStreamConfiguration()
        config.showsCursor = video
        let filter: SCContentFilter
        let size: CGSize
        if let window = selection.window {
            filter = SCContentFilter(desktopIndependentWindow: window)
            config.ignoreShadowsSingleWindow = true
            config.backgroundColor = Self.clearBackground
            config.shouldBeOpaque = video
            size = filter.contentRect.size
        } else {
            let number = selection.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            guard let number, let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
                throw CaptureError.unavailable
            }
            let excluded = content.applications.filter { $0.processID == ownPID }
            filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            filter.includeMenuBar = true
            if let region = selection.region { config.sourceRect = region }
            size = selection.region?.size ?? filter.contentRect.size
        }
        let pixels = CGFloat(filter.pointPixelScale)
        guard size.width > 0, size.height > 0, pixels > 0 else { throw CaptureError.unavailable }
        let outputSize = CaptureGeometry.outputSize(size, pixels: pixels, video: video)
        config.width = Int(outputSize.width)
        config.height = Int(outputSize.height)
        lastMode = selection.window == nil ? mode : .window
        lastScreen = selection.screen
        return (filter, config)
    }
}

private struct Selection {
    let screen: NSScreen
    var window: SCWindow?
    var region: CGRect?
}

@MainActor
private final class CapturePicker: NSObject {
    let windows: [SCWindow]
    private(set) var mode: CaptureMode
    private var panels: [NSPanel] = []
    private var continuation: CheckedContinuation<Selection, Error>?

    init(windows: [SCWindow], mode: CaptureMode) {
        self.windows = windows
        self.mode = mode
    }

    func pick() async throws -> Selection {
        guard !NSScreen.screens.isEmpty else { throw CaptureError.unavailable }
        defer {
            NotificationCenter.default.removeObserver(self)
            panels.forEach { $0.orderOut(nil) }
            panels.removeAll()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                continuation = result
                NotificationCenter.default.addObserver(
                    self, selector: #selector(displaysChanged(_:)),
                    name: NSApplication.didChangeScreenParametersNotification, object: nil
                )
                for screen in NSScreen.screens {
                    let panel = SelectionPanel(
                        contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false
                    )
                    panel.setFrame(screen.frame, display: false)
                    panel.level = .screenSaver
                    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    panel.isOpaque = false
                    panel.backgroundColor = .clear
                    panel.hasShadow = false
                    panel.hidesOnDeactivate = false
                    panel.acceptsMouseMovedEvents = true
                    let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
                    view.targetScreen = screen
                    view.picker = self
                    panel.contentView = view
                    panels.append(panel)
                    panel.orderFrontRegardless()
                    if screen.frame.contains(NSEvent.mouseLocation) { panel.makeKey() }
                    panel.makeFirstResponder(view)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func toggleMode() {
        mode = mode == .window ? .region : .window
        panels.forEach { $0.contentView?.needsDisplay = true }
    }

    @objc private func displaysChanged(_ notification: Notification) { cancel() }

    func cancel() {
        continuation?.resume(throwing: CancellationError())
        continuation = nil
    }

    func finish(_ selection: Selection) {
        continuation?.resume(returning: selection)
        continuation = nil
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    weak var picker: CapturePicker?
    var targetScreen: NSScreen?
    private var anchor: CGPoint?
    private var dragRect: CGRect?
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: picker?.cancel()
        case 49 where anchor == nil && !event.isARepeat: picker?.toggleMode()
        default: break
        }
    }

    override func rightMouseDown(with event: NSEvent) { picker?.cancel() }
    override func mouseMoved(with event: NSEvent) { needsDisplay = true }

    // ScreenCaptureKit uses global top-left coordinates. The primary display sets the vertical origin.
    private var displayOrigin: CGPoint {
        guard let screen = targetScreen, let primary = NSScreen.screens.first else { return .zero }
        return CaptureGeometry.displayOrigin(screen.frame, primary: primary.frame)
    }

    private var hovered: SCWindow? {
        let mouse = NSEvent.mouseLocation
        guard targetScreen?.frame.contains(mouse) == true, let primary = NSScreen.screens.first else { return nil }
        let point = CGPoint(x: mouse.x, y: primary.frame.maxY - mouse.y)
        return picker?.windows.first { $0.frame.contains(point) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        if picker?.mode == .region {
            anchor = convert(event.locationInWindow, from: nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let end = convert(event.locationInWindow, from: nil)
        dragRect = CaptureGeometry.region(from: anchor, to: end, within: bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let screen = targetScreen else { return }
        if picker?.mode == .window {
            if let hovered { picker?.finish(Selection(screen: screen, window: hovered)) }
            return
        }
        mouseDragged(with: event)
        anchor = nil
        guard let dragRect, dragRect.width >= 2, dragRect.height >= 2 else { return }
        picker?.finish(Selection(screen: screen, region: dragRect))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()
        let isWindow = picker?.mode == .window
        let rect = isWindow ? hovered?.frame.offsetBy(dx: -displayOrigin.x, dy: -displayOrigin.y) : dragRect
        if let rect, !rect.isEmpty {
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            NSColor.white.setStroke()
            NSBezierPath(rect: rect).stroke()
        }
        let message = isWindow ? "Click a window  ·  Space for region  ·  Esc to cancel" :
            "Drag to capture  ·  Space for window  ·  Esc to cancel"
        let text = NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let origin = CGPoint(x: bounds.midX - text.size().width / 2, y: 54)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: CGRect(origin: origin, size: text.size()).insetBy(dx: -14, dy: -8),
                     xRadius: 12, yRadius: 12).fill()
        text.draw(at: origin)
    }
}
