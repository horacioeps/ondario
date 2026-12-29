import EditorCore
import SwiftUI

/// The tabs under the toolbar. To add one: a case here and its view in MainView.
enum Tab: String, CaseIterable, Identifiable {
    case edit = "Edit", record = "Record", document = "Document", settings = "Settings", manual = "Manual", news = "What’s New"
    var id: Self { self }
    var icon: String {
        switch self { case .edit: "waveform"; case .record: "mic"; case .document: "doc.text"; case .settings: "slider.horizontal.3"; case .manual: "book"; case .news: "sparkles" }
    }
    /// Its section of the manual.
    var topic: String {
        switch self { case .edit: "editing-by-text"; case .record: "recording"; case .document: "the-document"; case .settings: "settings"; case .manual: "getting-started"; case .news: "whats-new" }
    }
}

struct TabStrip: View {
    @ObservedObject var editor: Editor
    /// With large text or a narrow window, the names go first and then those of the buttons.
    var body: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) { row(names: true, buttons: true, keys: true); row(names: true, buttons: true); row(names: true, buttons: false); row(names: false, buttons: false) }
            TextSizeButtons(editor: editor).explains("text-size")
        }
        .padding(.horizontal, 10).padding(.vertical, 5).background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
    private func row(names: Bool, buttons: Bool, keys: Bool = false) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                let on = editor.tab == t
                Button { editor.tab = t } label: {
                    HStack(spacing: 5) {
                        only(!names, Label(t.rawValue, systemImage: t.icon)).sized(13, on ? .semibold : .regular).lineLimit(1).fixedSize()
                        if keys { Key("⌘\(i + 1)") }
                    }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(on ? Color.accentColor : .primary).help("\(t.rawValue) (⌘\(i + 1))").explains(t.topic)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 8)
            if editor.tab == .document, editor.project != nil {
                Toggle("Show edits", isOn: $editor.prefs.documentEdits).toggleStyle(.checkbox).fixedSize().help("Show the pauses and the deleted words, struck through").explains("the-document")
                Button { editor.copyText() } label: { only(!buttons, Label("Copy Text", systemImage: "doc.on.doc")) }.fixedSize().help("Copy what is heard, with the name of each speaker").explains("the-document")
            }
        }
    }
    @ViewBuilder private func only(_ icon: Bool, _ l: some View) -> some View { if icon { l.labelStyle(.iconOnly) } else { l.labelStyle(.titleAndIcon) } }
}

