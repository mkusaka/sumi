import ImageIO
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
final class SumiApp: NSObject, NSApplicationDelegate, ObservableObject {
    static func main() {
        let app = NSApplication.shared
        let delegate = SumiApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    let engine = CaptureEngine()
    let hotkeys = Hotkeys()
    let previews = Previews()
    private var status: NSStatusItem!
    private var library: Library!
    private var windows: [String: NSWindow] = [:]
    private var busy = false
    private var sharing = Set<String>()
    private var recording: Clip?
    @Published var started: Date?
    @Published var clips: [Clip] = []
    @Published var revision = 0
    var fixture = false
    var defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        var root = URL.applicationSupportDirectory.appendingPathComponent("Sumi")
        var testing = false
        #if DEBUG
        if let token = UserDefaults.standard.string(forKey: "SumiUITest") ?? UserDefaults.standard.string(forKey: "SumiDeviceTest"),
           let uuid = UUID(uuidString: token) {
            testing = true
            fixture = UserDefaults.standard.string(forKey: "SumiUITest") != nil
            // The UI runner has its own container. Use the unique directory it created for this launch.
            if let path = ProcessInfo.processInfo.environment["SUMI_TEST_LIBRARY"],
               URL(fileURLWithPath: path).lastPathComponent == uuid.uuidString {
                root = URL(fileURLWithPath: path, isDirectory: true)
            } else {
                root = FileManager.default.temporaryDirectory.appendingPathComponent(uuid.uuidString)
            }
            defaults = UserDefaults(suiteName: "test." + uuid.uuidString) ?? .standard
        }
        #endif
        if !testing && (NSClassFromString("XCTestCase") != nil ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil) { return }
        NSApp.setActivationPolicy(testing ? .regular : .accessory)
        do {
            library = try Library(root: root)
            clips = try library.list()
        } catch {
            showError(error)
            NSApp.terminate(nil)
            return
        }
        Task {
            do {
                busy = true
                defer { busy = false }
                let recovered = try await library.recoverPending()
                if !recovered.isEmpty { clips = try library.list() }
            } catch { showError(error) }
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(openMenu)
        updateStatus()
        engine.onFailure = { [weak self] error in
            self?.recording = nil
            self?.started = nil
            self?.updateStatus()
            self?.showError(error)
        }
        let main = NSMenu()
        let appMenu = NSMenu()
        main.addItem(withTitle: "Sumi", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "Quit Sumi", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        for (name, key) in [("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(name == "Select All" ? "selectAll:" : name.lowercased() + ":"), keyEquivalent: key)
        }
        NSApp.mainMenu = main
        if !fixture {
            do { try hotkeys.register(standard: defaults.bool(forKey: "standard"), action: performShortcut) }
            catch { showError(error) }
        }
        if testing || !defaults.bool(forKey: "welcomed") {
            history()
            defaults.set(true, forKey: "welcomed")
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recording != nil || busy || !sharing.isEmpty {
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }

    private func updateStatus() {
        status.button?.image = NSImage(systemSymbolName: started == nil ? "viewfinder" : "stop.circle.fill", accessibilityDescription: "Sumi")
        status.button?.title = started == nil ? "" : " Stop"
    }

    @objc private func openMenu() {
        if started != nil { stop(); return }
        let menu = NSMenu()
        for (tag, name) in [(4, "Capture Region"), (7, "Capture Window"), (3, "Capture Display"),
                            (8, "Record Region"), (9, "Record Window"), (2, "Record Display"),
                            (6, "History"), (10, "Settings"), (11, "Quit Sumi")] {
            if [8, 6, 11].contains(tag) { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: name, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
        }
        menu.popUp(positioning: nil, at: .zero, in: status.button)
    }

    @objc func menuAction(_ item: NSMenuItem) { performShortcut(item.tag) }

    func performShortcut(_ tag: Int) {
        switch tag {
        case 2: if started == nil { capture(.display, video: true) } else { stop() }
        case 3: capture(.display)
        case 4: capture(.region)
        case 5: openMenu()
        case 6: history()
        case 7: capture(.window)
        case 8: capture(.region, video: true)
        case 9: capture(.window, video: true)
        case 10: settings()
        case 11: NSApp.terminate(nil)
        default: break
        }
    }

    func capture(_ mode: CaptureMode, video: Bool = false) {
        guard !busy, recording == nil else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if video {
                    let clip = try library.create(video: true)
                    let pending = clip.folder.appendingPathComponent("pending.mp4")
                    try await engine.start(mode, url: pending, systemAudio: defaults.bool(forKey: "audio"),
                                           microphone: defaults.bool(forKey: "microphone"))
                    recording = clip
                    started = Date()
                    updateStatus()
                } else {
                    let image = try await engine.screenshot(mode)
                    try await persist(image, styled: engine.lastMode == .window)
                }
            } catch is CancellationError {} catch { showError(error) }
        }
    }

    func stop() {
        guard !busy, let clip = recording else { return }
        busy = true
        Task {
            defer { busy = false; recording = nil; started = nil; updateStatus() }
            do {
                try await engine.stop()
                try FileManager.default.moveItem(at: clip.folder.appendingPathComponent("pending.mp4"), to: clip.source)
                try await present(clip)
            } catch { showError(error) }
        }
    }

    #if DEBUG
    func syntheticMovie() {
        guard fixture else { return }
        Task {
            do {
                let clip = try library.create(video: true)
                try await VideoFixture.syntheticMovie(at: clip.source)
                try await present(clip)
            } catch { showError(error) }
        }
    }

    func synthetic() {
        guard fixture, let context = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        guard let image = context.makeImage() else { return }
        Task {
            do { try await persist(image, styled: true) } catch { showError(error) }
        }
    }
    #endif

    private func persist(_ image: CGImage, styled: Bool) async throws {
        let clip = try library.create(video: false)
        if styled && !defaults.bool(forKey: "plain") { try ImageRender.prepareWindow(edits: clip.edits) }
        try await Task.detached {
            let data = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(writer, image, nil)
            guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
            try (data as Data).write(to: clip.source, options: .atomic)
        }.value
        try await present(clip)
    }

    private func present(_ clip: Clip) async throws {
        try library.index(clip)
        clips.insert(clip, at: 0)
        let file = try await clip.render()
        previews.show(file: file, screen: engine.lastScreen, edit: { self.edit(clip) },
                      copy: { self.share(clip, copy: true) }, save: { self.share(clip, copy: false) })
    }

    func share(_ clip: Clip, copy: Bool) {
        guard sharing.insert(clip.id).inserted else { return }
        Task {
            defer { sharing.remove(clip.id) }
            do {
                let file = try await clip.render()
                if copy {
                    let board = NSPasteboard.general
                    board.clearContents()
                    if clip.video { board.writeObjects([file as NSURL]) }
                    else { board.setData(try Data(contentsOf: file), forType: .png) }
                } else {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = clip.video ? [.mpeg4Movie] : [.png]
                    panel.nameFieldStringValue = file.lastPathComponent
                    NSApp.activate()
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    guard !url.resolvingSymlinksInPath().path.hasPrefix(library.root.path + "/") else { throw CocoaError(.fileWriteNoPermission) }
                    let fm = FileManager.default
                    let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                    defer { try? fm.removeItem(at: temp) }
                    try fm.copyItem(at: file, to: temp)
                    if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) }
                    else { try fm.moveItem(at: temp, to: url) }
                }
            } catch { showError(error) }
        }
    }

    func delete(_ clip: Clip) {
        let alert = NSAlert()
        alert.messageText = "Delete this capture and all edits?"
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        removeClips([clip])
    }

    func removeClips(_ selection: [Clip]) {
        guard selection.allSatisfy({ windows[$0.id] == nil && !sharing.contains($0.id) }) else {
            let alert = NSAlert()
            alert.messageText = "Close the selected editors and wait for exports before removing captures."
            alert.runModal()
            return
        }
        previews.hideAll()
        do {
            for clip in selection { try library.delete(clip) }
            clips = try library.list()
        } catch {
            if let remaining = try? library.list() { clips = remaining }
            showError(error)
        }
    }

    func showError(_ error: Error) {
        NSApp.activate()
        NSAlert(error: error).runModal()
    }

    func history() { show("History", "Sumi", 740, 520, LibraryView(app: self)) }
    func settings() { show("Settings", "Settings", 540, 550, Preferences(app: self).defaultAppStorage(defaults)) }

    func edit(_ clip: Clip) {
        previews.hideAll()
        let saved = { self.revision += 1 }
        if clip.video {
            show(clip.id, "Edit Recording", 980, 670, VideoEditor(source: clip.source, edits: clip.edits, onSave: saved))
        } else {
            show(clip.id, "Edit Screenshot", 980, 670, ImageEditor(source: clip.source, edits: clip.edits, onSave: saved))
        }
    }

    private func show<V: View>(_ id: String, _ name: String, _ width: CGFloat, _ height: CGFloat, _ view: V) {
        NSApp.activate()
        if let existing = windows[id] { existing.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = name
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: width, height: height))
        window.center()
        windows[id] = window
        NotificationCenter.default.addObserver(self, selector: #selector(windowClosed(_:)),
                                               name: NSWindow.willCloseNotification, object: window)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func windowClosed(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        if let id = windows.first(where: { $0.value === window })?.key {
            windows.removeValue(forKey: id)
        }
    }
}
