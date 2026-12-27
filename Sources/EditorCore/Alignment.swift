import Foundation

extension Transcript {
    /// Keeps this text, which is better written, with the word times of another transcription, which are more exact.
    /// Whisper's times are often a fifth of a second off: too much to cut by them.
    public func timed(by heard: [Timed]) -> Transcript {
        func plain(_ s: String) -> String {
            String(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter(CharacterSet.alphanumerics.contains))
        }
        let heard = heard.filter { !plain($0.text).isEmpty }.sorted { $0.start < $1.start }
        guard !words.isEmpty, !heard.isEmpty else { return self }
        let a = words.map { plain($0.text) }, b = heard.map { plain($0.text) }
        // The words both have, in order.
        var gone = Set<Int>(), new = Set<Int>()
        for c in a.difference(from: b) {
            switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): new.insert(i) }
        }
        let pairs = Array(zip(a.indices.filter { !new.contains($0) }, b.indices.filter { !gone.contains($0) }))
        // Two different conversations have little in common: then nothing is touched.
        guard pairs.count * 2 >= words.count else { return self }
        var out = self
        for (i, j) in pairs { out.words[i].start = heard[j].start; out.words[i].end = max(heard[j].end, heard[j].start + 0.02) }
        // Words written in another way share the time that is left between their neighbours.
        for (left, right) in zip([(-1, -1)] + pairs, pairs + [(words.count, heard.count)]) where right.0 - left.0 > 1 {
            let run = left.0 + 1..<right.0
            let lo = left.0 >= 0 ? out.words[left.0].end : 0, hi = right.0 < words.count ? out.words[right.0].start : .infinity
            var from = min(max(words[run.lowerBound].start, lo), hi), to = max(from, min(words[run.upperBound - 1].end, hi))
            if right.1 - left.1 > 1 { from = heard[left.1 + 1].start; to = max(from, heard[right.1 - 1].end) }
            let sizes = run.map { Double(max(1, a[$0].count)) }, total = sizes.reduce(0, +)
            var t = from
            for (k, i) in run.enumerated() { let d = (to - from) * sizes[k] / total; out.words[i].start = t; out.words[i].end = t + d; t += d }
        }
        // Sentences start and end with their words.
        var s = 0, first: [Int: Int] = [:], last: [Int: Int] = [:]
        for (i, w) in words.enumerated() {
            while s + 1 < segments.count, segments[s + 1].start <= (w.start + w.end) / 2 { s += 1 }
            if first[s] == nil { first[s] = i }
            last[s] = i
        }
        for k in segments.indices { if let x = first[k], let y = last[k] { out.segments[k].start = out.words[x].start; out.segments[k].end = out.words[y].end } }
        return out
    }
}
