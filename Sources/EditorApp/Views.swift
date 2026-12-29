import EditorCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject var editor: Editor
    @StateObject var handle = TimelineHandle()
    @State private var askTranscribe = false
    @State private var showPauses = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { editor.file }, set: { if let u = $0 { editor.open(u) } })) {
                Section {
                    ForEach(editor.entries) { e in
                        EpisodeRow(editor: editor, entry: e).tag(e.url)
                    }
                } header: { Text("Episodes").sized(11, .semibold) }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 320)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button { editor.newRecording() } label: { HStack { Label { Text("Record") } icon: { Image(systemName: "record.circle").foregroundStyle(.red) }; Key("⌘N") }.frame(maxWidth: .infinity) }.help("Record with the microphone (⌘N)").explains("recording")
                    Button { editor.chooseFolder() } label: { HStack { Label("Import Folder…", systemImage: "folder.badge.plus").lineLimit(1).minimumScaleFactor(0.6); Key("⌘O") }.frame(maxWidth: .infinity) }.explains("importing-a-folder")
                }.controlSize(.large).padding(10)
            }
        } detail: {
            VStack(spacing: 0) {
                TabStrip(editor: editor)
                ZStack {
                    // Edit stays behind the other tabs, so its zoom and place in the text are not lost.
                    edit.opacity(editor.tab == .edit ? 1 : 0).allowsHitTesting(editor.tab == .edit).accessibilityHidden(editor.tab != .edit)
                    switch editor.tab {
                    case .edit: EmptyView()
                    case .record: RecordView(editor: editor, model: editor.recorder)
                    case .document:
                        if let p = editor.project { DocumentView(editor: editor, project: p).overlay(alignment: .bottom) { SelectionBar(editor: editor) } } else { empty }
                    case .settings: SettingsView(editor: editor).background(Color(nsColor: .windowBackgroundColor))
                    case .manual: ManualView(editor: editor)
                    case .news: NewsView(editor: editor)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                StatusBar(editor: editor)
            }
            .navigationTitle(editor.project?.name ?? AppInfo.name)
            .navigationSubtitle(editor.project.map { "\($0.placed.count) of \($0.pieces.count) pieces · \(clock($0.duration))" } ?? "")
        }
        .toolbar {
            // The id draws them again when the window becomes active; otherwise macOS leaves some gray.
            ToolbarItem(placement: .principal) {
                HStack(spacing: 4) { TransportBar(editor: editor, transport: editor.transport) }.disabled(editor.project == nil || editor.tab == .record).explains("playing").id(active)
            }
            ToolbarItem { HStack(spacing: 4) {
                Button { handle.view?.zoom(1 / 1.6) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }.explains("the-timeline").disabled(!handle.zoomed || editor.tab != .edit)
                Button { handle.view?.zoom(1.6) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }.explains("the-timeline").disabled(editor.tab != .edit)
                Button { handle.view?.zoomToFit() } label: { Label("Whole Episode", systemImage: "arrow.left.and.right.square") }.explains("the-timeline").disabled(!handle.zoomed || editor.tab != .edit)
                Button { askTranscribe = true } label: { Label("Transcribe", systemImage: "text.badge.plus") }
                    .help("Transcribe the pieces that have no time for each word").explains("getting-the-text")
                    .disabled(editor.pending.isEmpty || !editor.transcribing.isEmpty)
                Button { showPauses = true } label: { Label("Pauses", systemImage: "timer") }.help("Shorten the long pauses").explains("pauses").disabled(editor.project == nil)
                    .popover(isPresented: $showPauses, arrowEdge: .bottom) { PausesView(editor: editor) }
                Button { editor.openInClaude() } label: { Label("Open in Claude Code", systemImage: "terminal") }.help("Open in Claude Code (⌥⌘C)").explains("claude-code").disabled(editor.project == nil)
                Button { editor.chooseExport() } label: { Label("Export WAV", systemImage: "square.and.arrow.up") }.help("Export the episode as WAV (⇧⌘S)").explains("exporting")
                    .disabled(editor.project == nil || editor.exporting != nil)
            }.id(active) }
        }
        .overlay(alignment: .bottom) {
            if let x = editor.exporting {
                HStack(spacing: 8) {
                    ProgressView(value: x).frame(width: 140); Text("Exporting…")
                    Button("Cancel") { editor.cancelExport() }.buttonStyle(.borderless)
                }.padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: Capsule()).padding()
            } else if let b = editor.busy ?? (editor.transcribing.isEmpty ? nil : "Transcribing, \(editor.transcribing.count) left…") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small); Text(b)
                    if editor.busy != nil { Button("Cancel") { editor.cancelImport() }.buttonStyle(.borderless) }
                }
                    .padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: Capsule()).padding()
            }
        }
        .confirmationDialog("Transcribe \(editor.pending.count) pieces \(OpenAI.key == nil ? "on this Mac" : "with OpenAI")?", isPresented: $askTranscribe) {
            Button("Transcribe") { editor.transcribe(editor.pending) }
        } message: {
            Text((OpenAI.key == nil ? "\(clock(editor.pendingSeconds)) of audio. Nothing is sent. It needs macOS 26 and the spoken language chosen in Settings. With an OpenAI key the text is better."
                : "\(clock(editor.pendingSeconds)) of audio will be sent to OpenAI and charged to your own key.") + " The text is replaced by one with a time for every word, which is what lets you cut by deleting words.")
        }
        .alert(AppInfo.name, isPresented: Binding(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) {
            Button("OK") {}
        } message: { Text(editor.message ?? "") }
        .sheet(isPresented: Binding(get: { !editor.choices.isEmpty }, set: { if !$0 { editor.choices = [] } })) { ChoiceView(editor: editor) }
        .textScale(editor.prefs.scale).environment(\.showKeys, editor.prefs.keys)
        .onAppear { Explainer.shared.start(editor) }
        .task { await Tour.run(editor, handle) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first, u.hasDirectoryPath else { return false }
            editor.importFolder(u); return true
        }
    }
}

