import EditorCore
import SwiftUI

/// The tabs under the toolbar. To add one: a case here and its view in MainView.
enum Tab: String, CaseIterable, Identifiable {
    case edit = "Edit", record = "Record", document = "Document", settings = "Settings", news = "What’s New"
    var id: Self { self }
    var icon: String {
        switch self { case .edit: "waveform"; case .record: "mic"; case .document: "doc.text"; case .settings: "slider.horizontal.3"; case .news: "sparkles" }
    }
}

struct TabStrip: View {
    @ObservedObject var editor: Editor
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { t in
                let on = editor.tab == t
                Button { editor.tab = t } label: {
                    Label(t.rawValue, systemImage: t.icon).font(.system(size: 13, weight: on ? .semibold : .regular))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(on ? Color.accentColor : .primary)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
            if editor.tab == .document, editor.project != nil {
                Toggle("Show edits", isOn: $editor.prefs.documentEdits).toggleStyle(.checkbox).help("Show the pauses and the deleted words, struck through")
                Button { editor.copyText() } label: { Label("Copy Text", systemImage: "doc.on.doc") }.help("Copy what is heard, with the name of each speaker")
                ControlGroup {
                    Button { editor.zoomText(-1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
                    Button { editor.zoomText(1) } label: { Label("Larger Text", systemImage: "textformat.size.larger") }
                }.frame(width: 76)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5).background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// The version, always in sight.
struct StatusBar: View {
    @ObservedObject var editor: Editor
    var body: some View {
        HStack {
            Spacer()
            Button(Build.label) { editor.tab = .news }.buttonStyle(.plain).font(.caption).monospacedDigit().foregroundStyle(.secondary).help("What’s new in this version")
        }
        .padding(.horizontal, 12).padding(.vertical, 4).background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: Document

/// The whole episode as a page of a word processor. The text is the same as in Edit, so deleting here also cuts the audio.
struct DocumentView: View {
    @ObservedObject var editor: Editor
    let project: Project

    var body: some View {
        let size = editor.prefs.documentSize, margin = 72.0
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: size * 1.5) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(project.name).font(.system(size: size * 1.7, weight: .bold, design: design)).textSelection(.enabled)
                        Text("\(project.speakers.joined(separator: ", ")) · \(clock(project.duration))").font(.system(size: size * 0.85)).foregroundStyle(.secondary)
                    }
                    ForEach(project.placed) { p in
                        VStack(alignment: .leading, spacing: size * 0.35) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(p.piece.speaker).font(.system(size: size, weight: .bold, design: design)).foregroundStyle(Color(nsColor: Palette.color(p.piece.speaker, in: project)))
                                Button(clock(p.start)) { editor.seek(piece: p.id, offset: p.piece.window.start, reveal: false); editor.play() }
                                    .buttonStyle(.plain).font(.system(size: size * 0.8)).monospacedDigit().foregroundStyle(.secondary).help("Play from here")
                            }
                            if p.piece.transcript == nil { Text("No transcript yet. Press Transcribe in the toolbar.").font(.system(size: size)).foregroundStyle(.tertiary) }
                            else {
                                PieceWords(editor: editor, transport: editor.transport, piece: p.piece, start: p.start, silences: editor.silences[p.piece.file] ?? [],
                                           selection: editor.selection?.piece == p.id ? editor.selection : nil,
                                           style: .init(size: size, serif: editor.prefs.serif, paragraphs: true, edits: editor.prefs.documentEdits))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.id(p.id)
                    }
                }
                .padding(margin)
                .frame(width: size * 38 + margin * 2, alignment: .leading)
                .background(Rectangle().fill(Color(nsColor: .textBackgroundColor)).shadow(color: .black.opacity(0.12), radius: 5, y: 2))
                .padding(.vertical, 28).padding(.bottom, 40).frame(maxWidth: .infinity)
            }
            .background(Color(nsColor: .underPageBackgroundColor).opacity(0.35))
            .onAppear { if editor.transport.time > 1, let p = editor.place(at: editor.transport.time) { proxy.scrollTo(p.id, anchor: .top) } }
            .onChange(of: editor.reveal) { _, r in if let r { withAnimation { proxy.scrollTo(r.piece, anchor: .top) } } }
        }
    }
    private var design: Font.Design { editor.prefs.serif ? .serif : .default }
}

// MARK: What’s New

/// CHANGELOG.md, the same file that is on GitHub.
struct NewsView: View {
    private static let lines: [String] = {
        guard let u = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), let s = try? String(contentsOf: u, encoding: .utf8) else { return ["The list of changes is missing from this build."] }
        return s.components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("# ") }
    }()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("What’s New").font(.largeTitle.bold())
                Text(Build.label).foregroundStyle(.secondary).textSelection(.enabled)
                ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, l in
                    if l.hasPrefix("## ") { Text(l.dropFirst(3)).font(.title2.bold()).padding(.top, 20) }
                    else if l.hasPrefix("- ") {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.secondary); text(String(l.dropFirst(2))) }
                    } else { text(l).foregroundStyle(.secondary) }
                }
            }
            .font(.system(size: 14)).lineSpacing(3).frame(maxWidth: 680, alignment: .leading).padding(36).frame(maxWidth: .infinity)
        }.background(Color(nsColor: .textBackgroundColor))
    }
    private func text(_ s: String) -> Text { Text((try? AttributedString(markdown: s)) ?? AttributedString(s)) }
}

