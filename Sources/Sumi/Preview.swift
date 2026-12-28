import SumiCore
import AppKit
import AVFoundation
import ImageIO

@MainActor
final class Previews {
    private var panels: [PreviewPanel] = []

    func show(file: URL, screen: NSScreen?, defaults: UserDefaults, edit: @escaping () -> Void,
              copy: @escaping () -> Void, save: @escaping () -> Void) {
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = PreviewPanel(file: file, screen: screen, edit: edit, copy: copy, save: save)
        panel.corner = PreviewCorner(rawValue: defaults.string(forKey: "previewCorner") ?? "") ?? .bottomLeft
        panel.delay = defaults.object(forKey: "previewDelay") as? Int ?? 6
        panel.dismiss = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panel.orderOut(nil)
            self.panels.removeAll { $0 === panel }
            self.arrange()
        }
        panels.insert(panel, at: 0)
        if panels.count > 3 { panels.removeLast().orderOut(nil) }
        arrange()
        panel.orderFrontRegardless()
        panel.resumeCountdown()
    }

    func hideAll() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    private func arrange() {
        for (index, panel) in panels.enumerated() {
            let area = panel.targetScreen.visibleFrame
            let earlier = panels.prefix(index).filter { $0.targetScreen == panel.targetScreen }.count
            panel.setFrameOrigin(panel.corner.origin(in: area, size: panel.frame.size, index: earlier))
        }
    }
}

private final class PreviewPanel: NSPanel {
    var corner = PreviewCorner.bottomLeft
    var delay = 6
    let targetScreen: NSScreen
    var dismiss: () -> Void = {}
    private var countdown: Task<Void, Never>?
    private var dragging = false
    private let editAction: () -> Void
    private let copyAction: () -> Void
    private let saveAction: () -> Void

    init(file: URL, screen: NSScreen, edit: @escaping () -> Void,
         copy: @escaping () -> Void, save: @escaping () -> Void) {
        targetScreen = screen
        editAction = edit
        copyAction = copy
        saveAction = save
        let size = NSSize(width: 252, height: 184)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = "Sumi Preview"
        let card = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        card.material = .popover
        card.state = .active
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        contentView = card
        card.addTrackingArea(NSTrackingArea(rect: card.bounds,
                                            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                            owner: self, userInfo: nil))
        let thumb = PreviewThumbnail(frame: NSRect(x: 8, y: 40, width: 236, height: 136))
        thumb.file = file
        thumb.openEditor = { [weak self] in self?.edit() }
        thumb.setAccessibilityElement(true)
        thumb.setAccessibilityRole(.button)
        thumb.setAccessibilityIdentifier("thumbnail")
        thumb.setAccessibilityLabel("Open capture")
        thumb.dragState = { [weak self] active in
            guard let self else { return }
            self.dragging = active
            self.countdown?.cancel()
            if !active, !self.frame.contains(NSEvent.mouseLocation) { self.resumeCountdown() }
        }
        card.addSubview(thumb)
        thumb.load(file)
        let controls = NSStackView(frame: NSRect(x: 8, y: 6, width: 236, height: 30))
        controls.orientation = .horizontal
        controls.distribution = .fillEqually
        controls.spacing = 4
        for (label, symbol, action) in [
            ("Edit", "pencil", #selector(self.edit)),
            ("Copy", "doc.on.doc", #selector(self.copyCapture)),
            ("Save", "square.and.arrow.down", #selector(self.saveCapture)),
            ("Close", "xmark", #selector(self.closePreview))
        ] {
            let button = NSButton(title: label, target: self, action: action)
            button.bezelStyle = .rounded
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) {
                button.image = image
                button.imagePosition = .imageOnly
            }
            button.toolTip = label
            button.setAccessibilityLabel(label)
            controls.addArrangedSubview(button)
        }
        card.addSubview(controls)
    }

    @objc private func edit() {
        dismiss()
        editAction()
    }

    @objc private func copyCapture() { copyAction() }
    @objc private func saveCapture() { saveAction() }
    @objc private func closePreview() { dismiss() }

    func resumeCountdown() {
        countdown?.cancel()
        guard !dragging, delay > 0 else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == "-SumiUITest" || $0 == "-SumiDeviceTest" }) { return }
        #endif
        let seconds = delay
        countdown = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
                self?.dismiss()
            } catch {}
        }
    }

    override func mouseEntered(with event: NSEvent) { countdown?.cancel() }
    override func mouseExited(with event: NSEvent) { resumeCountdown() }
}

private final class PreviewThumbnail: NSView, NSDraggingSource {
    var dragState: (Bool) -> Void = { _ in }
    private var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        let rect = NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                          width: width, height: height)
        image.draw(in: rect)
    }

    var file: URL?
    var openEditor: () -> Void = {}
    private var down: NSEvent?

    func load(_ url: URL) {
        if url.pathExtension.lowercased() == "mp4" {
            image = NSImage(systemSymbolName: "film", accessibilityDescription: "Movie")
            Task { [weak self] in
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.maximumSize = CGSize(width: 472, height: 272)
                generator.appliesPreferredTrackTransform = true
                if let output = try? await generator.image(at: .zero) {
                    self?.image = NSImage(cgImage: output.image, size: .zero)
                }
                if let duration = try? await asset.load(.duration), duration.seconds.isFinite,
                   let self {
                    let seconds = Int(duration.seconds)
                    let badge = NSTextField(labelWithString: String(format: " %d:%02d ", seconds / 60, seconds % 60))
                    badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
                    badge.textColor = .white
                    badge.backgroundColor = .black.withAlphaComponent(0.7)
                    badge.drawsBackground = true
                    badge.sizeToFit()
                    badge.setFrameOrigin(NSPoint(x: self.bounds.maxX - badge.frame.width - 4, y: 4))
                    self.addSubview(badge)
                }
            }
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 472
            ]
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                image = NSImage(cgImage: thumbnail, size: .zero)
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        openEditor()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        down = event
        if event.clickCount == 2 { openEditor() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down, let file, let image else { return }
        let delta = event.locationInWindow
        guard hypot(delta.x - down.locationInWindow.x, delta.y - down.locationInWindow.y) > 3 else { return }
        self.down = nil
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        dragState(true)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        dragState(false)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
