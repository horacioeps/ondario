import AVFoundation
import EditorCore
import SwiftUI
import UniformTypeIdentifiers

/// Playback time on its own, so that only the playhead moves 30 times a second and not the whole window.
@MainActor final class Transport: ObservableObject {
    @Published var time = 0.0
    @Published var playing = false
}

@MainActor final class Editor: ObservableObject {
    struct Entry: Identifiable, Equatable { let url: URL; var id: URL { url }; var name: String { url.deletingPathExtension().lastPathComponent } }

    let library = Library.standard
    let transport = Transport()
    lazy var recorder: RecordModel = { let r = RecordModel(library: library); r.editor = self; return r }()
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.id)

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var file: URL?
    /// What the list of episodes shows of each one.
    struct Facts: Equatable { var modified: Date, stage: Stage, link: String? }
    @Published private var known: [URL: Facts] = [:]
    /// A newer build has been installed over this one.
    @Published var updated = false
    private var updates = UpdateWatcher(.read(Bundle.main.executableURL))
    @Published private(set) var project: Project?
    @Published private(set) var waveforms: [String: Waveform] = [:]
    @Published private(set) var silences: [String: [ClosedRange<Double>]] = [:]
    @Published var selected: UUID?
    @Published var selection: WordSelection?
    /// Asks the text to scroll to a piece. The number makes asking twice for the same one count.
    struct Reveal: Equatable { var piece: UUID; var n: Int }
    @Published private(set) var reveal: Reveal?
    @Published var tab = Tab.edit
    /// Where the manual is open, and what is searched in it.
    @Published var manualAt: String?
    @Published var manualSearch = ""
    @Published var prefs = Preferences.load() { didSet { if prefs != oldValue { preferencesChanged(from: oldValue) } } }
    /// Pauses at least this long are shown and shortened, in seconds.
    var pauseMinimum: Double { get { prefs.pauseMinimum } set { prefs.pauseMinimum = newValue } }
    var pauseTarget: Double { get { prefs.pauseTarget } set { prefs.pauseTarget = newValue } }
    /// How loud each file is, in LUFS.
    private var loudness: [String: Double] = [:]
    @Published private(set) var exporting: Double?
    @Published var message: String? { didSet { if let message { Log.add("message: \(message)"); if Tour.folder != nil { print("  message:", message) } } } }
    @Published var choices: [URL] = []
    @Published private(set) var busy: String?
    @Published private(set) var transcribing: Set<UUID> = []

    private let player = AVPlayer(), original = AVPlayer()
    private var stopAt: Double?
    private var exportTask: Task<Void, Never>?
    private var undoStack: [Project] = [], redoStack: [Project] = []
    private var savedAt = Date.distantPast
    private var dirty = false
    private var saveTask: Task<Void, Never>?, buildTask: Task<Void, Never>?, waveTask: Task<Void, Never>?, importTask: Task<Void, Never>?
    private var watcher: Timer?

    init() {
        for p in [player, original] { p.defaultRate = Float(prefs.speed) }
        prefs.applyLook()
        Log.add("started \(Build.label), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        refresh()
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow(); Log.add("quit"); Log.flush() }
        }
        // Another program (Claude Code, a script) may change the open project.
        watcher = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfChanged(); self?.lookForUpdate() }
        }
        let last = UserDefaults.standard.string(forKey: "lastProject").map { URL(fileURLWithPath: $0) }
        if let e = entries.first(where: { $0.url.path == last?.path }) ?? entries.first { open(e.url) }
    }

    private func tick(_ t: Double) {
        guard transport.playing, t.isFinite else { return }
        transport.time = t
        if let end = stopAt, t >= end { pause() }
    }

    // MARK: Settings

    private func preferencesChanged(from old: Preferences) {
        prefs.save()
        if prefs.pauseMinimum != old.pauseMinimum || prefs.silenceLevel != old.silenceLevel { measurePauses() }
        if prefs.levels != old.levels || prefs.loudness != old.loudness || prefs.fade != old.fade { rebuild() }
        if prefs.speed != old.speed {
            for p in [player, original] { p.defaultRate = Float(prefs.speed); if p.rate > 0 { p.rate = Float(prefs.speed) } }
        }
        if prefs.look != old.look { prefs.applyLook() }
    }
    var sound: Sound {
        Sound(gains: prefs.levels ? loudness.mapValues { Loudness.gain(from: $0, to: prefs.loudness) } : [:], fade: prefs.fade / 1000)
    }
    /// All the text of the app, a tenth at a time; 0 goes back to the normal size.
    func zoomText(_ n: Double) {
        let r = Preferences.scales
        prefs.scale = n == 0 ? 1 : min(r.upperBound, max(r.lowerBound, ((prefs.scale + n / 10) * 10).rounded() / 10))
    }

    /// What is heard, speaker by speaker.
    var cleanText: String {
        (project?.placed ?? []).compactMap { pl in
            let t = Tokens.of(pl.piece)
            let s = t.isEmpty ? pl.piece.transcript?.text ?? "" : pl.piece.visible(t).filter { !pl.piece.isDeleted(t[$0]) }.map { t[$0].text }.joined(separator: " ")
            return s.isEmpty ? nil : "\(pl.piece.speaker):\n\(s)"
        }.joined(separator: "\n\n")
    }
    func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cleanText, forType: .string) }

    // MARK: Projects

    func refresh() { entries = library.files.map(Entry.init); readFacts() }

    /// The open episode, as it is now; the others, as they are in their file.
    func facts(of e: Entry) -> Facts? {
        if e.url == file, let p = project { return Facts(modified: savedAt, stage: p.stage, link: p.link) }
        return known[e.url]
    }
    private func readFacts() {
        let had = known, urls = entries.map(\.url)
        Task {
            known = await Task.detached(priority: .utility) {
                var out: [URL: Facts] = [:]
                for u in urls {
                    let m = Library.modified(u)
                    if let f = had[u], f.modified == m { out[u] = f } else if let p = try? Library.load(u) { out[u] = Facts(modified: m, stage: p.stage, link: p.link) }
                }
                return out
            }.value
        }
    }

    /// Only addresses that open something in another app or in the browser, never a file or a script.
    static func linkURL(_ s: String) -> URL? {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = u.scheme?.lowercased(), scheme.count > 1, !["file", "javascript", "data"].contains(scheme) else { return nil }
        return u
    }
    func setLink(_ s: String?, of e: Entry) {
        let new = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard new.isEmpty || Self.linkURL(new) != nil else { message = "That isn't an address. It has to start like obsidian:// or https://"; return }
        open(e.url)
        guard file == e.url else { return }
        change(rebuilds: false) { $0.link = new.isEmpty ? nil : new }
    }

    func openManual(_ topic: String) { manualSearch = ""; manualAt = topic; tab = .manual }

    /// Claude Code opens with the episode explained, and the person writes what to change.
    func openInClaude() {
        saveNow()
        guard let u = file, let p = project, let link = ClaudeCode.link(for: u, p) else { return }
        if Tour.folder == nil, NSWorkspace.shared.urlForApplication(toOpen: link) != nil, NSWorkspace.shared.open(link) { Log.add("opened “\(p.name)” in Claude Code"); return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ClaudeCode.prompt(for: u, p), forType: .string)
        message = "Claude Code was not found on this Mac. What it needs to know about this episode has been copied: paste it in any agent that can change files."
    }

    private func lookForUpdate() {
        if !updated, updates.isNew(.read(Bundle.main.executableURL)) { updated = true; Log.add("a newer build has been installed") }
    }
    var canRestart: Bool { !recorder.isRecording && !recorder.saving && exporting == nil && transcribing.isEmpty && busy == nil }
    func restart() { guard canRestart else { return }; pause(); saveNow(); Log.add("restarting"); Relauncher.restart() }

    func open(_ u: URL) {
        guard u != file else { return }
        saveNow()
        do {
            let p = try Library.load(u)
            pause()
            file = u; savedAt = Library.modified(u)
            undoStack = []; redoStack = []; selected = nil; selection = nil; waveforms = [:]; silences = [:]; loudness = [:]; Tokens.forget()
            project = p
            transport.time = min(p.position, p.duration)
            if Tour.folder == nil { UserDefaults.standard.set(u.path, forKey: "lastProject") }
            Log.add("opened “\(p.name)”, \(p.pieces.count) pieces, \(clock(p.duration))")
            rebuild(); loadWaveforms(); readFacts()
        } catch { message = "“\(u.lastPathComponent)” could not be opened: \(error.localizedDescription)" }
    }

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.prompt = "Import"; p.message = "Choose the folder with the voice notes of the episode. Your files are never changed."
        if p.runModal() == .OK, let u = p.url { importFolder(u) }
    }

    func importFolder(_ folder: URL) {
        busy = "Looking for audio…"
        Task {
            let found = await Task.detached { Importer.candidates(in: folder) }.value
            busy = nil
            if found.count > 1 { choices = found } else { load(found.first ?? folder) }
        }
    }

    func load(_ folder: URL) {
        choices = []
        let away = Importer.onlyInCloud(folder)
        away.forEach { try? FileManager.default.startDownloadingUbiquitousItem(at: $0.resolvingSymlinksInPath()) }
        busy = away.isEmpty ? "Reading \(folder.lastPathComponent)…" : "Waiting for iCloud to download \(away.count) files…"
        importTask = Task {
            do {
                let (read, skipped) = try await Task.detached { try await Importer.project(from: folder, name: Self.projectName(for: folder)) }.value
                if Task.isCancelled { return }
                busy = nil
                var p = read; p.gap = prefs.gap
                let u = library.newFile(for: p.name)
                try Library.save(p, to: u)
                Log.add("imported \(p.pieces.count) recordings from \(folder.path)")
                refresh(); open(u)
                if !skipped.isEmpty { message = "These files could not be opened and were left out: \(skipped.joined(separator: ", "))" }
            } catch { if !Task.isCancelled { busy = nil; message = error.localizedDescription } }
        }
    }

    /// Stops waiting. Nothing has been saved yet at that point.
    func cancelImport() { importTask?.cancel(); importTask = nil; busy = nil }

    /// “audio”, “raw”… say little, so the parent folder goes first.
    nonisolated static func projectName(for folder: URL) -> String {
        let c = folder.standardizedFileURL.pathComponents.suffix(3)
        guard c.count == 3 else { return folder.lastPathComponent }
        return c.first { $0.contains(where: \.isNumber) || $0.contains("-") } ?? folder.lastPathComponent
    }

    func trash(_ e: Entry) {
        if e.url == file { pause(); saveNow(); file = nil; project = nil; player.replaceCurrentItem(with: nil) }
        do { try FileManager.default.trashItem(at: e.url, resultingItemURL: nil); Log.add("moved “\(e.name)” to the Trash") } catch { message = error.localizedDescription }
        refresh()
    }

    // MARK: Changes, undo and saving

    func change(rebuilds: Bool = true, _ body: (inout Project) -> Void) {
        guard var p = project else { return }
        let old = p
        body(&p)
        guard p != old else { return }
        undoStack.append(old); if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
        apply(p, rebuilds: rebuilds)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() { guard let p = undoStack.popLast(), let now = project else { return }; redoStack.append(now); apply(p, rebuilds: true) }
    func redo() { guard let p = redoStack.popLast(), let now = project else { return }; undoStack.append(now); apply(p, rebuilds: true) }

    private func apply(_ p: Project, rebuilds: Bool) {
        // Keep the playhead on the same words when a piece before it goes in or out.
        let exported = project?.exported, anchor = place(at: transport.time).map { ($0.id, $0.piece.source(at: transport.time - $0.start)) }
        project = p
        project?.exported = exported  // undoing an edit doesn't undo an export
        if let s = selection, !p.pieces.contains(where: { $0.id == s.piece }) { selection = nil }
        if rebuilds {
            if let (id, offset) = anchor, let now = p.placed.first(where: { $0.id == id }) { transport.time = now.start + now.piece.heard(at: offset) }
            transport.time = min(transport.time, p.duration)
            rebuild()
        }
        scheduleSave()
    }

    private func scheduleSave() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { saveNow() } }
    }

    func saveNow() {
        saveTask?.cancel()
        guard var p = project, let u = file, dirty || abs(p.position - transport.time) > 0.05 else { return }
        // Never over somebody else's version: theirs is loaded instead by reloadIfChanged.
        if !dirty, Library.modified(u) != savedAt { return }
        p.position = transport.time
        project?.position = p.position
        do { try Library.save(p, to: u); savedAt = Library.modified(u); dirty = false }
        catch { message = "The project could not be saved: \(error.localizedDescription)" }
    }

    private func reloadIfChanged() {
        guard let u = file, !dirty, FileManager.default.fileExists(atPath: u.path) else { return }
        let m = Library.modified(u)
        guard m != savedAt else { return }
        savedAt = m
        // A half-written or wrong file is ignored: what is on screen stays.
        guard let p = try? Library.load(u), p != project else { return }
        if let now = project { undoStack.append(now); redoStack = [] }
        project = p
        transport.time = min(transport.time, p.duration)
        rebuild(); loadWaveforms()
    }

    // MARK: Pieces

    func toggle(_ id: UUID) { change { p in if let i = p.pieces.firstIndex(where: { $0.id == id }) { p.pieces[i].included.toggle() } } }
    func setSpeaker(_ name: String, for id: UUID) {
        let n = name.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
        change { p in if let i = p.pieces.firstIndex(where: { $0.id == id }) { p.pieces[i].speaker = n } }
    }
    func rename(speaker: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
        change { p in for i in p.pieces.indices where p.pieces[i].speaker == speaker { p.pieces[i].speaker = n } }
    }

    func place(at t: Double) -> Project.Placed? { project?.placed.last { $0.start <= t + 0.001 } }

    private func loadWaveforms() {
        waveTask?.cancel()
        guard let p = project else { return }
        let urls = p.pieces.map(\.url).filter { waveforms[$0.path] == nil }, cache = cache
        waveTask = Task {
            for u in urls {
                let r = await Task.detached(priority: .utility) { () -> (Waveform, Double?)? in
                    guard let w = try? Waveform.load(u, cache: cache) else { return nil }
                    return (w, try? Loudness.load(u, cache: cache))
                }.value
                if Task.isCancelled { return }
                if let r { waveforms[u.path] = r.0; silences[u.path] = r.0.silences(minimum: prefs.pauseMinimum, level: prefs.silenceLevel / 100); loudness[u.path] = r.1 }
            }
            // Once, when all are known: each time stops the playback for a moment.
            if !urls.isEmpty, prefs.levels { rebuild() }
        }
    }

    private func measurePauses() { silences = waveforms.mapValues { $0.silences(minimum: prefs.pauseMinimum, level: prefs.silenceLevel / 100) } }

    // MARK: Editing by text

    func edit(_ id: UUID, _ body: (inout Piece) -> Void) { change { p in if let i = p.pieces.firstIndex(where: { $0.id == id }) { body(&p.pieces[i]) } } }
    func piece(_ id: UUID?) -> Piece? { project?.pieces.first { $0.id == id } }
    private var selectedPiece: Piece? { piece(selection?.piece) }

    /// The cuts under the selection.
    var selectedCuts: [Cut] {
        guard let s = selection, let p = selectedPiece else { return [] }
        if let r = s.pause { return p.shortening(of: r).map { [$0] } ?? [] }
        let t = Tokens.of(p)
        return p.cuts.filter { c in !c.pause && s.tokens.contains { t.indices.contains($0) && t[$0].middle >= c.start && t[$0].middle < c.end } }
    }
    var canRestore: Bool { !selectedCuts.isEmpty }
    var canDelete: Bool {
        guard let s = selection, let p = selectedPiece else { return false }
        if let r = s.pause { return p.shortening(of: r) == nil && r.upperBound - r.lowerBound > pauseTarget + 0.05 }
        let t = Tokens.of(p)
        return s.tokens.contains { t.indices.contains($0) && !p.isDeleted(t[$0]) }
    }
    func deleteSelection() {
        guard canDelete, let s = selection, let p = selectedPiece else { return }
        if let r = s.pause { edit(p.id) { $0.shorten(r, to: pauseTarget) } }
        else { edit(p.id) { $0.setDeleted(true, s.tokens, tokens: Tokens.of(p), wave: waveforms[p.file]) } }
    }
    func restoreSelection() {
        guard canRestore, let s = selection, let p = selectedPiece else { return }
        if let r = s.pause { edit(p.id) { $0.restorePause(r) } }
        else { edit(p.id) { $0.setDeleted(false, s.tokens, tokens: Tokens.of(p), wave: waveforms[p.file]) } }
    }
    /// For a fragment of a long recording: the piece becomes just those words.
    func keepOnlySelection() {
        guard let s = selection, s.pause == nil, let p = selectedPiece else { return }
        let t = Tokens.of(p), seen = p.visible(t), r = s.tokens.clamped(to: seen)
        guard !r.isEmpty else { return }
        let w = p.window, wave = waveforms[p.file]
        let before = r.lowerBound > seen.lowerBound ? t[r.lowerBound - 1].end : w.start, after = r.upperBound < seen.upperBound ? t[r.upperBound].start : w.end
        let a = t[r.lowerBound].start, b = t[r.upperBound - 1].end
        let from = wave?.quietest(near: a, from: max(w.start, max(before, a - 0.25) - 0.05), to: a + 0.03) ?? a
        let to = wave?.quietest(near: b, from: b - 0.03, to: min(w.end, min(after, b + 0.25) + 0.05)) ?? b
        edit(p.id) { $0.from = from; $0.to = to }
    }

    struct Pauses { var count = 0, seconds = 0.0 }
    /// What shortening every long pause would do.
    var pausesToShorten: Pauses {
        var out = Pauses()
        for p in project?.pieces ?? [] where p.included {
            var q = p; for r in silences[p.file] ?? [] where p.shortening(of: r) == nil { let n = q.cuts.count; q.shorten(r, to: pauseTarget); if q.cuts.count > n { out.count += 1 } }
            out.seconds += p.length - q.length
        }
        return out
    }
    var shortened: Int { (project?.pieces ?? []).reduce(0) { $0 + $1.cuts.filter(\.pause).count } }
    func shortenPauses() {
        change { p in for i in p.pieces.indices where p.pieces[i].included { for r in silences[p.pieces[i].file] ?? [] { p.pieces[i].shorten(r, to: pauseTarget) } } }
    }
    func restorePauses() { change { p in for i in p.pieces.indices { p.pieces[i].cuts.removeAll(where: \.pause) } } }

    // MARK: Recording

    /// From anywhere, one step: the tab opens already recording.
    func newRecording() { tab = .record; if !recorder.isRecording { recorder.record() } }

    /// A finished recording becomes an episode, or a piece of the open one after the selected piece.
    func take(_ u: URL, seconds: Double, speaker: String, name: String, newEpisode: Bool) throws {
        let piece = Piece(file: u.path, duration: seconds, speaker: speaker)
        if !newEpisode, project != nil {
            let next = afterSelected
            change { p in p.pieces.insert(piece, at: next.flatMap { o in p.pieces.firstIndex { $0.id == o } } ?? p.pieces.count) }
            loadWaveforms()
        } else {
            let f = library.newFile(for: name)
            try Library.save(Project(name: name, folder: u.deletingLastPathComponent().path, gap: prefs.gap, pieces: [piece]), to: f)
            refresh(); open(f)
        }
        Log.add("recorded \(clock(seconds)) in \(u.lastPathComponent)")
        tab = .edit; show(piece.id)
    }

    // MARK: Order

    /// Moves a piece before another, or to the end.
    func move(_ id: UUID, before other: UUID?) {
        guard id != other else { return }
        change { p in
            guard let i = p.pieces.firstIndex(where: { $0.id == id }) else { return }
            let x = p.pieces.remove(at: i)
            p.pieces.insert(x, at: other.flatMap { o in p.pieces.firstIndex { $0.id == o } } ?? p.pieces.count)
        }
    }
    func shift(_ n: Int) {
        guard let id = selected, let i = project?.pieces.firstIndex(where: { $0.id == id }), project!.pieces.indices.contains(i + n) else { return }
        change { $0.pieces.swapAt(i, i + n) }
        show(id)
    }
    func split() {
        guard let pl = place(at: transport.time), transport.time <= pl.end,
              let (a, b) = pl.piece.split(at: pl.piece.source(at: transport.time - pl.start), wave: waveforms[pl.piece.file]) else {
            message = "Move the playhead inside a piece to split it."; return
        }
        change { p in if let i = p.pieces.firstIndex(where: { $0.id == pl.id }) { p.pieces[i] = a; p.pieces.insert(b, at: i + 1) } }
        selection = nil; selected = b.id
    }
    func remove(_ id: UUID) { change { $0.pieces.removeAll { $0.id == id } }; if selected == id { selected = nil } }

    func chooseAudio(before other: UUID?) {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = true; p.allowedContentTypes = [.audio, .movie]
        p.prompt = "Add"; p.message = "Choose recordings to add to this episode. Your files are never changed."
        if p.runModal() == .OK { insert(p.urls, before: other) }
    }
    /// The piece after the selected one, which is where new audio goes.
    var afterSelected: UUID? {
        guard let p = project, let i = p.pieces.firstIndex(where: { $0.id == selected }), i + 1 < p.pieces.count else { return nil }
        return p.pieces[i + 1].id
    }
    func insert(_ files: [URL], before other: UUID?) {
        let files = Importer.ordered(files.filter(Importer.isAudio))
        guard !files.isEmpty, let target = file else { return }
        let away = Importer.onlyInCloud(files)
        away.forEach { try? FileManager.default.startDownloadingUbiquitousItem(at: $0.resolvingSymlinksInPath()) }
        busy = away.isEmpty ? "Adding audio…" : "Waiting for iCloud to download \(away.count) files…"
        importTask = Task {
            let added = await Task.detached { () -> [Piece] in
                var out: [Piece] = []
                for f in files { if let p = await Importer.piece(from: f, speaker: "Added") { out.append(p) } }
                return out
            }.value
            guard !Task.isCancelled, file == target else { return }
            busy = nil
            change { p in p.pieces.insert(contentsOf: added, at: other.flatMap { o in p.pieces.firstIndex { $0.id == o } } ?? p.pieces.count) }
            loadWaveforms()
            if let id = added.first?.id { show(id) }
            if added.count < files.count { message = "\(files.count - added.count) files could not be opened and were not added." }
        }
    }
    func show(_ id: UUID) { selected = id; reveal = Reveal(piece: id, n: (reveal?.n ?? 0) + 1) }

    // MARK: Export

    func chooseExport() {
        guard let f = file else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.wav]; p.nameFieldStringValue = f.deletingPathExtension().lastPathComponent + ".wav"
        p.message = "WAV, 48 kHz, \(prefs.bits) bits: the episode as you hear it."
        if p.runModal() == .OK, let u = p.url { export(to: u, reveal: true) }
    }
    func export(to u: URL, reveal: Bool) {
        guard let p = project, let source = file, exporting == nil else { return }
        // Writing over one of the recordings would destroy it.
        guard !p.pieces.contains(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL == u.resolvingSymlinksInPath().standardizedFileURL }) else {
            message = "That file is one of the recordings of this episode. Choose another name."; return
        }
        exporting = 0
        let bits = prefs.bits, target = prefs.levels ? prefs.loudness : nil, cache = cache, base = sound
        exportTask = Task {
            defer { exporting = nil }
            let work = Task.detached {
                // A recording that wasn't measured yet is measured now.
                var sound = base
                if let target {
                    for f in Set(p.pieces.filter(\.included).map(\.file)) where sound.gains[f] == nil {
                        try Task.checkCancellation()
                        if let l = try? Loudness.load(URL(fileURLWithPath: f), cache: cache) { sound.gains[f] = Loudness.gain(from: l, to: target) }
                    }
                }
                try await Assembly.exportWAV(p, to: u, sound: sound, bits: bits) { x in Task { @MainActor [weak self] in if let e = self?.exporting, x - e > 0.01 { self?.exporting = x } } }
            }
            do {
                try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                Log.add("exported “\(p.name)”, \(clock(p.duration)), to \(u.path)")
                if file == source { project?.exported = p.fingerprint; scheduleSave() }
                else if var q = try? Library.load(source) { q.exported = p.fingerprint; try? Library.save(q, to: source); readFacts() }
                if reveal { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
    func cancelExport() { exportTask?.cancel() }

    // MARK: Playback

    private func rebuild() {
        buildTask?.cancel()
        guard let p = project else { return }
        let resume = transport.playing, sound = sound
        player.pause()
        buildTask = Task {
            let built = await Assembly.build(p, sound: sound), missing = built.missing
            if Task.isCancelled { return }
            let item = AVPlayerItem(asset: built.composition)
            item.audioMix = built.mix
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: transport.time, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
            if Task.isCancelled { return }
            if resume { player.play() }
            if !missing.isEmpty { message = "These files are missing or can't be opened: \(missing.joined(separator: ", "))" }
        }
    }

    func mute() { player.isMuted = true; original.isMuted = true }
    func playPause() {
        if original.rate > 0 { original.pause() } else if transport.playing { pause() } else { play() }
    }

    /// The seconds around the selected cut: the recording as it was, or the episode as it is.
    func hear(original asItWas: Bool) {
        let cuts = selectedCuts
        guard let p = selectedPiece, let a = cuts.map(\.start).min(), let b = cuts.map(\.end).max() else { return }
        pause(); original.pause()
        let margin = prefs.margin
        if asItWas {
            let item = AVPlayerItem(asset: AVURLAsset(url: p.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
            item.forwardPlaybackEndTime = CMTime(seconds: min(p.duration, b + margin), preferredTimescale: 48000)
            original.replaceCurrentItem(with: item)
            original.seek(to: CMTime(seconds: max(0, a - margin), preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
            // At the volume it has in the episode, so that only the cut is different.
            let gain = sound.gains[p.file] ?? 1
            Task { item.audioMix = await Assembly.mix(for: item.asset, gain: gain); if original.currentItem === item { original.play() } }
        } else if let pl = project?.placed.first(where: { $0.id == p.id }) {
            let at = pl.start + p.heard(at: a)
            seek(at - margin); play(); stopAt = min(at + p.heard(at: b) - p.heard(at: a) + margin, project!.duration)
        } else { message = "This piece is left out of the episode. Include it to hear the edit." }
    }
    var hearingOriginal: Bool { original.rate > 0 }
    func play() {
        guard let p = project, p.duration > 0 else { return }
        if transport.time >= p.duration - 0.05 { seek(0) }
        original.pause(); stopAt = nil
        transport.playing = true; player.play()
    }
    func pause() { guard transport.playing else { return }; transport.playing = false; stopAt = nil; player.pause(); saveNow() }
    func seek(_ t: Double) {
        let t = min(max(0, t), project?.duration ?? 0)
        transport.time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    /// `offset` is a time of the recording, whatever has been cut before it.
    func seek(piece id: UUID, offset: Double, reveal: Bool = true) {
        if reveal { show(id) } else { selected = id }
        guard let pl = project?.placed.first(where: { $0.id == id }) else { return }
        seek(pl.start + pl.piece.heard(at: offset))
    }
    func step(_ n: Int) {
        guard let pl = project?.placed, !pl.isEmpty else { return }
        let i = pl.lastIndex { $0.start <= transport.time + 0.001 } ?? 0
        let j = min(max(0, i + n), pl.count - 1)
        seek(piece: pl[j].id, offset: pl[j].piece.window.start)
    }

    // MARK: Transcription

    /// Pieces of the episode without a time for every word.
    var pending: [Piece] { (project?.pieces ?? []).filter { $0.included && ($0.transcript?.words ?? []).isEmpty } }
    /// Seconds that would be sent, so the cost is known before accepting. A file used twice is sent once.
    var pendingSeconds: Double { Dictionary(pending.map { ($0.file, $0.duration) }) { a, _ in a }.values.reduce(0, +) }

    /// With an OpenAI key, its text and the word times of this Mac. Without one, or if `here`, everything on this Mac.
    func transcribe(_ pieces: [Piece], here: Bool = false) {
        let key = here ? nil : OpenAI.key
        var spoken = prefs.language
        // This Mac needs to know the language beforehand: the one in Settings, or the one of the text there already is.
        if key == nil, spoken.isEmpty { spoken = MacSpeech.language(of: (project?.pieces ?? []).compactMap { $0.transcript?.text }) }
        guard key != nil || !spoken.isEmpty else { message = "Choose the spoken language in Settings, so this Mac can transcribe it."; return }
        let language = spoken, target = file, cache = cache
        transcribing.formUnion(pieces.map(\.id))
        Task {
            defer { transcribing.subtract(pieces.map(\.id)) }
            await withTaskGroup(of: (String, Result<Transcript, Error>).self) { group in
                var left = Array(Set(pieces.map(\.file))), running = 0
                while !left.isEmpty || running > 0 {
                    while running < 3, let f = left.popLast() {
                        group.addTask { (f, await Self.transcript(of: URL(fileURLWithPath: f), language: language, key: key, cache: cache)) }
                        running += 1
                    }
                    guard let (f, result) = await group.next() else { return }
                    running -= 1
                    guard file == target else { group.cancelAll(); return }
                    switch result {
                    case .success(let t):
                        Log.add("transcribed \((f as NSString).lastPathComponent) \(key == nil ? "on this Mac" : "with OpenAI"), \(t.words.count) words")
                        change(rebuilds: false) { p in for i in p.pieces.indices where p.pieces[i].file == f { p.pieces[i].transcript = t } }
                        transcribing.subtract(pieces.filter { $0.file == f }.map(\.id))
                    case .failure(let e): message = e.localizedDescription; left = []
                    }
                }
            }
        }
    }

    nonisolated private static func transcript(of u: URL, language: String, key: String?, cache: URL) async -> Result<Transcript, Error> {
        do {
            guard let key else { return .success(try await MacSpeech.transcribe(u, language: language)) }
            let breaks = (try? Waveform.load(u, cache: cache))?.breaks() ?? []
            let t = try await OpenAI.transcribe(u, language: language, key: key, breaks: breaks)
            return .success(await MacSpeech.retimed(t, u, language: language))
        } catch { return .failure(error) }
    }
}