extension MainView {
    @ViewBuilder var edit: some View {
        if let p = editor.project {
            VSplitView {
                Timeline(editor: editor, transport: editor.transport, handle: handle).explains("the-timeline").frame(minHeight: 180, idealHeight: 330)
                ScriptView(editor: editor, transport: editor.transport, project: p).frame(minHeight: 160)
                    .overlay(alignment: .bottom) { if editor.tab == .edit { SelectionBar(editor: editor) } }
            }
        } else { empty }
    }
    var empty: some View {
        ContentUnavailableView {
            Label("No episode open", systemImage: "waveform.badge.plus")
        } description: {
            Text("Import a folder of voice notes. They are placed in the order they were recorded, one track per speaker. Your files are never changed.")
        } actions: { Button("Import Folder…") { editor.chooseFolder() }.buttonStyle(.borderedProminent) }
    }
}

struct TransportBar: View {
    @ObservedObject var editor: Editor
    @ObservedObject var transport: Transport
    var body: some View {
        Button { editor.step(-1) } label: { Label("Previous Piece", systemImage: "backward.end.fill") }
        Button { editor.playPause() } label: { Label(transport.playing ? "Pause" : "Play", systemImage: transport.playing ? "pause.fill" : "play.fill") }
        Button { editor.step(1) } label: { Label("Next Piece", systemImage: "forward.end.fill") }
        Text("\(clock(transport.time)) / \(clock(editor.project?.duration ?? 0))").monospacedDigit().foregroundStyle(.secondary).padding(.horizontal, 6)
    }
}

/// The folder had audio in several places: the person chooses.
struct ChoiceView: View {
    @ObservedObject var editor: Editor
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Several folders have audio").sized(13, .bold)
            Text("Choose the one with the pieces of the episode.").foregroundStyle(.secondary)
            List(editor.choices, id: \.self) { u in
                Button { editor.load(u) } label: {
                    HStack {
                        Label(u.pathComponents.suffix(2).joined(separator: " / "), systemImage: "folder")
                        Spacer()
                        Text("\(Importer.audioFiles(in: u).count) files").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.vertical, 3)
            }.frame(height: 240)
            HStack { Spacer(); Button("Cancel") { editor.choices = [] }.keyboardShortcut(.cancelAction) }
        }.padding(20).frame(width: 520)
    }
}

