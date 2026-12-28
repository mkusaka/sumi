import AppKit
import SwiftUI

struct PendingRecordings: View {
    @ObservedObject var app: SumiApp
    @State private var missing = false

    var body: some View {
        if !app.unrecovered.isEmpty {
            Section("Interrupted recordings") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Recordings awaiting recovery: \(app.unrecovered.count)")
                        .accessibilityIdentifier("recovery.count")
                    Text("Sumi kept the unfinished files and will retry when you reopen the app. They may be incomplete. Copy them before attempting repairs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(app.unrecovered.enumerated()), id: \.element) { index, file in
                        HStack {
                            Text("Recording \(index + 1)")
                            Spacer()
                            Button("Reveal in Finder") {
                                guard Self.canReveal(file) else {
                                    missing = true
                                    return
                                }
                                NSWorkspace.shared.activateFileViewerSelecting([file])
                            }
                            .accessibilityLabel("Reveal recording \(index + 1) in Finder")
                            .accessibilityIdentifier("recovery.reveal")
                        }
                    }
                }
                .alert("Recording unavailable", isPresented: $missing) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("This file may have been moved or recovered. Reopen Sumi to refresh the list.")
                }
            }
        }
    }

    nonisolated static func canReveal(_ file: URL) -> Bool {
        let folder = file.deletingLastPathComponent()
        return file.lastPathComponent == "pending.mp4"
            && UUID(uuidString: folder.lastPathComponent) != nil
            && (try? EntryKind.read(folder)) == .directory
            && (try? EntryKind.read(file)) == .file
    }
}
