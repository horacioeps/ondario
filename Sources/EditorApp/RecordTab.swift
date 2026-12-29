import AVFoundation
import EditorCore
import SwiftUI

/// Recording by voice alone: one key to record, one to go back a phrase and say it again.
@MainActor final class RecordModel: ObservableObject {
    enum State { case still, starting, leadIn, recording, listening }
    @Published private(set) var state = State.still
    @Published private(set) var recording = Recording()
    /// Where the next thing goes. If there is something after it, it is replaced.
    @Published private(set) var head = 0.0
    /// A stretch to say again; what follows it stays.
    @Published var range: ClosedRange<Double>?
    @Published private(set) var live: [UInt8] = []
    @Published private(set) var kept: [UInt8] = []
    @Published private(set) var level = 0.0
    @Published var name = ""
    @Published private(set) var saving = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    weak var editor: Editor?
    private let folder: URL
    private var engine: AVAudioEngine?
    private let sink = Recorder()
    private var files: [String: [UInt8]] = [:]
    private var undoStack: [Recording] = [], redoStack: [Recording] = []
    private let player = AVPlayer()
    private var timer: Timer?, playing: Task<Void, Never>?, starting: Task<Void, Never>?, stopAt = 0.0
    private var liveFile = "", liveEnd = Double.infinity
    /// The tests give a sound here instead of the microphone.
    var fake: ((Recorder) -> Void)?

    init(library: Library) {
        folder = library.folder.appendingPathComponent("Recordings/In Progress")
        rescue()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.microphoneChanged() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
    }

    var isRecording: Bool { state == .recording || state == .leadIn || state == .starting }
    var isEmpty: Bool { recording.takes.isEmpty && state == .still }
    var liveSeconds: Double { Double(live.count) / Waveform.rate }
    /// The time shown: where the voice is going now.
    var now: Double { state == .recording ? head + liveSeconds : head }
    var total: Double { state == .recording ? now + max(0, recording.duration - liveEnd) : recording.duration }
    /// Everything as it would be if recording stopped now.
    var picture: [UInt8] {
        guard state == .recording else { return kept }
        let a = min(kept.count, Int((head * Waveform.rate).rounded())), b = liveEnd.isFinite ? min(kept.count, Int(liveEnd * Waveform.rate)) : kept.count
        return Array(kept[..<a]) + live + (b < kept.count ? Array(kept[b...]) : [])
    }

    // MARK: The keys

    /// Space.
    func toggle() { if state == .still { record() } else { pause() } }

    /// ←  While recording, one press is enough: it goes back a phrase, lets you hear what comes before and records again.
    func back() {
        let again = isRecording, at = now, was = state
        if again { pause() } else if state == .listening { pause() }
        range = nil
        // Another press during the lead-in goes back one more phrase.
        head = phraseStart(before: was == .leadIn || was == .starting ? head + 0.55 : at, in: kept)
        if again { record() }
    }
    func forward() { guard !isRecording else { return }; if state == .listening { pause() }; range = nil; head = min(recording.duration, phraseStart(after: head, in: kept)) }
    func go(to t: Double) { guard !isRecording else { return }; if state == .listening { pause() }; range = nil; head = min(max(0, t), recording.duration) }
    func select(_ a: Double, _ b: Double) {
        guard !isRecording else { return }
        let r = max(0, min(a, b))...min(recording.duration, max(a, b, 0.01)); range = r.upperBound - r.lowerBound > 0.15 ? r : nil; head = r.lowerBound
    }

    // MARK: Recording

