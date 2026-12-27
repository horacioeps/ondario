import AVFoundation
import EditorCore
import SwiftUI

/// Playback time on its own, so that only the playhead moves 30 times a second and not the whole window.
@MainActor final class Transport: ObservableObject {
    @Published var time = 0.0
    @Published var playing = false
}

@MainActor final class Editor: ObservableObject {
    struct Entry: Identifiable, Equatable { let url: URL; var id: URL { url }; var name: String { url.deletingPathExtension().lastPathComponent } }

    let library = Library.standard
    let transport = Transport()
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.id)

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var file: URL?
    @Published private(set) var project: Project?
    @Published private(set) var waveforms: [String: Waveform] = [:]
    @Published private(set) var silences: [String: [ClosedRange<Double>]] = [:]
    @Published var selected: UUID?
    @Published var message: String?
    @Published var choices: [URL] = []
    @Published private(set) var busy: String?
    @Published private(set) var transcribing: Set<UUID> = []

    private let player = AVPlayer()
    private var undoStack: [Project] = [], redoStack: [Project] = []
    private var savedAt = Date.distantPast
    private var dirty = false
    private var saveTask: Task<Void, Never>?, buildTask: Task<Void, Never>?, waveTask: Task<Void, Never>?, importTask: Task<Void, Never>?
    private var watcher: Timer?

    init() {
        refresh()
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        // Another program (Claude Code, a script) may change the open project.
        watcher = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfChanged() }
        }
        let last = UserDefaults.standard.string(forKey: "lastProject").map { URL(fileURLWithPath: $0) }
        if let e = entries.first(where: { $0.url.path == last?.path }) ?? entries.first { open(e.url) }
    }

    private func tick(_ t: Double) { if transport.playing, t.isFinite { transport.time = t } }

    // MARK: Projects

    func refresh() { entries = library.files.map(Entry.init) }

    func open(_ u: URL) {
        guard u != file else { return }
        saveNow()
        do {
            let p = try Library.load(u)
            pause()
            file = u; savedAt = Library.modified(u)
            undoStack = []; redoStack = []; selected = nil; waveforms = [:]; silences = [:]
            project = p
            transport.time = min(p.position, p.duration)
            UserDefaults.standard.set(u.path, forKey: "lastProject")
            rebuild(); loadWaveforms()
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
                let (p, skipped) = try await Task.detached { try await Importer.project(from: folder, name: Self.projectName(for: folder)) }.value
                if Task.isCancelled { return }
                busy = nil
                let u = library.newFile(for: p.name)
                try Library.save(p, to: u)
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
        do { try FileManager.default.trashItem(at: e.url, resultingItemURL: nil) } catch { message = error.localizedDescription }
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
        let anchor = place(at: transport.time).map { ($0.id, transport.time - $0.start) }
        project = p
        if rebuilds {
            if let (id, offset) = anchor, let now = p.placed.first(where: { $0.id == id }) { transport.time = now.start + offset }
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
                let r = await Task.detached(priority: .utility) { () -> (Waveform, [ClosedRange<Double>])? in
                    guard let w = try? Waveform.load(u, cache: cache) else { return nil }
                    return (w, w.silences())
                }.value
                if Task.isCancelled { return }
                if let r { waveforms[u.path] = r.0; silences[u.path] = r.1 }
            }
        }
    }

    // MARK: Playback

    private func rebuild() {
        buildTask?.cancel()
        guard let p = project else { return }
        let resume = transport.playing
        player.pause()
        buildTask = Task {
            let (comp, missing) = await Assembly.composition(for: p)
            if Task.isCancelled { return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: comp))
            await player.seek(to: CMTime(seconds: transport.time, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
            if Task.isCancelled { return }
            if resume { player.play() }
            if !missing.isEmpty { message = "These files are missing or can't be opened: \(missing.joined(separator: ", "))" }
        }
    }

    func mute() { player.isMuted = true }
    func playPause() { transport.playing ? pause() : play() }
    func play() {
        guard let p = project, p.duration > 0 else { return }
        if transport.time >= p.duration - 0.05 { seek(0) }
        transport.playing = true; player.play()
    }
    func pause() { guard transport.playing else { return }; transport.playing = false; player.pause(); saveNow() }
    func seek(_ t: Double) {
        let t = min(max(0, t), project?.duration ?? 0)
        transport.time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func seek(piece id: UUID, offset: Double) {
        guard let pl = project?.placed.first(where: { $0.id == id }) else { return }
        selected = id; seek(pl.start + offset)
    }
    func step(_ n: Int) {
        guard let pl = project?.placed, !pl.isEmpty else { return }
        let i = pl.lastIndex { $0.start <= transport.time + 0.001 } ?? 0
        let j = min(max(0, i + n), pl.count - 1)
        seek(piece: pl[j].id, offset: 0)
    }

    // MARK: Transcription

    /// Minutes that would be sent, so the cost is known before accepting.
    var pending: [Piece] { (project?.pieces ?? []).filter { ($0.transcript?.words ?? []).isEmpty } }

    func transcribe(_ pieces: [Piece]) {
        guard let key = OpenAI.key else { message = OpenAI.Failure.noKey.localizedDescription; return }
        let language = UserDefaults.standard.string(forKey: "language") ?? ""
        let target = file
        transcribing.formUnion(pieces.map(\.id))
        Task {
            defer { transcribing.subtract(pieces.map(\.id)) }
            for piece in pieces {
                do {
                    let t = try await OpenAI.transcribe(piece.url, language: language, key: key)
                    guard file == target else { return }
                    change(rebuilds: false) { p in if let i = p.pieces.firstIndex(where: { $0.id == piece.id }) { p.pieces[i].transcript = t } }
                    transcribing.remove(piece.id)
                } catch { message = error.localizedDescription; return }
            }
        }
    }
}
