import Foundation

/// A stretch of the recording that isn't heard, in seconds of the original file.
public struct Cut: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    /// It only shortens a silence: no word is lost.
    public var pause: Bool
    public init(start: Double, end: Double, pause: Bool = false) { self.start = start; self.end = end; self.pause = pause }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        start = try c.decode(Double.self, forKey: .start); end = try c.decode(Double.self, forKey: .end)
        pause = try c.decodeIfPresent(Bool.self, forKey: .pause) ?? false
    }
    func contains(_ t: Double) -> Bool { t >= start && t < end }
}

public struct Span: Equatable, Sendable {
    public var start: Double, end: Double
    public var length: Double { end - start }
}

// MARK: What is heard of a piece

extension Piece {
    /// The part of the file this piece uses.
    public var window: Span { Span(start: max(0, from ?? 0), end: min(duration, to ?? duration)) }

    /// What is left of the window without the cuts. Crumbs shorter than 30 ms are dropped.
    public var kept: [Span] {
        let w = window
        var out: [Span] = [], t = w.start
        for c in cuts.sorted(by: { $0.start < $1.start }) where c.end > t && c.start < w.end {
            if c.start - t >= 0.03 { out.append(Span(start: t, end: c.start)) }
            t = max(t, c.end)
        }
        if w.end - t >= 0.03 { out.append(Span(start: t, end: w.end)) }
        return out
    }

    /// Seconds it takes in the episode.
    public var length: Double { kept.reduce(0) { $0 + $1.length } }

    /// From a time in the file to seconds since the piece starts. Inside a cut, the place of the cut.
    public func heard(at source: Double) -> Double {
        var t = 0.0
        for k in kept { if source < k.end { return t + max(0, source - k.start) }; t += k.length }
        return t
    }

    /// The opposite: which moment of the file sounds at that point of the piece.
    public func source(at heard: Double) -> Double {
        var t = heard
        let k = kept
        for s in k { if t < s.length { return s.start + max(0, t) }; t -= s.length }
        return k.last?.end ?? window.start
    }

    /// Both halves of a split recording follow each other without a pause.
    func continues(in next: Piece) -> Bool {
        guard file == next.file, let a = kept.last?.end, let b = next.kept.first?.start else { return false }
        return abs(a - b) < 0.0005
    }
}

// MARK: Words

/// What can be deleted at once: a word with its punctuation or, without word times, a sentence.
public struct Token: Equatable, Sendable {
    public var text: String
    public var start: Double, end: Double
    public var middle: Double { (start + end) / 2 }
}

extension Transcript {
    public var tokens: [Token] {
        guard !words.isEmpty else { return segments.map { Token(text: $0.text, start: $0.start, end: $0.end) } }
        // Whisper gives the words bare; the punctuation is taken from the full text.
        func mark(_ c: Character) -> Bool { !c.isLetter && !c.isNumber && !c.isWhitespace }
        var cursor = text.startIndex
        return words.map { w in
            let limit = text.index(cursor, offsetBy: w.text.count + 40, limitedBy: text.endIndex) ?? text.endIndex
            guard !w.text.isEmpty, let r = text.range(of: w.text, options: .caseInsensitive, range: cursor..<limit) else {
                return Token(text: w.text, start: w.start, end: w.end)
            }
            var a = r.lowerBound, b = r.upperBound
            while a > cursor, mark(text[text.index(before: a)]) { a = text.index(before: a) }
            while b < text.endIndex, mark(text[b]) {
                // An opening sign belongs to the next word.
                if "¿¡([«“".contains(text[b]) { break }
                b = text.index(after: b)
            }
            cursor = b
            return Token(text: String(text[a..<b]), start: w.start, end: w.end)
        }
    }
}

extension Piece {
    /// Positions of the tokens inside the window.
    public func visible(_ tokens: [Token]) -> Range<Int> {
        let w = window
        let a = tokens.firstIndex { $0.middle >= w.start && $0.middle <= w.end } ?? 0
        let b = tokens.lastIndex { $0.middle >= w.start && $0.middle <= w.end }.map { $0 + 1 } ?? 0
        return a..<max(a, b)
    }

    public func isDeleted(_ t: Token) -> Bool { cuts.contains { !$0.pause && $0.contains(t.middle) } }

    /// Deletes or restores words. The edges go to the quietest point nearby, and the longer of the two pauses around stays.
    public mutating func setDeleted(_ deleted: Bool, _ range: Range<Int>, tokens: [Token], wave: Waveform?) {
        let seen = visible(tokens), range = range.clamped(to: seen)
        guard !range.isEmpty else { return }
        // Neighbours count too: words deleted next to others become a single cut.
        let near = max(seen.lowerBound, range.lowerBound - 1)..<min(seen.upperBound, range.upperBound + 1)
        let touched = cuts.filter { c in !c.pause && near.contains { c.contains(tokens[$0].middle) } }
        var gone = Set(seen.filter { i in touched.contains { $0.contains(tokens[i].middle) } })
        if deleted { gone.formUnion(range) } else { gone.subtract(range) }
        cuts.removeAll { touched.contains($0) }
        var i = seen.lowerBound
        while i < seen.upperBound {
            guard gone.contains(i) else { i += 1; continue }
            var j = i; while j + 1 < seen.upperBound, gone.contains(j + 1) { j += 1 }
            add(cut(from: i, to: j, tokens: tokens, seen: seen, wave: wave))
            i = j + 1
        }
    }