// MARK: Settings

struct SettingsView: View {
    @ObservedObject var editor: Editor
    @State private var key = ""
    @State private var stored = Tour.folder == nil && Keychain.get("openai") != nil
    @State private var failed = false
    private let languages = [("", "Detect automatically"), ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("pt", "Portuguese")]

    var body: some View {
        Form {
            Section {
                Toggle("Give every recording the same volume", isOn: $editor.prefs.levels)
                number("Volume", $editor.prefs.loudness, -24...(-12), 0.5, "%.1f LUFS").disabled(!editor.prefs.levels)
            } header: { Text("Volume") } footer: {
                note("You hear it while editing and in the exported file. −16 LUFS is the usual level for podcasts. Peaks are softened so that they don’t distort. Your recordings are not changed.")
            }
            Section {
                number("A pause is long from", $editor.prefs.pauseMinimum, 0.4...5, 0.1, "%.1f s")
                number("Shorten it to", $editor.prefs.pauseTarget, 0.1...2, 0.1, "%.1f s")
                number("Count as silence below", $editor.prefs.silenceLevel, 2...20, 1, "%.0f%% of the voice")
            } header: { Text("Pauses") } footer: { note("If pauses with background noise are not found, raise the last one.") }
            Section("Cuts") {
                number("Fade on each side of a cut", $editor.prefs.fade, 0...50, 2, "%.0f ms")
                number("Play before and after when you hear a cut", $editor.prefs.margin, 0.5...5, 0.5, "%.1f s")
            }
            Section("Silence between pieces") {
                if let p = editor.project {
                    number("In this episode", Binding(get: { p.gap }, set: { g in editor.change { $0.gap = g } }), 0...3, 0.1, "%.1f s")
                }
                number("In new episodes", $editor.prefs.gap, 0...3, 0.1, "%.1f s")
            }
            Section {
                number("Play before recording again", $editor.prefs.leadIn, 0...6, 0.5, "%.1f s")
                TextField("Your name on the track", text: $editor.prefs.me, prompt: Text(RecordModel.firstName))
            } header: { Text("Recording") } footer: { note("The microphone is the one chosen in System Settings, Sound.") }
            Section("Playback") {
                number("Speed", $editor.prefs.speed, 0.5...2, 0.25, "%.2f×")
                number("The ← and → keys move", $editor.prefs.skip, 1...30, 1, "%.0f s")
            }
            Section("Text and appearance") {
                number("Text size in Document", $editor.prefs.documentSize, 12...32, 1, "%.0f pt")
                number("Text size in Edit", $editor.prefs.textSize, 11...24, 1, "%.0f pt")
                Picker("Letters in Document", selection: $editor.prefs.serif) { Text("Sans serif").tag(false); Text("Serif").tag(true) }
                Picker("Appearance", selection: $editor.prefs.look) { Text("Same as the Mac").tag(""); Text("Light").tag("light"); Text("Dark").tag("dark") }
            }
            Section("Export") {
                Picker("WAV quality", selection: $editor.prefs.bits) { Text("48 kHz, 24 bits").tag(24); Text("48 kHz, 16 bits").tag(16) }
            }
            Section {
                Picker("Spoken language", selection: $editor.prefs.language) { ForEach(languages, id: \.0) { Text($0.1).tag($0.0) } }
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
                note("The key is optional. Without one, macOS 26 transcribes on this Mac. With one, Transcribe sends the audio to OpenAI, which charges your account and writes better text. The key stays in the macOS Keychain.")
            }
            Section {
                HStack {
                    Button("Show Projects in Finder") { NSWorkspace.shared.open(editor.library.folder) }
                    Spacer()
                    Button("Restore Defaults") { editor.prefs = Preferences() }.disabled(editor.prefs == Preferences()).help("Everything on this page, except the key and this episode’s silence")
                }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: 680).frame(maxWidth: .infinity)
    }
    private func note(_ s: String) -> some View { Text(s).foregroundStyle(.secondary) }
    private func number(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ format: String) -> some View {
        // Steps of 0.1 leave crumbs like 0.7999999.
        let v = Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step })
        return LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: v, in: range).frame(width: 180).labelsHidden().accessibilityLabel(title)
                Text(String(format: format, value.wrappedValue).replacingOccurrences(of: "-", with: "−")).monospacedDigit().frame(width: 104, alignment: .trailing)
                Stepper(title, value: v, in: range, step: step).labelsHidden()
            }
        }
    }
}
