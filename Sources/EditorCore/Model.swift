import Foundation

/// The name lives here and in scripts/build-app.sh, nowhere else.
public enum AppInfo {
    public static let name = "Ondalia"
    public static let id = "com.horacio.ondalia"
}

/// A stretch of text with its place in the source file, in seconds.
public struct Timed: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public init(text: String, start: Double, end: Double) { self.text = text; self.start = start; self.end = end }
}

public struct Transcript: Codable, Equatable, Sendable {
    public var text: String
    public var segments: [Timed]
    public var words: [Timed]
    public init(text: String, segments: [Timed] = [], words: [Timed] = []) {
        self.text = text; self.segments = segments; self.words = words
    }
}

/// One recording placed in the episode. The file itself is never modified.
public struct Piece: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var file: String
    public var duration: Double
    public var speaker: String
    public var kind: String
    public var included: Bool
    public var transcript: Transcript?
    /// What isn't heard, in seconds of the file.
    public var cuts: [Cut]
    /// The part of the file that is used. Without them, all of it.
    public var from: Double?, to: Double?

    public init(id: UUID = UUID(), file: String, duration: Double, speaker: String, kind: String = "",
                included: Bool = true, transcript: Transcript? = nil, cuts: [Cut] = []) {
        self.id = id; self.file = file; self.duration = duration; self.speaker = speaker
        self.kind = kind; self.included = included; self.transcript = transcript; self.cuts = cuts
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); file = try c.decode(String.self, forKey: .file)
        duration = try c.decode(Double.self, forKey: .duration); speaker = try c.decode(String.self, forKey: .speaker)
        kind = try c.decode(String.self, forKey: .kind); included = try c.decode(Bool.self, forKey: .included)
        transcript = try c.decodeIfPresent(Transcript.self, forKey: .transcript)
        cuts = try c.decodeIfPresent([Cut].self, forKey: .cuts) ?? []  // projects of version 0.1 have none
        from = try c.decodeIfPresent(Double.self, forKey: .from); to = try c.decodeIfPresent(Double.self, forKey: .to)
    }
    public var url: URL { URL(fileURLWithPath: file) }
    public var fileName: String { url.lastPathComponent }
}

public struct Project: Codable, Equatable, Sendable {
    public var format = 1
    public var name: String
    public var folder: String
    /// Silence between pieces, in seconds.
    public var gap: Double
    public var pieces: [Piece]
    /// Where you left off, in seconds of the episode.
    public var position: Double
    /// The fingerprint it had when it was last exported.
    public var exported: String?
    /// Address of its note or task in another app.
    public var link: String?

    public init(name: String, folder: String, gap: Double = 0.7, pieces: [Piece], position: Double = 0) {
        self.name = name; self.folder = folder; self.gap = gap; self.pieces = pieces; self.position = position
    }

    /// Speakers in order of appearance: one track each.
    public var speakers: [String] {
        var seen = Set<String>()
        return pieces.map(\.speaker).filter { seen.insert($0).inserted }
    }

    public struct Placed: Identifiable, Sendable {
        public let piece: Piece
        public let start: Double
        public let end: Double
        public var id: UUID { piece.id }
    }

    /// The included pieces with their time in the episode.
    public var placed: [Placed] {
        var t = 0.0, last: Piece?
        return pieces.compactMap { p in
            let length = p.included ? p.length : 0
            guard length > 0 else { return nil }
            if let last, !last.continues(in: p) { t += gap }
            defer { t += length; last = p }
            return Placed(piece: p, start: t, end: t + length)
        }
    }

    public var duration: Double { placed.last?.end ?? 0 }
}

public func clock(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
