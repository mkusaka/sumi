import Carbon.HIToolbox
import SwiftUI

enum ModifierPreset: String, CaseIterable, Codable {
    case controlShift = "⌃⇧"
    case commandShift = "⌘⇧"
    case controlOption = "⌃⌥"
    case commandOptionShift = "⌘⌥⇧"

    var mask: UInt32 {
        switch self {
        case .controlShift: return UInt32(controlKey | shiftKey)
        case .commandShift: return UInt32(cmdKey | shiftKey)
        case .controlOption: return UInt32(controlKey | optionKey)
        case .commandOptionShift: return UInt32(cmdKey | optionKey | shiftKey)
        }
    }
}

struct Shortcut: Hashable, Codable {
    let modifiers: ModifierPreset
    let digit: Int

    static let codes = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ]

    static func profile(standard: Bool, stored: Data?) -> [Shortcut] {
        let defaults = (2 ... 6).map { Shortcut(modifiers: .controlShift, digit: $0) }
        if standard { return (2 ... 6).map { Shortcut(modifiers: .commandShift, digit: $0) } }
        guard let data = stored,
              let saved = try? JSONDecoder().decode([Shortcut].self, from: data),
              saved.count == defaults.count, Set(saved).count == saved.count,
              saved.allSatisfy({ Shortcut.codes.indices.contains($0.digit) }) else { return defaults }
        return saved
    }

    var label: String { modifiers.rawValue + String(digit) }
}

private enum ShortcutError: LocalizedError {
    case handler
    case duplicate
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .handler: return "Could not install the keyboard shortcut handler."
        case .duplicate: return "Choose a different shortcut for each action."
        case let .unavailable(label): return "Could not register \(label). Check for conflicts in Keyboard settings."
        }
    }
}

@MainActor
final class Hotkeys {
    private static let signature: UInt32 = 0x53756D69
    private var handler: EventHandlerRef?
    private var registrations: [Shortcut: EventHotKeyRef] = [:]
    private var commands: [UInt32: Int] = [:]
    private var action: ((Int) -> Void)?

    deinit {
        for reference in registrations.values { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(standard: Bool, action: @escaping (Int) -> Void) throws {
        try register(Self.load(standard: standard), action: action)
    }

    fileprivate static func load(standard: Bool) -> [Shortcut] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-SumiDeviceTest") {
            return Shortcut.profile(standard: false, stored: nil)
        }
        #endif
        return Shortcut.profile(standard: standard, stored: UserDefaults.standard.data(forKey: "customShortcuts"))
    }

    fileprivate func register(_ shortcuts: [Shortcut], action: @escaping (Int) -> Void) throws {
        guard Set(shortcuts).count == shortcuts.count else { throw ShortcutError.duplicate }
        if handler == nil { try installHandler() }

        // Keep the last working set active until every new binding has succeeded.
        var added: [Shortcut: EventHotKeyRef] = [:]
        var nextCommands: [UInt32: Int] = [:]
        for (index, shortcut) in shortcuts.enumerated() {
            let identifier = shortcut.modifiers.mask << 8 | UInt32(shortcut.digit)
            nextCommands[identifier] = index + 2
            guard registrations[shortcut] == nil else { continue }
            let hotKey = EventHotKeyID(signature: Self.signature, id: identifier)
            var reference: EventHotKeyRef?
            let result = RegisterEventHotKey(
                UInt32(Shortcut.codes[shortcut.digit]), shortcut.modifiers.mask, hotKey,
                GetApplicationEventTarget(), 0, &reference
            )
            guard result == noErr, let reference else {
                for value in added.values { UnregisterEventHotKey(value) }
                throw ShortcutError.unavailable(shortcut.label)
            }
            added[shortcut] = reference
        }
        for (shortcut, reference) in registrations where !shortcuts.contains(shortcut) {
            UnregisterEventHotKey(reference)
        }
        registrations = registrations.filter { shortcuts.contains($0.key) }
        registrations.merge(added) { _, new in new }
        commands = nextCommands
        self.action = action
    }

    private func installHandler() throws {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID(signature: 0, id: 0)
            let result = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &key
            )
            guard result == noErr else { return result }
            return MainActor.assumeIsolated {
                let owner = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
                guard key.signature == Hotkeys.signature, let command = owner.commands[key.id] else {
                    return OSStatus(eventNotHandledErr)
                }
                owner.action?(command)
                return OSStatus(noErr)
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw ShortcutError.handler }
    }
}

@MainActor
struct HotkeySettings: View {
    let hotkeys: Hotkeys
    let action: (Int) -> Void
    @AppStorage("standard") private var standard = false
    @State private var shortcuts = Hotkeys.load(standard: false)
    @State private var message: String?
    private let labels = ["Toggle recording", "Capture display", "Capture region", "Capture panel", "History"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Use Command–Shift shortcuts (2–6)", isOn: Binding(
                get: { standard },
                set: { value in
                    do {
                        try hotkeys.register(standard: value, action: action)
                        standard = value
                        message = nil
                    } catch { message = error.localizedDescription }
                }
            ))
            Text("First disable conflicting shortcuts in System Settings → Keyboard → Keyboard Shortcuts → Screenshots. Re-enable them there to restore macOS defaults.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(labels.indices, id: \.self) { index in
                HStack {
                    Text(labels[index])
                    Spacer()
                    if standard {
                        Text("⌘⇧\(index + 2)")
                    } else {
                        Picker(labels[index], selection: Binding(
                            get: { shortcuts[index].modifiers },
                            set: { apply(index, Shortcut(modifiers: $0, digit: shortcuts[index].digit)) }
                        )) {
                            ForEach(ModifierPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().frame(width: 90)
                        Picker("Digit", selection: Binding(
                            get: { shortcuts[index].digit },
                            set: { apply(index, Shortcut(modifiers: shortcuts[index].modifiers, digit: $0)) }
                        )) {
                            ForEach(0 ..< 10, id: \.self) { Text(String($0)).tag($0) }
                        }.labelsHidden().frame(width: 60)
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.red).font(.caption) }
        }
    }

    private func apply(_ index: Int, _ shortcut: Shortcut) {
        var next = shortcuts
        next[index] = shortcut
        do {
            let data = try JSONEncoder().encode(next)
            try hotkeys.register(next, action: action)
            UserDefaults.standard.set(data, forKey: "customShortcuts")
            shortcuts = next
            message = nil
        } catch { message = error.localizedDescription }
    }
}