struct ScriptView: View {
    @ObservedObject var editor: Editor
    let transport: Transport
    let project: Project

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let starts = Dictionary(uniqueKeysWithValues: project.placed.map { ($0.id, $0.start) })
                    ForEach(Array(project.pieces.enumerated()), id: \.element.id) { i, piece in
                        PieceRow(editor: editor, transport: transport, piece: piece, number: i + 1, start: starts[piece.id],
                                 color: Color(nsColor: Palette.color(piece.speaker, in: project)), speakers: project.speakers,
                                 silences: editor.silences[piece.file] ?? [], selected: editor.selected == piece.id,
                                 selection: editor.selection?.piece == piece.id ? editor.selection : nil,
                                 transcribing: editor.transcribing.contains(piece.id)).id(piece.id)
                            .modifier(DropBefore(editor: editor, id: piece.id))
                        Divider()
                    }
                    Text("Drag pieces to reorder them, or drop audio files here.").sized(12).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).padding(.top, 14).padding(.bottom, 60).contentShape(Rectangle())
                        .modifier(DropBefore(editor: editor, id: nil))
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: editor.reveal) { _, r in if let r { withAnimation { proxy.scrollTo(r.piece, anchor: .center) } } }
        }
    }
}

struct PieceRow: View {
    let editor: Editor, transport: Transport
    let piece: Piece, number: Int, start: Double?, color: Color, speakers: [String]
    let silences: [ClosedRange<Double>], selected: Bool, selection: WordSelection?, transcribing: Bool
    @Environment(\.textScale) private var scale
    @State private var naming: Naming?
    @State private var name = ""
    enum Naming { case piece, everywhere }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).padding(.vertical, 3).contentShape(Rectangle())
                .help("Drag to move this piece").explains("adding-and-moving-pieces").accessibilityHidden(true)
                .onDrag { NSItemProvider(object: "ondalia:\(piece.id.uuidString)" as NSString) }
            Toggle("Include piece \(number)", isOn: Binding(get: { piece.included }, set: { _ in editor.toggle(piece.id) })).labelsHidden().explains("adding-and-moving-pieces")
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(speakers.filter { $0 != piece.speaker }, id: \.self) { s in Button(s) { editor.setSpeaker(s, for: piece.id) } }
                        Divider()
                        Button("New Speaker…") { name = ""; naming = .piece }
                        Button("Rename “\(piece.speaker)” Everywhere…") { name = piece.speaker; naming = .everywhere }
                    } label: { Text(piece.speaker).sized(13, .bold).foregroundStyle(color) }
                        .menuStyle(.button).buttonStyle(.plain).fixedSize().explains("speakers")
                    if !piece.kind.isEmpty { Text(piece.kind.capitalized).foregroundStyle(.secondary) }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([piece.url]) } label: { Label(piece.fileName, systemImage: "doc") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).sized(12).lineLimit(1).truncationMode(.middle)
                        .help("Show the original in the Finder: \(piece.file)")
                    Spacer()
                    if transcribing { ProgressView().controlSize(.small) }
                    Text("\(start.map { clock($0) } ?? "left out") · \(clock(piece.length))").monospacedDigit().foregroundStyle(.secondary).sized(12)
                    Button { editor.seek(piece: piece.id, offset: piece.window.start, reveal: false); editor.play() } label: { Label("Play from Here", systemImage: "play.circle") }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(start == nil).help("Play from here")
                    Menu {
                        Button("Move Earlier") { editor.selected = piece.id; editor.shift(-1) }.disabled(number == 1)
                        Button("Move Later") { editor.selected = piece.id; editor.shift(1) }
                        Button("Add Audio Before…") { editor.chooseAudio(before: piece.id) }
                        Divider()
                        if piece.from != nil || piece.to != nil { Button("Use the Whole Recording") { editor.edit(piece.id) { $0.from = nil; $0.to = nil } } }
                        Button("Undo All Cuts in This Piece") { editor.edit(piece.id) { $0.cuts = [] } }.disabled(piece.cuts.isEmpty)
                        Button("Remove from Episode") { editor.remove(piece.id) }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                        .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.plain).foregroundStyle(.secondary).menuIndicator(.hidden).fixedSize()
                }
                if piece.transcript == nil, silences.isEmpty { Text("No transcript yet.").foregroundStyle(.tertiary) }
                else {
                    PieceWords(editor: editor, transport: transport, piece: piece, start: start, silences: silences, selection: selection, style: .init(size: editor.prefs.textSize * scale))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let t = piece.transcript, t.words.isEmpty {
                    Text(t.segments.isEmpty ? "This text has no times. Press Transcribe in the toolbar to cut by deleting words."
                                            : "This text has a time for each sentence. Press Transcribe in the toolbar to delete single words.")
                        .sized(10).foregroundStyle(.tertiary)
                }
            }
            .opacity(piece.included ? 1 : 0.45)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(selected ? Color.accentColor.opacity(0.10) : .clear)
        .alert(naming == .piece ? "New speaker" : "Rename speaker", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("OK") { naming == .piece ? editor.setSpeaker(name, for: piece.id) : editor.rename(speaker: piece.speaker, to: name) }
        }
    }
}

