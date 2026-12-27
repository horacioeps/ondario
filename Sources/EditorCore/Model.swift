import Foundation

/// The name lives here and in scripts/build-app.sh, nowhere else.
public enum AppInfo {
    public static let name = "Ondario"
    public static let id = "com.horacio.ondario"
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

    public init(id: UUID = UUID(), file: String, duration: Double, speaker: String, kind: String = "",
                included: Bool = true, transcript: Transcript? = nil) {
        self.id = id; self.file = file; self.duration = duration; self.speaker = speaker
        self.kind = kind; self.included = included; self.transcript = transcript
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
        public var end: Double { start + piece.duration }
        public var id: UUID { piece.id }
    }

    /// The included pieces with their time in the episode.
    public var placed: [Placed] {
        var t = 0.0
        return pieces.filter(\.included).map { p in
            defer { t += p.duration + gap }
            return Placed(piece: p, start: t)
        }
    }

    public var duration: Double { placed.last?.end ?? 0 }
}

public func clock(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
