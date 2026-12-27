import EditorCore
import SwiftUI

struct MainView: View {
    @ObservedObject var editor: Editor
    @StateObject private var handle = TimelineHandle()
    @State private var askTranscribe = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { editor.file }, set: { if let u = $0 { editor.open(u) } })) {
                Section("Episodes") {
                    ForEach(editor.entries) { e in
                        Label(e.name, systemImage: "waveform").lineLimit(1).help(e.name).tag(e.url)
                            .contextMenu {
                                Button("Show Project File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([e.url]) }
                                Button("Move Project to Trash") { editor.trash(e) }
                            }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 320)
            .safeAreaInset(edge: .bottom) {
                Button { editor.chooseFolder() } label: { Label("Import Folder…", systemImage: "folder.badge.plus").frame(maxWidth: .infinity) }
                    .controlSize(.large).padding(10)
            }
        } detail: {
            if let p = editor.project {
                VSplitView {
                    Timeline(editor: editor, transport: editor.transport, handle: handle).frame(minHeight: 180, idealHeight: 330)
                    ScriptView(editor: editor, transport: editor.transport, project: p).frame(minHeight: 160)
                }
                .navigationTitle(p.name)
                .navigationSubtitle("\(p.placed.count) of \(p.pieces.count) pieces · \(clock(p.duration))")
            } else {
                ContentUnavailableView {
                    Label("No episode open", systemImage: "waveform.badge.plus")
                } description: {
                    Text("Import a folder of voice notes. They are placed in the order they were recorded, one track per speaker. Your files are never changed.")
                } actions: { Button("Import Folder…") { editor.chooseFolder() }.buttonStyle(.borderedProminent) }
            }
        }
        .toolbar {
            // The id draws them again when the window becomes active; otherwise macOS leaves some gray.
            ToolbarItem(placement: .principal) {
                HStack(spacing: 4) { TransportBar(editor: editor, transport: editor.transport) }.disabled(editor.project == nil).id(active)
            }
            ToolbarItem { HStack(spacing: 4) {
                Button { handle.view?.zoom(1 / 1.6) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }.disabled(!handle.zoomed)
                Button { handle.view?.zoom(1.6) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                Button { handle.view?.zoomToFit() } label: { Label("Whole Episode", systemImage: "arrow.left.and.right.square") }.disabled(!handle.zoomed)
                Button { askTranscribe = true } label: { Label("Transcribe", systemImage: "text.badge.plus") }
                    .help("Transcribe the pieces that have no time for each word")
                    .disabled(editor.pending.isEmpty || !editor.transcribing.isEmpty)
            }.id(active) }
        }
        .overlay(alignment: .bottom) {
            if let b = editor.busy ?? (editor.transcribing.isEmpty ? nil : "Transcribing, \(editor.transcribing.count) left…") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small); Text(b)
                    if editor.busy != nil { Button("Cancel") { editor.cancelImport() }.buttonStyle(.borderless) }
                }
                    .padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: Capsule()).padding()
            }
        }
        .confirmationDialog("Transcribe \(editor.pending.count) pieces with OpenAI?", isPresented: $askTranscribe) {
            Button("Transcribe") { editor.transcribe(editor.pending) }
        } message: {
            Text("\(clock(editor.pending.map(\.duration).reduce(0, +))) of audio will be sent to OpenAI and charged to your own key. Existing text in those pieces is replaced.")
        }
        .alert(AppInfo.name, isPresented: Binding(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) {
            Button("OK") {}
        } message: { Text(editor.message ?? "") }
        .sheet(isPresented: Binding(get: { !editor.choices.isEmpty }, set: { if !$0 { editor.choices = [] } })) { ChoiceView(editor: editor) }
        .task { await Tour.run(editor, handle) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first, u.hasDirectoryPath else { return false }
            editor.importFolder(u); return true
        }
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
            Text("Several folders have audio").font(.headline)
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
                                 transcribing: editor.transcribing.contains(piece.id)).id(piece.id)
                        Divider()
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: editor.selected) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
        }
    }
}

