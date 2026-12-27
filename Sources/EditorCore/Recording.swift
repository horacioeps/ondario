import AVFoundation

/// A recording in progress: stretches of files, one after another. Going back and recording again only changes this list,
/// so nothing that was said is lost until the recording is finished.
public struct Recording: Codable, Equatable, Sendable {
    public struct Take: Codable, Equatable, Sendable {
        public var file: String, from: Double, to: Double
        public init(file: String, from: Double, to: Double) { self.file = file; self.from = from; self.to = to }
        public var length: Double { to - from }
    }
    public var takes: [Take] = []
    /// What was being recorded, and where it goes, to rescue it if the app or the Mac dies.
    public struct Pending: Codable, Equatable, Sendable {
        public var file: String, start: Double, end: Double
        public init(file: String, start: Double, end: Double) { self.file = file; self.start = start; self.end = end }
    }
    public var pending: Pending?
    public init() {}

    public var duration: Double { takes.reduce(0) { $0 + $1.length } }

    public func slice(_ a: Double, _ b: Double) -> [Take] {
        var t = 0.0, out: [Take] = []
        for k in takes {
            let lo = max(a, t), hi = min(b, t + k.length)
            // Crumbs are of no use, and the player doesn't accept them.
            if hi - lo >= 0.03 { out.append(Take(file: k.file, from: k.from + lo - t, to: k.from + hi - t)) }
            t += k.length
        }
        return out
    }
    /// Puts a take in place of what there was between two times.
    public mutating func replace(_ a: Double, _ b: Double, with take: Take?) {
        takes = slice(0, a) + (take.map { $0.length >= 0.03 ? [$0] : [] } ?? []) + slice(max(a, b), .infinity)
    }

    /// The same thing as an episode without silences between pieces, which is how it is played and saved.
    public func project(speaker: String = "") -> Project {
        Project(name: "", folder: "", gap: 0, pieces: takes.map { k in
            var p = Piece(file: k.file, duration: k.to, speaker: speaker); p.from = k.from; p.to = k.to; return p
        })
    }

    /// 50 peaks per second of what is kept.
    public func peaks(_ files: [String: [UInt8]]) -> [UInt8] {
        takes.flatMap { k -> [UInt8] in
            let n = Int((k.length * Waveform.rate).rounded()), i = Int((k.from * Waveform.rate).rounded()), all = files[k.file] ?? []
            return (i..<(i + n)).map { $0 < all.count ? all[$0] : 0 }
        }
    }
}

/// Where the phrase before a moment begins, which is where a mistake is usually repeated from.
public func phraseStart(before t: Double, in peaks: [UInt8]) -> Double {
    let starts = phraseStarts(peaks)
    return starts.last { $0 < t - 0.6 } ?? 0
}
public func phraseStart(after t: Double, in peaks: [UInt8]) -> Double {
    phraseStarts(peaks).first { $0 > t + 0.05 } ?? Double(peaks.count) / Waveform.rate
}
private func phraseStarts(_ peaks: [UInt8]) -> [Double] {
    // A little before the voice comes in, so its first sound is not lost.
    Waveform(peaks: peaks).silences(minimum: 0.3, level: 0.12).map { max($0.lowerBound, $0.upperBound - 0.12) }.filter { $0 > 0.2 }
}

/// Writes what the microphone gives, in mono. The microphone stays on while nothing is kept, so recording starts at once.
public final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?, mono: AVAudioPCMBuffer?
    private var peaks: [UInt8] = [], frames = 0, rate = 48000.0, current: Float = 0, filled = 0, skip = 0, level: Float = 0, error: Error?
    public init() {}

    public struct State: Sendable { public var peaks: [UInt8], seconds: Double, level: Double, failure: String? }
    public var state: State { lock.withLock { State(peaks: peaks, seconds: Double(frames) / rate, level: Double(level), failure: error?.localizedDescription) } }
    public var level01: Double { lock.withLock { Double(level) } }

    /// CAF files can be read even if they were never closed.
    public func start(_ url: URL, rate: Double, skipping seconds: Double = 0) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        lock.withLock { peaks = []; frames = 0; current = 0; filled = 0; error = nil; self.rate = rate; skip = Int(seconds * rate); file = f }
    }
    /// Closes the file and says what there is in it.
    public func stop() -> State { lock.withLock { file = nil }; return state }

    public func feed(_ b: AVAudioPCMBuffer) {
        guard let d = b.floatChannelData, b.frameLength > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        let n = Int(b.frameLength), channels = Int(b.format.channelCount), step = b.format.isInterleaved ? channels : 1
        // Two channels are the two sides of a microphone. With more, the first one is the voice.
        let sides = channels == 2 ? 2 : 1
        func sample(_ i: Int) -> Float {
            var x: Float = 0
            for c in 0..<sides { x += b.format.isInterleaved ? d[0][i * step + c] : d[c][i] }
            return x / Float(sides)
        }
        var top: Float = 0
        for i in 0..<n { top = max(top, abs(sample(i))) }
        level = max(top, level * 0.8)
        guard let file else { return }
        let from = min(skip, n); skip -= from
        guard from < n else { return }
        if mono == nil || mono!.frameCapacity < b.frameLength || mono!.format != file.processingFormat { mono = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(8192, b.frameLength)) }
        guard let m = mono, let o = m.floatChannelData?[0] else { return }
        let block = Int(rate / Waveform.rate)
        for i in from..<n {
            let x = sample(i); o[i - from] = x; current = max(current, abs(x)); filled += 1
            if filled == block { peaks.append(UInt8(min(1, current) * 255)); current = 0; filled = 0 }
        }
        m.frameLength = AVAudioFrameCount(n - from)
        do { try file.write(from: m); frames += n - from } catch { self.error = error; self.file = nil }
    }
}
