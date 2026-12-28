import SumiCore
import SwiftUI
import ServiceManagement

struct LibraryView: View {
    @ObservedObject var app: SumiApp
    @State private var filter = 0
    private var visible: [Clip] {
        filter == 0 ? app.clips : app.clips.filter { $0.video == (filter == 2) }
    }

    var body: some View {
        let items = visible
        VStack(spacing: 0) {
            HStack {
                Text("History").font(.title2.bold())
                Spacer()
                Picker("Media", selection: $filter) {
                    Text("All").tag(0)
                    Text("Images").tag(1)
                    Text("Videos").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
                Button(action: app.settings) { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings").accessibilityIdentifier("settings")
            }.padding()
            Divider()
            HStack {
                #if DEBUG
                if app.fixture {
                    Button("Sample") { app.synthetic() }.accessibilityIdentifier("fixture")
                    Button("Movie") { app.syntheticMovie() }.accessibilityIdentifier("movie-fixture")
                }
                #endif
                if let date = app.started {
                    Text(date, style: .timer).monospacedDigit()
                    Button("Stop Recording", action: app.stop).accessibilityIdentifier("stop-recording")
                } else if app.session.phase != .idle {
                    ProgressView().controlSize(.small)
                    Text(app.session.phase == .finalizing ? "Saving recording…" : "Preparing capture…")
                } else {
                    ForEach(CaptureMode.allCases, id: \.rawValue) { mode in
                        Button(mode.rawValue.capitalized) { app.capture(mode) }
                    }
                    Menu("Record") {
                        ForEach(CaptureMode.allCases, id: \.rawValue) { mode in
                            Button(mode.rawValue.capitalized) { app.capture(mode, video: true) }
                        }
                    }.fixedSize()
                }
                Spacer()
                Text("\(items.count) items").foregroundStyle(.secondary)
            }.padding()
            List(items) { clip in
                HStack(spacing: 14) {
                    ClipThumbnail(clip: clip).id("\(clip.id)-\(app.revisions[clip.id, default: 0])")
                        .contentShape(Rectangle()).onTapGesture(count: 2) { app.edit(clip) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Open capture").accessibilityIdentifier("history-item")
                        .accessibilityAction { app.edit(clip) }
                    VStack(alignment: .leading) {
                        Text(clip.video ? "Recording" : "Screenshot").font(.headline)
                        Text(clip.date.formatted()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Edit") { app.edit(clip) }
                    Button("Copy") { app.share(clip, copy: true) }
                    Button("Save") { app.share(clip, copy: false) }
                    Button { app.delete(clip) } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Remove capture").accessibilityIdentifier("delete-item")
                }.padding(.vertical, 5).buttonStyle(.borderless)
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("No captures", systemImage: "viewfinder",
                                           description: Text("Select a capture mode above. Allow Screen Recording when prompted."))
                }
            }
        }.frame(minWidth: 650, minHeight: 380)
    }
}

struct Preferences: View {
    @ObservedObject var app: SumiApp
    @AppStorage("audio") private var audio = false
    @AppStorage("microphone") private var microphone = false
    @AppStorage("plain") private var plain = false
    @AppStorage("previewCorner") private var corner = PreviewCorner.bottomLeft.rawValue
    @AppStorage("previewDelay") private var delay = 6
    @State private var storage = false
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Recording") {
                Toggle("System audio", isOn: $audio).accessibilityIdentifier("audio")
                Toggle("Microphone", isOn: $microphone)
            }
            Section("General") {
                Button("Manage Storage") { storage = true }
                    .sheet(isPresented: $storage) { StorageSettings(app: app) }
                Toggle("Keep window screenshots unstyled", isOn: $plain)
                Toggle("Start at login", isOn: Binding(get: { login }, set: { value in
                    do {
                        if value { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        login = SMAppService.mainApp.status == .enabled
                    } catch { app.showError(error) }
                }))
                Text("Sumi keeps originals and edits locally until you remove them. Use opaque redaction before sharing sensitive information.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            PendingRecordings(app: app)
            Section("Preview") {
                Picker("Position", selection: $corner) {
                    Text("Bottom left").tag(PreviewCorner.bottomLeft.rawValue)
                    Text("Bottom right").tag(PreviewCorner.bottomRight.rawValue)
                    Text("Top left").tag(PreviewCorner.topLeft.rawValue)
                    Text("Top right").tag(PreviewCorner.topRight.rawValue)
                }
                Picker("Dismiss after", selection: $delay) {
                    Text("3 seconds").tag(3)
                    Text("6 seconds").tag(6)
                    Text("12 seconds").tag(12)
                    Text("Never").tag(0)
                }
            }
            Section("Shortcuts") {
                HotkeySettings(hotkeys: app.hotkeys, action: app.performShortcut)
            }
        }.formStyle(.grouped).frame(minWidth: 460, minHeight: 450)
    }
}