    func record() {
        guard state == .still || state == .listening, !saving else { return }
        if state == .listening { pause() }
        editor?.pause()
        if recording.takes.isEmpty, name.isEmpty { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"; name = "Recording " + f.string(from: Date()) }
        state = .starting
        starting = Task {
            let ready = await microphone()
            // Another press has started again in the meantime: that one is in charge.
            if Task.isCancelled { return }
            guard ready, state == .starting else { if state == .starting { state = .still }; return }
            // The seconds before, so that the voice and the rhythm match.
            let lead = editor?.prefs.leadIn ?? 0
            if head > 0.3, lead > 0 { state = .leadIn; play(from: max(0, head - lead), to: head) { [weak self] in self?.write(skipping: 0.08) } } else { write(skipping: 0) }
        }
    }

    private func write(skipping seconds: Double) {
        let u = folder.appendingPathComponent("take-\(UUID().uuidString.prefix(8)).caf")
        do {
            try sink.start(u, rate: engine?.inputNode.outputFormat(forBus: 0).sampleRate ?? 48000, skipping: seconds)
            liveFile = u.path; liveEnd = range?.upperBound ?? .infinity; live = []
            recording.pending = .init(file: u.path, start: head, end: min(liveEnd, 1e9)); store()
            state = .recording; tick()
        } catch { state = .still; editor?.message = "The recording could not be started: \(error.localizedDescription)" }
    }

    /// Stops whatever is going on. What was recorded takes its place.
    func pause() {
        starting?.cancel(); playing?.cancel(); player.pause()
        let was = state
        state = .still
        guard was == .recording else { return }
        let s = sink.stop()
        files[liveFile] = s.peaks
        var next = recording; next.pending = nil
        if s.seconds >= 0.03 { next.replace(head, liveEnd, with: .init(file: liveFile, from: 0, to: s.seconds)); head += s.seconds } else { try? FileManager.default.removeItem(atPath: liveFile) }
        // After replacing a part, the next thing goes at the end and not over what follows.
        if liveEnd.isFinite { head = next.duration }
        live = []; range = nil
        commit(next)
        if let f = s.failure { editor?.message = "The recording stopped: \(f). What there was up to then is safe." }
    }

    private func commit(_ next: Recording) {
        var before = recording; before.pending = nil
        if next != before { undoStack.append(before); redoStack = [] }
        apply(next)
    }
    private func apply(_ r: Recording) {
        recording = r; kept = r.peaks(files); head = min(head, r.duration)
        canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty; store()
    }
    func undo() { guard state == .still, let r = undoStack.popLast() else { return }; redoStack.append(recording); range = nil; apply(r); head = r.duration }
    func redo() { guard state == .still, let r = redoStack.popLast() else { return }; undoStack.append(recording); range = nil; apply(r); head = r.duration }

    // MARK: Listening

    func listen() {
        if state == .listening { pause(); return }
        guard state == .still, recording.duration > 0 else { return }
        editor?.pause()
        let from = range?.lowerBound ?? (head >= recording.duration - 0.1 ? 0 : head), back = head
        state = .listening
        play(from: from, to: range?.upperBound ?? recording.duration) { [weak self] in self?.state = .still; self?.head = self?.range == nil ? self?.recording.duration ?? 0 : back }
    }

    private func play(from a: Double, to b: Double, then: @escaping () -> Void) {
        playing?.cancel()
        let p = recording.project()
        playing = Task {
            let built = await Assembly.build(p)
            if Task.isCancelled { return }
            let item = AVPlayerItem(asset: built.composition); item.audioMix = built.mix
            player.isMuted = Tour.folder != nil
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: a, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
            if Task.isCancelled { return }
            player.play()
            let limit = Date().addingTimeInterval(b - a + 3)
            while !Task.isCancelled, player.currentTime().seconds < b - 0.02, Date() < limit {
                if state == .listening { head = max(a, player.currentTime().seconds) }
                try? await Task.sleep(for: .milliseconds(15))
            }
            if Task.isCancelled { return }
            player.pause(); then()
        }
    }

    // MARK: Microphone

    private func microphone() async -> Bool {
        if fake != nil { if timer == nil { fake?(sink); run() }; return true }
        if engine?.isRunning == true { return true }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            editor?.message = "Ondalia can't use the microphone. Allow it in System Settings, Privacy & Security, Microphone."; return false
        }
        let e = AVAudioEngine(), f = e.inputNode.outputFormat(forBus: 0), sink = sink
        guard f.sampleRate > 0, f.channelCount > 0 else { editor?.message = "No microphone was found."; return false }
        Self.tap(e.inputNode, f, sink)
        do { try e.start() } catch { editor?.message = "The microphone could not be started: \(error.localizedDescription)"; return false }
        engine = e; run()
        return true
    }
    /// Outside the main actor: macOS calls it from its own audio thread.
    nonisolated private static func tap(_ n: AVAudioInputNode, _ f: AVAudioFormat, _ sink: Recorder) {
        n.installTap(onBus: 0, bufferSize: 1024, format: f) { b, _ in sink.feed(b) }
    }
    private func run() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }
    private func tick() {
        guard state != .still || engine != nil || fake != nil else { return }
        if state == .recording {
            let s = sink.state
            live = s.peaks; level = s.level
            if s.failure != nil { pause() }
        } else { level = sink.level01 }
    }
    /// The microphone is only on while this tab is in use.
    func leave() {
        pause(); engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        timer?.invalidate(); timer = nil; level = 0
    }
    private func microphoneChanged() {
        guard let e = engine, !e.isRunning else { return }
        let was = isRecording
        leave()
        if was { editor?.message = "The microphone changed and the recording paused. Press the space bar to go on." }
    }
    var microphoneName: String { fake != nil ? "Microphone" : AVCaptureDevice.default(for: .audio)?.localizedName ?? "No microphone" }

    // MARK: Files

    private var note: URL { folder.appendingPathComponent("recording.json") }
    private struct Note: Codable { var name: String, recording: Recording }
    private func store() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Note(name: name, recording: recording)).write(to: note, options: .atomic)
    }
    /// What was left unfinished, also after a crash.
    private func rescue() {
        guard let d = try? Data(contentsOf: note), var n = try? JSONDecoder().decode(Note.self, from: d) else { return }
        if let p = n.recording.pending, let f = try? AVAudioFile(forReading: URL(fileURLWithPath: p.file)) {
            n.recording.replace(p.start, p.end, with: .init(file: p.file, from: 0, to: Double(f.length) / f.processingFormat.sampleRate))
        }
        n.recording.pending = nil
        for f in Set(n.recording.takes.map(\.file)) {
            guard let w = try? Waveform.read(URL(fileURLWithPath: f)) else { n.recording.takes.removeAll { $0.file == f }; continue }
            files[f] = w.peaks
        }
        guard !n.recording.takes.isEmpty else { return }
        name = n.name; recording = n.recording; kept = recording.peaks(files); head = recording.duration
    }

    /// Leaves one clean WAV with what is kept, and gives it to the editor.
    func finish(newEpisode: Bool) {
        pause()
        guard recording.duration > 0, !saving, let editor else { return }
        saving = true
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Recording" : name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let dir = folder.deletingLastPathComponent(), r = recording, speaker = editor.prefs.me.isEmpty ? Self.firstName : editor.prefs.me
        var out = dir.appendingPathComponent(title + ".wav"), n = 2
        while FileManager.default.fileExists(atPath: out.path) { out = dir.appendingPathComponent("\(title) \(n).wav"); n += 1 }
        let file = out
        Task {
            defer { saving = false }
            do {
                try await Task.detached { try await Assembly.exportWAV(r.project(), to: file) }.value
                let f = try AVAudioFile(forReading: file), seconds = Double(f.length) / f.processingFormat.sampleRate
                guard abs(seconds - r.duration) < 0.1 else { throw CocoaError(.fileWriteUnknown) }
                try editor.take(file, seconds: seconds, speaker: speaker, name: title, newEpisode: newEpisode)
                discard()
            } catch { editor.message = "The recording could not be saved: \(error.localizedDescription) It is still here, complete." }
        }
    }
    /// The takes go to the Trash, where they can be recovered.
    func discard() {
        leave()
        if FileManager.default.fileExists(atPath: folder.path) {
            do { if Tour.folder == nil { try FileManager.default.trashItem(at: folder, resultingItemURL: nil) } else { try FileManager.default.removeItem(at: folder) } }
            catch { editor?.message = error.localizedDescription; return }
        }
        recording = Recording(); files = [:]; kept = []; live = []; head = 0; range = nil; name = ""; undoStack = []; redoStack = []; canUndo = false; canRedo = false
    }
    static var firstName: String { Tour.folder != nil ? "Me" : NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me" }
}