/// Takes a dragged piece or audio files, and puts them before a piece. Without one, at the end.
struct DropBefore: ViewModifier {
    let editor: Editor, id: UUID?
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) { if over { Rectangle().fill(Color.accentColor).frame(height: 3) } }
            .onDrop(of: [.fileURL, .utf8PlainText], isTargeted: $over) { items in
                let files = items.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                if !files.isEmpty {
                    Task { @MainActor in
                        var urls: [URL] = []
                        for f in files {
                            if let u = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in _ = f.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }) { urls.append(u) }
                        }
                        if let d = urls.first, d.hasDirectoryPath { editor.importFolder(d) } else { editor.insert(urls, before: id) }
                    }
                    return true
                }
                guard let t = items.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
                _ = t.loadObject(ofClass: NSString.self) { s, _ in
                    guard let s = s as? String, s.hasPrefix("ondalia:"), let moved = UUID(uuidString: String(s.dropFirst(8))) else { return }
                    Task { @MainActor in editor.move(moved, before: id) }
                }
                return true
            }
    }
}

/// What can be done with the selected words or pause.
struct SelectionBar: View {
    @ObservedObject var editor: Editor
    var body: some View {
        if let s = editor.selection, let p = editor.piece(s.piece) {
            HStack(spacing: 10) {
                Text(label(s, p)).monospacedDigit().foregroundStyle(.secondary)
                if editor.canDelete { Button { editor.deleteSelection() } label: { HStack { Text(s.pause == nil ? "Delete" : String(format: "Shorten to %.1f s", editor.pauseTarget)); Key("⌫") } }.explains(s.pause == nil ? "deleting-words" : "pauses") }
                if editor.canRestore {
                    Button { editor.restoreSelection() } label: { HStack { Text("Restore"); Key("⌘R") } }.explains("deleting-words")
                    Divider().frame(height: 16)
                    Button { editor.hear(original: true) } label: { HStack { Text("Hear Original"); Key("⇧⌘J") } }.explains("hearing-a-cut").help("The recording as it was, a second and a half around the cut")
                    Button { editor.hear(original: false) } label: { HStack { Text("Hear Edited"); Key("⌘J") } }.explains("hearing-a-cut").help("The same place in the episode")
                } else if s.pause == nil { Button("Keep Only These Words") { editor.keepOnlySelection() }.help("Leave the rest of this recording out") }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay(Capsule().strokeBorder(.separator)).shadow(color: .black.opacity(0.12), radius: 6, y: 2).padding(10)
        }
    }
    private func label(_ s: WordSelection, _ p: Piece) -> String {
        if let r = s.pause { return String(format: "Pause of %.1f s", r.upperBound - r.lowerBound) }
        let n = s.tokens.count, whole = p.transcript?.words.isEmpty ?? true
        return "\(n) \(whole ? "sentence" : "word")\(n == 1 ? "" : "s")"
    }
}

struct PausesView: View {
    @Environment(\.textScale) private var scale
    @ObservedObject var editor: Editor
    var body: some View {
        let todo = editor.pausesToShorten
        VStack(alignment: .leading, spacing: 12) {
            Stepper(value: $editor.prefs.pauseMinimum, in: 0.4...5, step: 0.1) { Text(String(format: "Pauses longer than %.1f s", editor.pauseMinimum)).monospacedDigit() }
            Stepper(value: $editor.prefs.pauseTarget, in: 0.1...2, step: 0.1) { Text(String(format: "become %.1f s", editor.pauseTarget)).monospacedDigit() }
            Text(todo.count == 0 ? "There is nothing to shorten." : String(format: "%d pauses. The episode loses %.0f s.", todo.count, todo.seconds)).foregroundStyle(.secondary)
            HStack {
                Button("Restore All") { editor.restorePauses() }.disabled(editor.shortened == 0)
                Spacer()
                Button("Shorten All") { editor.shortenPauses() }.buttonStyle(.borderedProminent).disabled(todo.count == 0)
            }
        }.padding(16).frame(width: 290 * scale)
    }
}
