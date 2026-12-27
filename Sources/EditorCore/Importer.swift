import AVFoundation

/// Turns a folder of voice notes into a project, in the order they were recorded.
public enum Importer {
    static let extensions: Set<String> = ["opus", "ogg", "oga", "m4a", "mp3", "wav", "flac", "aac", "aif", "aiff", "caf", "mp4", "mov"]

    public enum Failure: LocalizedError {
        case noAudio(String)
        public var errorDescription: String? {
            switch self { case .noAudio(let f): return "There are no audio files that can be opened in “\(f)”." }
        }
    }

    public static func audioFiles(in folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return all.filter { extensions.contains($0.pathExtension.lowercased()) }
    }

    /// The folder itself if it has audio; otherwise its subfolders that do, up to three levels down.
    public static func candidates(in folder: URL, depth: Int = 3) -> [URL] {
        if !audioFiles(in: folder).isEmpty { return [folder] }
        guard depth > 0 else { return [] }
        let subs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return subs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            .flatMap { candidates(in: $0, depth: depth - 1) }
    }

    /// Files that iCloud has taken off this Mac. Reading one waits until it is downloaded again.
    public static func onlyInCloud(_ folder: URL) -> [URL] {
        onlyInCloud(audioFiles(in: folder))
    }
    public static func onlyInCloud(_ files: [URL]) -> [URL] {
        files.filter { u in
            var s = stat()
            return stat(u.path, &s) == 0 && s.st_flags & UInt32(SF_DATALESS) != 0
        }
    }

    struct Info: Equatable { var order: [Int]?; var speaker: String?; var kind: String }

    /// Understands EP_R01_03_name_answer, the names WhatsApp gives on every platform, and nothing else.
    static func parse(_ stem: String) -> Info {
        if let m = match(#"_R(\d+)_(\d+)_([^_]+)_([^_]+)$"#, stem) {
            return Info(order: [Int(m[0])!, Int(m[1])!], speaker: m[2].capitalized, kind: m[3])
        }
        // “WhatsApp Audio 2026-11-16 at 18.55.02 (2)” and “00000007-AUDIO-2026-10-25-23-26-42”
        if let m = match(#"(\d{4})-(\d{2})-(\d{2})(?: at |-| )(\d{1,2})[.\-](\d{2})[.\-](\d{2})(?: ([AP]M))?(?: \((\d+)\))?$"#, stem) {
            var n = m.map { Int($0) ?? 0 }
            if m[6] == "PM", n[3] < 12 { n[3] += 12 }
            if m[6] == "AM", n[3] == 12 { n[3] = 0 }
            let serial = match(#"^(\d{8})-"#, stem).flatMap { Int($0[0]) } ?? 0
            return Info(order: Array(n[0..<6]) + [serial, n[7]], speaker: nil, kind: "")
        }
        // Android: “PTT-20261202-WA0001”
        if let m = match(#"-(\d{4})(\d{2})(\d{2})-WA(\d+)"#, stem) { return Info(order: m.map { Int($0)! }, speaker: nil, kind: "") }
        return Info(order: nil, speaker: nil, kind: "")
    }

    static func match(_ pattern: String, _ s: String) -> [String]? {
        let re = try! NSRegularExpression(pattern: pattern)
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }

    public static func ordered(_ files: [URL]) -> [URL] {
        let keyed = files.map { ($0, parse($0.deletingPathExtension().lastPathComponent).order) }
        // Mixing dated and undated names would invent an order, so then the names decide.
        let count = keyed.first?.1?.count
        let comparable = count != nil && keyed.allSatisfy { $0.1?.count == count }
        return keyed.sorted { a, b in
            if comparable, a.1! != b.1! { return a.1!.lexicographicallyPrecedes(b.1!) }
            return a.0.lastPathComponent.localizedStandardCompare(b.0.lastPathComponent) == .orderedAscending
        }.map(\.0)
    }

    /// One file on its own, to add it to an episode.
    public static func piece(from url: URL, speaker: String) async -> Piece? {
        await piece(from: url, TranscriptFinder(audioFolder: url.deletingLastPathComponent()), speaker: speaker)
    }

    private static func piece(from url: URL, _ finder: TranscriptFinder, speaker: String) async -> Piece? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let d = try? await asset.load(.duration).seconds, d.isFinite, d > 0 else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent, info = parse(stem)
        return Piece(file: url.path, duration: d, speaker: info.speaker ?? speaker, kind: info.kind, transcript: finder.transcript(for: stem))
    }

    public static func isAudio(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    public static func project(from folder: URL, name: String? = nil) async throws -> (Project, skipped: [String]) {
        let finder = TranscriptFinder(audioFolder: folder)
        var pieces: [Piece] = [], skipped: [String] = []
        for url in ordered(audioFiles(in: folder)) {
            if let p = await piece(from: url, finder, speaker: "Guest") { pieces.append(p) } else { skipped.append(url.lastPathComponent) }
        }
        guard !pieces.isEmpty else { throw Failure.noAudio(folder.lastPathComponent) }
        return (Project(name: name ?? folder.lastPathComponent, folder: folder.path, pieces: pieces), skipped)
    }
}

/// Finds transcripts next to the audio, or in a sibling folder whose name starts with “transcri”.
struct TranscriptFinder {
    private var files: [String: URL] = [:]

    init(audioFolder: URL) {
        let fm = FileManager.default
        func list(_ u: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.path < $1.path }
        }
        let near = (list(audioFolder) + list(audioFolder.deletingLastPathComponent()))
            .filter { $0.lastPathComponent.lowercased().hasPrefix("transcri") && $0.hasDirectoryPath }
        for f in [audioFolder] + near {
            for u in list(f) where ["json", "txt"].contains(u.pathExtension.lowercased()) {
                let key = u.lastPathComponent
                if files[key] == nil { files[key] = u }
            }
        }
    }

    func transcript(for stem: String) -> Transcript? {
        if let u = files[stem + ".json"], let d = try? Data(contentsOf: u), let t = Transcript(whisper: d) { return t }
        if let u = files[stem + ".txt"], let s = try? String(contentsOf: u, encoding: .utf8) {
            let text = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Transcript(text: text)
        }
        return nil
    }
}

extension Transcript {
    /// Reads the JSON that Whisper writes, from the OpenAI API or the local program.
    public init?(whisper data: Data) {
        struct Word: Decodable { var word: String; var start, end: Double }
        struct Segment: Decodable { var text: String; var start, end: Double; var words: [Word]? }
        struct File: Decodable { var text: String?; var segments: [Segment]?; var words: [Word]? }
        guard let f = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let segments = (f.segments ?? []).map { Timed(text: trim($0.text), start: $0.start, end: $0.end) }
        let words = f.words ?? (f.segments ?? []).flatMap { $0.words ?? [] }
        let text = trim(f.text ?? segments.map(\.text).joined(separator: " "))
        guard !text.isEmpty else { return nil }
        self.init(text: text, segments: segments, words: words.map { Timed(text: trim($0.word), start: $0.start, end: $0.end) })
    }
}