struct RecordView: View {
    @ObservedObject var editor: Editor
    @ObservedObject var model: RecordModel
    @State private var sure = false
    @Environment(\.textScale) private var scale

    /// With large text or a low window it scrolls instead of pushing the tabs out.
    var body: some View {
        GeometryReader { g in ScrollView { page.frame(height: max(g.size.height, 380 + 190 * scale)) }.scrollBounceBehavior(.basedOnSize) }
            .background(Color(nsColor: .textBackgroundColor))
    }
    private var page: some View {
        VStack(spacing: 18) {
            HStack {
                TextField("Name", text: $model.name, prompt: Text("New recording")).textFieldStyle(.plain).sized(17, .bold).frame(maxWidth: 420)
                Spacer()
                Image(systemName: "mic").foregroundStyle(.secondary)
                Text(model.microphoneName).foregroundStyle(.secondary).lineLimit(1)
                LevelBar(level: model.level)
            }
            VStack(spacing: 2) {
                Text(String(format: "%@.%d", clock(model.now), Int(model.now * 10) % 10)).sized(58, .light).monospacedDigit()
                Text(status).foregroundStyle(model.state == .recording ? .red : .secondary).sized(15)
            }.padding(.top, 8)
            RecordingWave(model: model).explains("replacing-a-part").frame(maxHeight: 220).frame(minHeight: 110)
            HStack(spacing: 34) {
                side("Go Back a Phrase", "arrow.uturn.backward", "←") { model.back() }.explains("when-you-make-a-mistake").disabled(model.now < 0.05)
                Button { model.toggle() } label: {
                    ZStack {
                        Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 3)
                        if model.isRecording { RoundedRectangle(cornerRadius: 7).fill(.red).frame(width: 34, height: 34) } else { Circle().fill(.red).padding(8) }
                    }.frame(width: 84, height: 84).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel(model.isRecording ? "Pause" : "Record")
                side(model.state == .listening ? "Stop" : "Listen", model.state == .listening ? "stop.fill" : "play.fill", "⌘L") { model.listen() }
                    .disabled(model.isRecording || model.recording.takes.isEmpty)
            }
            Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(minHeight: 36)
            Spacer(minLength: 0)
            HStack {
                Button("Start Over…") { sure = true }.disabled(model.recording.takes.isEmpty || model.isRecording)
                Button("Undo") { model.undo() }.disabled(!model.canUndo || model.state != .still)
                Spacer()
                if model.saving { ProgressView().controlSize(.small) }
                if let p = editor.project { Button("Add to “\(p.name)”") { model.finish(newEpisode: false) }.disabled(!ready).lineLimit(1) }
                Button("Make an Episode") { model.finish(newEpisode: true) }.explains("using-the-recording").buttonStyle(.borderedProminent).disabled(!ready)
            }.controlSize(.large)
        }
        .padding(24).frame(maxWidth: 980).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
        .confirmationDialog("Start over?", isPresented: $sure) { Button("Start Over") { model.discard() } } message: { Text("This recording goes to the Trash.") }
        .onDisappear { model.leave() }
    }
    private var ready: Bool { !model.recording.takes.isEmpty && !model.isRecording && !model.saving || model.state == .recording }
    private var status: String {
        switch model.state {
        case .still: model.recording.takes.isEmpty ? "Ready" : model.range != nil ? "Record to replace the selected part" : model.head < model.recording.duration - 0.05 ? "Record to replace from here on" : "Paused"
        case .starting: "Starting…"
        case .leadIn: "Get ready…"
        case .recording: "Recording"
        case .listening: "Listening"
        }
    }
    private var hint: String {
        model.isRecording ? "Made a mistake? Press ← once: it goes back a phrase, plays what comes before and records again.\nPress it more times to go further back. Space pauses."
            : "Space records and pauses. ← and → move by phrases. Click the waveform to go to a point, or drag to replace only that part.\n⌘Z brings back what you recorded over."
    }
    private func side(_ title: String, _ icon: String, _ key: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 5) { Image(systemName: icon).sized(17).frame(minHeight: 24); Text(title).sized(12); Key(key) }.frame(minWidth: 130).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct LevelBar: View {
    let level: Double
    var body: some View {
        let db = 20 * log10(max(level, 0.001)), x = min(1, max(0, (db + 60) / 60))
        ZStack(alignment: .leading) {
            Capsule().fill(.quaternary)
            Capsule().fill(level > 0.97 ? Color.red : db > -40 ? .green : .gray).frame(width: 90 * x)
        }.frame(width: 90, height: 7).help("Microphone level. Red means it is too loud.").accessibilityHidden(true)
    }
}

/// Up to 20 seconds around the head, and the whole recording under it.
private struct RecordingWave: View {
    @ObservedObject var model: RecordModel
    private let seconds = 20.0
    private var from: Double { max(0, min(model.now - seconds * 0.75, max(0, model.total - seconds * 0.75))) }
    @State private var held: Double?

