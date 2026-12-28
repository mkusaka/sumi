import SwiftUI

@MainActor
final class WindowRegistry: NSObject {
    private var windows: [String: NSWindow] = [:]

    func contains(_ id: String) -> Bool { windows[id] != nil }

    func show<V: View>(_ id: String, _ name: String, _ width: CGFloat, _ height: CGFloat, _ view: V) {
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