struct PieceRow: View {
    let editor: Editor, transport: Transport
    let piece: Piece, number: Int, start: Double?, color: Color, speakers: [String]
    let silences: [ClosedRange<Double>], selected: Bool, transcribing: Bool
    @State private var naming: Naming?
    @State private var name = ""
    enum Naming { case piece, everywhere }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Include piece \(number)", isOn: Binding(get: { piece.included }, set: { _ in editor.toggle(piece.id) })).labelsHidden()
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(speakers.filter { $0 != piece.speaker }, id: \.self) { s in Button(s) { editor.setSpeaker(s, for: piece.id) } }
                        Divider()
                        Button("New Speaker…") { name = ""; naming = .piece }
                        Button("Rename “\(piece.speaker)” Everywhere…") { name = piece.speaker; naming = .everywhere }
                    } label: { Text(piece.speaker).font(.headline).foregroundStyle(color) }
                        .menuStyle(.borderlessButton).fixedSize()
                    if !piece.kind.isEmpty { Text(piece.kind.capitalized).foregroundStyle(.secondary) }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([piece.url]) } label: { Label(piece.fileName, systemImage: "doc") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout).lineLimit(1).truncationMode(.middle)
                        .help("Show the original in the Finder: \(piece.file)")
                    Spacer()
                    if transcribing { ProgressView().controlSize(.small) }
                    Text("\(start.map { clock($0) } ?? "left out") · \(clock(piece.duration))").monospacedDigit().foregroundStyle(.secondary).font(.callout)
                    Button { editor.seek(piece: piece.id, offset: 0); editor.play() } label: { Label("Play from Here", systemImage: "play.circle") }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(start == nil).help("Play from here")
                }
                PieceText(editor: editor, transport: transport, piece: piece, start: start, silences: silences)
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

/// The words of a piece. A click plays from there; long pauses show how long they last.
struct PieceText: View {
    let editor: Editor, transport: Transport
    let piece: Piece, start: Double?, silences: [ClosedRange<Double>]
    @State private var current: Int?

    /// Sentences if there are times; otherwise the whole text as one.
    private var parts: [Timed] {
        guard let t = piece.transcript else { return [] }
        return t.segments.isEmpty ? [Timed(text: t.text, start: 0, end: 0)] : t.segments
    }

    private func attributed(_ parts: [Timed], timed: Bool) -> AttributedString {
        var out = AttributedString()
        var pauses = silences[...]
        func pause(_ r: ClosedRange<Double>) {
            var a = AttributedString(String(format: "[%.1f s] ", r.upperBound - r.lowerBound))
            a.foregroundColor = .orange; a.font = .callout.monospacedDigit()
            a.link = URL(string: "at:\(r.lowerBound)")
            out += a
        }
        for (i, s) in parts.enumerated() {
            if timed { while let p = pauses.first, (p.lowerBound + p.upperBound) / 2 <= (s.start + s.end) / 2 { pause(p); pauses.removeFirst() } }
            var a = AttributedString(s.text + " ")
            a.foregroundColor = .primary
            if timed { a.link = URL(string: "at:\(s.start)") }
            if i == current { a.backgroundColor = .yellow.opacity(0.35) }
            out += a
        }
        if !timed, !pauses.isEmpty { var a = AttributedString("\nPauses: "); a.foregroundColor = .secondary; out += a }
        pauses.forEach(pause)
        return out
    }

    var body: some View {
        let parts = parts, timed = !(piece.transcript?.segments.isEmpty ?? true)
        Group {
            if parts.isEmpty, silences.isEmpty { Text("No transcript yet.").foregroundStyle(.tertiary) }
            else { Text(attributed(parts, timed: timed)).lineSpacing(3).textSelection(.enabled) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { u in
            if u.scheme == "at", let t = Double(u.absoluteString.dropFirst(3)) { editor.seek(piece: piece.id, offset: t) }
            return .handled
        })
        .onReceive(transport.$time) { update(at: $0, start) }
        .onChange(of: start) { _, new in update(at: transport.time, new) }  // a piece before this one went in or out
    }

    private func update(at t: Double, _ start: Double?) {
        var now: Int?
        if let start, let s = piece.transcript?.segments, t >= start, t < start + piece.duration { now = s.lastIndex { $0.start <= t - start + 0.02 } }
        if now != current { current = now }
    }
}

struct SettingsView: View {
    @State private var key = ""
    @State private var stored = Keychain.get("openai") != nil
    @State private var failed = false
    @AppStorage("language") private var language = ""
    private let languages = [("", "Detect automatically"), ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("pt", "Portuguese")]

    var body: some View {
        Form {
            Section {
                SecureField("OpenAI API key", text: $key, prompt: Text(stored ? "Saved in the Keychain" : "sk-…"))
                HStack {
                    Link("Get a key", destination: URL(string: "https://platform.openai.com/api-keys")!)
                    Spacer()
                    if stored { Button("Remove") { Keychain.set("", for: "openai"); stored = false } }
                    Button("Save") { failed = !Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "openai"); if !failed { stored = true; key = "" } }
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if failed { Text("The Keychain did not accept the key.").foregroundStyle(.red) }
            } header: { Text("Transcription") } footer: {
                Text("Optional. It is only used when you press Transcribe, and OpenAI charges your account. The key stays in the macOS Keychain.").foregroundStyle(.secondary)
            }
            Section { Picker("Spoken language", selection: $language) { ForEach(languages, id: \.0) { Text($0.1).tag($0.0) } } }
        }
        .formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
    }
}
