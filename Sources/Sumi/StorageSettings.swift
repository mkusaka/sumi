import SwiftUI

struct StorageItem: Identifiable {
    let clip: Clip
    let bytes: Int64
    var id: String { clip.id }

    static func measure(_ clips: [Clip]) async throws -> [StorageItem] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        var result: [StorageItem] = []
        for clip in clips {
            try Task.checkCancellation()
            let directory = try clip.folder.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard directory.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            let files = try FileManager.default.contentsOfDirectory(at: clip.folder, includingPropertiesForKeys: Array(keys))
            var bytes: Int64 = 0
            for file in files {
                let info = try file.resourceValues(forKeys: keys)
                if info.isRegularFile == true, info.isSymbolicLink != true {
                    bytes += Int64(info.fileSize ?? 0)
                }
            }
            result.append(StorageItem(clip: clip, bytes: bytes))
        }
        return result
    }
}

struct CleanupPlan {
    let items: [StorageItem]
    let total: Int64
    let removed: Int64

    init(_ storage: [StorageItem], before: Date?, target: Int64?) {
        let usage = storage.reduce(Int64(0)) { $0 + $1.bytes }
        var selected: [StorageItem] = []
        var remaining = usage
        let ordered = storage.sorted { a, b in
            a.clip.date == b.clip.date ? a.id < b.id : a.clip.date < b.clip.date
        }
        for item in ordered {
            let expired = before.map { item.clip.date < $0 } ?? false
            let overLimit = target.map { remaining > $0 } ?? false
            guard expired || overLimit else { break }
            selected.append(item)
            remaining -= item.bytes
        }
        total = usage
        items = selected
        removed = usage - remaining
    }
}

struct StorageSettings: View {
    @ObservedObject var app: SumiApp
    @Environment(\.dismiss) private var dismiss
    @State private var days = 0
    @State private var megabytes = 0
    @State private var storage: [StorageItem]?
    @State private var pending: [Clip] = []
    @State private var confirming = false
    @State private var failed = false
    @State private var reference = Date()

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Manage Storage").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let storage {
                let cutoff = days == 0 ? nil : reference.addingTimeInterval(-Double(days) * 86400)
                let limit: Int64? = megabytes == 0 ? nil : Int64(megabytes) * 1_000_000
                let plan = CleanupPlan(storage, before: cutoff, target: limit)
                Text("\(storage.count) captures · \(format(plan.total)) including local copies")
                Picker("Remove captures older than", selection: $days) {
                    Text("Off").tag(0)
                    ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
                }
                Picker("Reduce storage to", selection: $megabytes) {
                    Text("Off").tag(0)
                    ForEach([500, 1000, 5000, 10000], id: \.self) {
                        Text(format(Int64($0) * 1_000_000)).tag($0)
                    }
                }
                Text("Older captures are selected first. Nothing is removed automatically.")
                    .font(.callout).foregroundStyle(.secondary)
                List(plan.items) { item in
                    HStack {
                        Text(item.clip.video ? "Recording" : "Screenshot")
                        Text(item.clip.date.formatted())
                        Spacer()
                        Text(format(item.bytes)).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("\(plan.items.count) selected · \(format(plan.removed))")
                    Spacer()
                    Button("Delete Selected…", role: .destructive) {
                        pending = plan.items.map(\.clip)
                        confirming = true
                    }.disabled(plan.items.isEmpty)
                }
            } else if failed {
                Text("Could not measure all captures. Close this sheet and try again.")
            } else {
                ProgressView("Measuring captures…")
            }
        }
        .padding(20)
        .frame(width: 510, height: 400)
        .task(id: app.clips) {
            failed = false
            storage = nil
            do {
                let values = try await StorageItem.measure(app.clips)
                try Task.checkCancellation()
                reference = Date()
                storage = values
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .alert("Permanently delete \(pending.count) captures?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) { pending = [] }
            Button("Delete", role: .destructive) {
                app.removeClips(pending)
                pending = []
            }
        } message: {
            Text("This removes originals and edits. Files saved outside Sumi are unaffected.")
        }
    }
}
