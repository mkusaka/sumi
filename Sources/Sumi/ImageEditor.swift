import SwiftUI
import UniformTypeIdentifiers

struct ImageEditor: View {
    let source: URL
    let edits: URL
    let onSave: () -> Void

    @State private var original: EditorImage?
    @State private var preview: ImagePreview?
    @State private var recipe = ImageRecipe()
    @State private var past: [ImageRecipe] = []
    @State private var future: [ImageRecipe] = []
    @State private var tool = ImageTool.arrow
    @State private var ink = Ink.red
    @State private var width: CGFloat = 5
    @State private var caption = ""
    @State private var drag: [CGPoint] = []
    @State private var message: String?
    @State private var revision = 0
    @State private var exporting = false
    @State private var worker = ImageWorker()
    @AppStorage("image.framePresets") private var presets = Data()
    private enum Focus: Hashable { case canvas, caption }
    @FocusState private var focus: Focus?
    @State private var showPresets = false
    @State private var presetName = ""

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("Tool", selection: $tool) {
                    ForEach(ImageTool.allCases, id: \.self) { Text("\($0.rawValue)  (\($0.key.uppercased()))").tag($0) }
                }
                .fixedSize()
                .accessibilityIdentifier("image.tool")
                Picker("Ink", selection: $ink) {
                    ForEach(Ink.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .fixedSize()
                Stepper("Size \(Int(width))", value: $width, in: 1 ... 32)
                Spacer()
                Button("Undo") { undo() }.disabled(past.isEmpty || focus == .caption || showPresets).keyboardShortcut("z")
                    .accessibilityIdentifier("image.undo")
                Button("Redo") { redo() }.disabled(future.isEmpty || focus == .caption || showPresets).keyboardShortcut("z", modifiers: [.command, .shift])
                    .accessibilityIdentifier("image.redo")
                Button("Copy") { copy() }.disabled(preview == nil)
                    .accessibilityIdentifier("image.copy")
                Button("Export…") { export() }.disabled(preview == nil)
                    .accessibilityIdentifier("image.export")
            }
            if tool == .label {
                TextField("Enter text, then click the image", text: $caption)
                    .focused($focus, equals: .caption)
                    .onSubmit { focus = .canvas }
                    .accessibilityIdentifier("image.caption")
            }
            if tool == .blur || tool == .mosaic || tool == .cover {
                Text("Use Redact to hide sensitive details. History retains the original image.")
                    .font(.callout)
            }
            GeometryReader { proxy in
                if let preview = preview?.pixels, let original {
                    let scale = min(proxy.size.width / CGFloat(preview.width),
                                    proxy.size.height / CGFloat(preview.height))
                    let size = CGSize(width: CGFloat(preview.width) * scale,
                                      height: CGFloat(preview.height) * scale)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                        draft.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        if focus != .canvas { focus = .canvas }
                        if tool == .pen {
                            drag.append(event.location)
                        } else {
                            drag = [event.startLocation, event.location]
                        }
                    }.onEnded { _ in
                        commitDrag(original.pixels, scale: scale)
                        drag.removeAll()
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Image canvas")
                    .accessibilityIdentifier("image.canvas")
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .background(.black.opacity(0.08))
            .focusable()
            .focused($focus, equals: .canvas)
            .onKeyPress(phases: .down) { press in
                guard focus == .canvas, !showPresets, drag.isEmpty, press.modifiers.isEmpty,
                      let next = ImageTool.allCases.first(where: { $0.key == press.characters }) else {
                    return .ignored
                }
                tool = next
                return .handled
            }
            .onChange(of: tool) { _, selection in
                focus = selection == .label ? .caption : .canvas
            }
            .help("Focus the canvas to use the letter shortcuts shown in Tool.")
            if original != nil {
                frameTools
            }
            if let preview = preview?.pixels {
                Text("\(String(preview.width)) × \(String(preview.height)) px")
                    .font(.caption.monospacedDigit())
                    .accessibilityIdentifier("image.dimensions")
            } else if message == nil {
                ProgressView().controlSize(.small)
            }
            if let message {
                Text(message).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding()
        .frame(minWidth: 810, minHeight: 420)
        .disabled(exporting)
        .overlay {
            if exporting { ProgressView("Exporting…").padding().background(.regularMaterial) }
        }
        .task(id: revision) {
            do {
                if original == nil {
                    let (image, loaded) = try await worker.load(source, edits: edits)
                    try Task.checkCancellation()
                    recipe = loaded
                    original = image
                    focus = .canvas
                }
                guard let original else { return }
                let request = revision
                let rendered = try await worker.preview(original, recipe: recipe)
                try Task.checkCancellation()
                guard revision == request else { return }
                preview = rendered
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private var frameTools: some View {
        HStack {
            Picker("Background", selection: setting(\.fill)) {
                ForEach(FrameFill.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
            Stepper("Padding \(Int((recipe.padding * 100).rounded()))%",
                    value: setting(\.padding), in: 0 ... 0.4, step: 0.01)
            Stepper("Radius \(Int(recipe.radius))", value: setting(\.radius), in: 0 ... 120)
            Toggle("Shadow", isOn: setting(\.shadow))
                .accessibilityIdentifier("image.shadow")
            presetMenu
            Button("Reset") { apply(ImageRecipe()) }
                .accessibilityIdentifier("image.reset")
        }
    }

    private var presetMenu: some View {
        Button("Presets…") {
            presetName = ""
            showPresets = true
        }
        .accessibilityIdentifier("image.presets")
        .popover(isPresented: $showPresets) { presetContents }
    }

    private var presetContents: some View {
        let saved = ImagePreset.read(presets)
        let newEntry = ImagePreset(name: presetName, recipe: recipe)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Frame presets").font(.headline)
            HStack {
                Button("Window Default") { applyFrame(.window) }
                Button("No Frame") { applyFrame(ImageRecipe()) }
            }
            if !saved.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(saved) { entry in
                            HStack {
                                Button(entry.name) {
                                    apply(entry.applying(to: recipe))
                                    showPresets = false
                                }
                                .accessibilityIdentifier("image.preset.apply." + entry.name)
                                Spacer()
                                Button {
                                    savePresets(saved.filter { $0.id != entry.id })
                                } label: { Image(systemName: "trash") }
                                    .accessibilityLabel("Remove " + entry.name)
                            }
                        }
                    }
                }.frame(height: min(180, CGFloat(saved.count * 36)))
            }
            Divider()
            HStack {
                TextField("Name this frame", text: $presetName)
                    .accessibilityIdentifier("image.preset.name")
                Button(saved.contains(where: { $0.id == newEntry?.id }) ? "Replace" : "Save") {
                    guard let newEntry else { return }
                    savePresets(saved.filter { $0.id != newEntry.id } + [newEntry])
                    showPresets = false
                }
                .disabled(newEntry == nil)
                .accessibilityIdentifier("image.preset.save")
            }
            Text("Save the background, padding, corners and shadow. Use up to 48 characters.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 310)
    }

    private func savePresets(_ entries: [ImagePreset]) {
        do { presets = try JSONEncoder().encode(entries) }
        catch { message = error.localizedDescription }
    }

    private func applyFrame(_ style: ImageRecipe) {
        showPresets = false
        if let preset = ImagePreset(name: "Frame", recipe: style) {
            apply(preset.applying(to: recipe))
        }
    }

    private var draft: Path {
        Path { path in
            guard let first = drag.first, let last = drag.last else { return }
            let rect = CGRect(x: first.x, y: first.y, width: last.x - first.x, height: last.y - first.y)
            switch tool {
            case .circle: path.addEllipse(in: rect.standardized)
            case .pen, .line, .arrow, .move, .label: path.addLines(drag)
            default: path.addRect(rect.standardized)
            }
        }
    }

    private func setting<T>(_ key: WritableKeyPath<ImageRecipe, T>) -> Binding<T> {
        Binding(get: { recipe[keyPath: key] }, set: { value in
            var next = recipe
            next[keyPath: key] = value
            apply(next)
        })
    }

    private func commitDrag(_ image: CGImage, scale: CGFloat) {
        guard scale > 0 else { return }
        let (crop, pad) = ImageRender.geometry(image, recipe)
        let points = drag.map { point in
            CGPoint(x: min(crop.maxX, max(crop.minX, point.x / scale - pad + crop.minX)) / CGFloat(image.width),
                    y: min(crop.maxY, max(crop.minY, point.y / scale - pad + crop.minY)) / CGFloat(image.height))
        }
        guard let a = points.first, let b = points.last else { return }
        var next = recipe
        let mark = ImageMark(tool: tool, points: points, ink: ink, width: width, text: caption)
        switch tool {
        case .delete, .resize, .move:
            guard let index = next.marks.lastIndex(where: { $0.bounds.insetBy(dx: -0.02, dy: -0.02).contains(a) }) else { return }
            if tool == .delete {
                next.marks.remove(at: index)
                apply(next)
                return
            }
            let bounds = next.marks[index].bounds
            if tool == .resize {
                if next.marks[index].tool == .label {
                    next.marks[index].width = width
                } else {
                    let sx = bounds.width > 0 ? max(0.01, (b.x - bounds.minX) / bounds.width) : 1
                    let sy = bounds.height > 0 ? max(0.01, (b.y - bounds.minY) / bounds.height) : 1
                    next.marks[index].points = recipe.marks[index].points.map { point in
                        CGPoint(x: bounds.minX + (point.x - bounds.minX) * sx,
                                y: bounds.minY + (point.y - bounds.minY) * sy)
                    }
                }
                apply(next)
                return
            }
            let dx = max(-bounds.minX, min(1 - bounds.maxX, b.x - a.x))
            let dy = max(-bounds.minY, min(1 - bounds.maxY, b.y - a.y))
            next.marks[index].points = recipe.marks[index].points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        case .crop:
            guard !mark.bounds.isEmpty else { return }
            next.crop = mark.bounds
        case .label:
            guard !caption.isEmpty else { return }
            next.marks.append(mark)
        default:
            guard a != b || tool == .pen else { return }
            next.marks.append(mark)
        }
        apply(next)
    }

    private func persist(_ next: ImageRecipe) -> Bool {
        guard original != nil, !exporting else { return false }
        do {
            // Commit before scheduling pixels so closing the editor cannot lose an edit.
            try next.validate()
            try next.save(edits)
            recipe = next
            preview = nil
            revision += 1
            message = nil
            onSave()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    private func apply(_ next: ImageRecipe) {
        let previous = recipe
        guard persist(next) else { return }
        if past.count >= 50 { past.removeFirst() }
        past.append(previous)
        future.removeAll()
    }

    private func undo() {
        let previous = recipe
        guard let target = past.last, persist(target) else { return }
        past.removeLast()
        future.append(previous)
    }

    private func redo() {
        let previous = recipe
        guard let target = future.last, persist(target) else { return }
        future.removeLast()
        past.append(previous)
    }

    private func copy() {
        guard let preview else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        clipboard.writeObjects([NSImage(cgImage: preview.pixels, size: .zero)])
    }

    private func export() {
        guard let preview else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = "Sumi.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                try ExportPolicy.check(url, source: source)
                try await worker.export(source: source, edits: edits, to: url, preview: preview)
                message = nil
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