/// The version, always in sight.
struct StatusBar: View {
    @ObservedObject var editor: Editor
    var body: some View {
        HStack(spacing: 10) {
            if editor.updated {
                Label("A newer version is installed.", systemImage: "arrow.triangle.2.circlepath").sized(12)
                Button("Restart") { editor.restart() }.disabled(!editor.canRestart).help("Everything is saved and the app opens again where you left it")
            }
            Spacer()
            Button(Build.label) { editor.tab = .news }.buttonStyle(.plain).sized(10).monospacedDigit().foregroundStyle(.secondary).help("What’s new in this version").explains("whats-new")
        }
        .explains(editor.updated ? "updates" : "whats-new")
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
        let size = editor.prefs.documentSize * editor.prefs.scale, margin = 72.0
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
                .frame(maxWidth: size * 38 + margin * 2, alignment: .leading)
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
    @ObservedObject var editor: Editor
    @Environment(\.textScale) private var scale
    private static let lines: [String] = {
        guard let u = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), let s = try? String(contentsOf: u, encoding: .utf8) else { return ["The list of changes is missing from this build."] }
        return s.components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("# ") }
    }()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("What’s New").sized(26, .bold)
                Text(Build.label).foregroundStyle(.secondary).textSelection(.enabled)
                ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, l in
                    if l.hasPrefix("## ") { Text(l.dropFirst(3)).sized(17, .bold).padding(.top, 20) }
                    else if l.hasPrefix("- ") {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.secondary); text(String(l.dropFirst(2))) }
                    } else { text(l).foregroundStyle(.secondary) }
                }
            }
            .sized(14).lineSpacing(3).frame(maxWidth: 680 * scale, alignment: .leading).padding(36).frame(maxWidth: .infinity)
        }.background(Color(nsColor: .textBackgroundColor))
        // “Manual” at the end of a line opens its section here; on GitHub the same link opens the file.
        .environment(\.openURL, OpenURLAction { u in
            guard u.scheme == nil, u.path == "MANUAL.md", let to = u.fragment else { return .systemAction }
            editor.openManual(to); return .handled
        })
    }
    static var links: [String] { lines.flatMap { $0.matches(of: #/\]\(MANUAL\.md#([^)]+)\)/#).map { String($0.1) } } }
    private func text(_ s: String) -> Text { Text((try? AttributedString(markdown: s)) ?? AttributedString(s)) }
}

// MARK: Settings

struct SettingsView: View {
    @Environment(\.textScale) private var scale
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
            } header: { head("Volume").explains("volume") } footer: {
                note("You hear it while editing and in the exported file. −16 LUFS is the usual level for podcasts. Peaks are softened so that they don’t distort. Your recordings are not changed.")
            }
            Section {
                number("A pause is long from", $editor.prefs.pauseMinimum, 0.4...5, 0.1, "%.1f s")
                number("Shorten it to", $editor.prefs.pauseTarget, 0.1...2, 0.1, "%.1f s")
                number("Count as silence below", $editor.prefs.silenceLevel, 2...20, 1, "%.0f%% of the voice")
            } header: { head("Pauses") } footer: { note("If pauses with background noise are not found, raise the last one.") }
            group("Cuts") {
                number("Fade on each side of a cut", $editor.prefs.fade, 0...50, 2, "%.0f ms")
                number("Play before and after when you hear a cut", $editor.prefs.margin, 0.5...5, 0.5, "%.1f s")
            }
            group("Silence between pieces") {
                if let p = editor.project {
                    number("In this episode", Binding(get: { p.gap }, set: { g in editor.change { $0.gap = g } }), 0...3, 0.1, "%.1f s")
                }
                number("In new episodes", $editor.prefs.gap, 0...3, 0.1, "%.1f s")
            }
            Section {
                number("Play before recording again", $editor.prefs.leadIn, 0...6, 0.5, "%.1f s")
                TextField("Your name on the track", text: $editor.prefs.me, prompt: Text(RecordModel.firstName))
            } header: { head("Recording") } footer: { note("The microphone is the one chosen in System Settings, Sound.") }
            group("Playback") {
                number("Speed", $editor.prefs.speed, 0.5...2, 0.25, "%.2f×")
                number("The ← and → keys move", $editor.prefs.skip, 1...30, 1, "%.0f s")
            }
            group("Text and appearance") {
                number("Text size, everywhere", Binding(get: { editor.prefs.scale * 100 }, set: { editor.prefs.scale = $0 / 100 }), 80...200, 10, "%.0f %%")
                number("Text size in Document", $editor.prefs.documentSize, 12...32, 1, "%.0f pt")
                number("Text size in Edit", $editor.prefs.textSize, 11...24, 1, "%.0f pt")
                Toggle("Show the shortcuts next to the buttons", isOn: $editor.prefs.keys)
                Toggle("Explain a button when the mouse stays still on it", isOn: $editor.prefs.cards)
                number("After", $editor.prefs.cardDelay, 1...10, 1, "%.0f s").disabled(!editor.prefs.cards)
                Picker("Letters in Document", selection: $editor.prefs.serif) { Text("Sans serif").tag(false); Text("Serif").tag(true) }
                Picker("Appearance", selection: $editor.prefs.look) { Text("Same as the Mac").tag(""); Text("Light").tag("light"); Text("Dark").tag("dark") }
            }
            group("Export") {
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
            } header: { head("Transcription") } footer: {
                note("The key is optional. Without one, macOS 26 transcribes on this Mac. With one, Transcribe sends the audio to OpenAI, which charges your account and writes better text. The key stays in the macOS Keychain.")
            }
            Section {
                Toggle("Link episodes to notes and tasks", isOn: $editor.prefs.links)
            } header: { head("Other apps") } footer: { note("Right-click an episode to paste the address of its note in Obsidian, or of its task. A link icon next to the episode opens it.") }
            Section {
                HStack {
                    Button("Show Projects in Finder") { NSWorkspace.shared.open(editor.library.folder) }
                    Button("Show Activity Log") { Log.flush(); NSWorkspace.shared.activateFileViewerSelecting([Log.file]) }
                    Spacer()
                    Button("Restore Defaults") { editor.prefs = Preferences() }.disabled(editor.prefs == Preferences()).help("Everything on this page, except the key and this episode’s silence")
                }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: 680 * scale).frame(maxWidth: .infinity)
    }
    private func note(_ s: String) -> some View { Text(s).sized(11).foregroundStyle(.secondary) }
    private func head(_ s: String) -> some View { Text(s).sized(13, .semibold) }
    private func group(_ s: String, @ViewBuilder _ rows: () -> some View) -> some View { Section { rows() } header: { head(s) } }
    private func number(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ format: String) -> some View {
        // Steps of 0.1 leave crumbs like 0.7999999.
        let v = Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step })
        return LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: v, in: range).frame(width: 180).labelsHidden().accessibilityLabel(title)
                Text(String(format: format, value.wrappedValue).replacingOccurrences(of: "-", with: "−")).monospacedDigit().frame(width: 104 * scale, alignment: .trailing)
                Stepper(title, value: v, in: range, step: step).labelsHidden()
            }
        }
    }
}