    var body: some View {
        let peaks = model.picture, now = model.now, end = model.state == .recording ? model.total : model.recording.duration
        VStack(spacing: 8) {
            GeometryReader { g in
                Canvas { c, size in
                    let from = held ?? from, wide = size.width / seconds, mid = size.height / 2
                    if let r = model.range { c.fill(Path(CGRect(x: (r.lowerBound - from) * wide, y: 0, width: (r.upperBound - r.lowerBound) * wide, height: size.height)), with: .color(.accentColor.opacity(0.18))) }
                    var kept = Path(), over = Path(), x = 0.0
                    while x < size.width {
                        let t = from + x / wide, i = Int(t * Waveform.rate), j = min(peaks.count, i + max(1, Int(4 / wide * Waveform.rate)))
                        if i < j {
                            let h = max(1, sqrt(Double(peaks[i..<j].max()!) / 255) * mid * 0.95), bar = CGRect(x: x, y: mid - h, width: 2.4, height: h * 2)
                            // What would be replaced is dimmed.
                            if model.state != .recording, model.state != .listening, t >= (model.range?.lowerBound ?? now), t < (model.range?.upperBound ?? .infinity) { over.addRect(bar) } else { kept.addRect(bar) }
                        }
                        x += 4
                    }
                    c.fill(over, with: .color(.secondary.opacity(0.35))); c.fill(kept, with: .color(model.state == .recording ? .red : .accentColor))
                    c.fill(Path(CGRect(x: (now - from) * wide - 1, y: 0, width: 2, height: size.height)), with: .color(.red))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let f = held ?? from; held = f
                        if abs(v.translation.width) > 4 { model.select(f + v.startLocation.x / g.size.width * seconds, f + v.location.x / g.size.width * seconds) }
                    }
                    .onEnded { v in if abs(v.translation.width) <= 4 { model.go(to: (held ?? from) + v.location.x / g.size.width * seconds) }; held = nil })
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8)).clipShape(RoundedRectangle(cornerRadius: 8))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    if end > 0 { Capsule().fill(Color.accentColor.opacity(0.5)).frame(width: max(4, g.size.width * min(1, now / end))) }
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { v in model.go(to: v.location.x / g.size.width * end) })
            }.frame(height: 8).help("The whole recording: click to go to a point")
        }.accessibilityLabel("Waveform of the recording")
    }
}