    private func cut(from a: Int, to b: Int, tokens: [Token], seen: Range<Int>, wave: Waveform?) -> Cut {
        let w = window, first = tokens[a], last = tokens[b]
        let before = a > seen.lowerBound ? min(tokens[a - 1].end, first.start) : w.start
        let after = b + 1 < seen.upperBound ? max(tokens[b + 1].start, last.end) : w.end
        func quiet(_ t: Double, _ lo: Double, _ hi: Double) -> Double {
            let lo = max(w.start, lo), hi = min(w.end, hi)
            return wave?.quietest(near: t, from: lo, to: hi) ?? t
        }
        let whole = a == seen.lowerBound || b + 1 == seen.upperBound
        var start = before, end = after
        if !whole, after - last.end >= first.start - before { end = last.end } else if !whole { start = first.start }
        if a > seen.lowerBound {
            start = start == before ? quiet(before, before - 0.05, min(first.start, before + 0.2) + 0.05)
                                    : quiet(first.start, max(before, first.start - 0.2) - 0.05, first.start + 0.05)
        }
        if b + 1 < seen.upperBound {
            end = end == after ? quiet(after, max(last.end, after - 0.2) - 0.05, after + 0.05)
                               : quiet(last.end, last.end - 0.05, min(after, last.end + 0.2) + 0.05)
        }
        // Never past the middle of a neighbour: a very short word would go with the ones that were deleted.
        if a > seen.lowerBound { start = max(start, min(tokens[a - 1].middle + 0.001, first.middle)) }
        if b + 1 < seen.upperBound { end = min(end, max(tokens[b + 1].middle, last.middle + 0.001)) }
        return Cut(start: start, end: max(end, start + 0.02))
    }

    /// Adds a cut and joins it with those it overlaps.
    public mutating func add(_ cut: Cut) {
        var c = cut
        for o in cuts where o.start <= c.end && o.end >= c.start {
            c = Cut(start: min(c.start, o.start), end: max(c.end, o.end), pause: c.pause && o.pause)
        }
        cuts.removeAll { $0.start <= cut.end && $0.end >= cut.start }
        cuts.append(c); cuts.sort { $0.start < $1.start }
    }

    // MARK: Pauses

    public func shortening(of r: ClosedRange<Double>) -> Cut? { cuts.first { $0.pause && $0.start >= r.lowerBound - 0.05 && $0.end <= r.upperBound + 0.05 } }

    /// Takes the middle out of a silence, so the breath before and after stays.
    public mutating func shorten(_ r: ClosedRange<Double>, to seconds: Double) {
        let w = window, a = max(r.lowerBound, w.start), b = min(r.upperBound, w.end)
        guard b - a > seconds + 0.05 else { return }
        cuts.removeAll { $0.pause && $0.start < b && $0.end > a }
        guard !cuts.contains(where: { $0.start < b && $0.end > a }) else { return }
        add(Cut(start: a + seconds / 2, end: b - seconds / 2, pause: true))
    }
    public mutating func restorePause(_ r: ClosedRange<Double>) { cuts.removeAll { $0.pause && $0.start < r.upperBound && $0.end > r.lowerBound } }

    /// The two halves of a piece, or nil too close to an edge.
    public func split(at source: Double, wave: Waveform?) -> (Piece, Piece)? {
        let w = window
        let t = wave?.quietest(near: source, from: max(w.start, source - 0.1), to: min(w.end, source + 0.1)) ?? source
        guard t - w.start > 0.1, w.end - t > 0.1 else { return nil }
        var a = self, b = self
        a.to = t; b.from = t; b.id = UUID()
        a.cuts = cuts.filter { $0.start < t }; b.cuts = cuts.filter { $0.end > t }
        return a.length > 0 && b.length > 0 ? (a, b) : nil
    }
}

extension Waveform {
    /// The quietest moment between two times; if several are equal, the nearest one.
    public func quietest(near t: Double, from lo: Double, to hi: Double) -> Double {
        let i = max(0, Int(lo * Self.rate)), j = min(peaks.count, Int(hi * Self.rate) + 1)
        guard i < j else { return t }
        let center = { (k: Int) in (Double(k) + 0.5) / Self.rate }
        let k = (i..<j).min { a, b in peaks[a] != peaks[b] ? peaks[a] < peaks[b] : abs(center(a) - t) < abs(center(b) - t) }!
        return min(max(center(k), lo), hi)
    }

    /// Where to divide a long recording so that no part passes `maximum` seconds and no word is broken.
    public func breaks(maximum: Double = 900) -> [Double] {
        let total = Double(peaks.count) / Self.rate
        var out: [Double] = [], from = 0.0
        while total - from > maximum {
            let hi = from + maximum, lo = hi - 40
            let s = silences(minimum: 0.3).filter { $0.lowerBound >= lo && $0.upperBound <= hi }
                .max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
            from = s.map { ($0.lowerBound + $0.upperBound) / 2 } ?? quietest(near: hi - 20, from: lo, to: hi)
            out.append(from)
        }
        return out
    }
}
