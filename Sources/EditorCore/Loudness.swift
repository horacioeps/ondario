import AVFoundation

/// How loud a recording sounds, in LUFS: the measure of ITU-R BS.1770 that podcast platforms use.
public enum Loudness {
    /// Kept in the cache like the waveforms. Nothing if there is only silence.
    public static func load(_ url: URL, cache: URL) throws -> Double? {
        let file = Waveform.cacheFile(url, cache, "lufs")
        if let s = try? String(contentsOf: file, encoding: .utf8), let v = Double(s) { return v.isFinite ? v : nil }
        let v = try measure(url)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? String(v ?? -.infinity).write(to: file, atomically: true, encoding: .utf8)
        return v
    }

    /// Two filters that imitate the ear; then the average of 0.4 s blocks, without those that are silence.
    public static func measure(_ url: URL) throws -> Double? {
        let f = try AVAudioFile(forReading: url), fmt = f.processingFormat, rate = fmt.sampleRate, channels = Int(fmt.channelCount)
        let step = Int((rate / 10).rounded())
        guard step > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(step * 10)) else { return nil }
        var filters = (0..<channels).map { _ in (Biquad.shelf(rate), Biquad.highPass(rate)) }
        var tenths: [Double] = [], sum = 0.0, n = 0
        while f.framePosition < f.length {
            try autoreleasepool { try f.read(into: buf, frameCount: buf.frameCapacity) }
            guard buf.frameLength > 0, let d = buf.floatChannelData else { break }
            for i in 0..<Int(buf.frameLength) {
                for c in 0..<channels { let y = filters[c].1.next(filters[c].0.next(Double(d[c][i]))); sum += y * y }
                n += 1
                if n == step { tenths.append(sum / Double(step)); sum = 0; n = 0 }
            }
        }
        // Something shorter than a block counts as one.
        guard tenths.count >= 4 else { let all = tenths.reduce(0, +) / Double(max(1, tenths.count)); return all > 1e-7 ? level(all) : nil }
        let blocks: [Double] = (3..<tenths.count).map { i in tenths[(i - 3)...i].reduce(0, +) / 4 }
        func mean(_ x: [Double]) -> Double { x.reduce(0, +) / Double(x.count) }
        let heard = blocks.filter { level($0) > -70 }
        guard !heard.isEmpty else { return nil }
        let gate = level(mean(heard)) - 10
        return level(mean(heard.filter { level($0) > gate }))
    }
    private static func level(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-12)) }

    /// What to multiply by to go from one level to another, without absurd boosts.
    public static func gain(from lufs: Double, to target: Double) -> Double { pow(10, min(20, max(-30, target - lufs)) / 20) }

    private struct Biquad {
        var b0, b1, b2, a1, a2: Double, z1 = 0.0, z2 = 0.0
        mutating func next(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y
            return y
        }
        static func shelf(_ rate: Double) -> Biquad {
            let k = tan(.pi * 1681.974450955533 / rate), q = 0.7071752369554196, h = pow(10, 3.999843853973347 / 20), b = pow(h, 0.4996667741545416)
            let a = 1 + k / q + k * k
            return Biquad(b0: (h + b * k / q + k * k) / a, b1: 2 * (k * k - h) / a, b2: (h - b * k / q + k * k) / a, a1: 2 * (k * k - 1) / a, a2: (1 - k / q + k * k) / a)
        }
        static func highPass(_ rate: Double) -> Biquad {
            let k = tan(.pi * 38.13547087602444 / rate), q = 0.5003270373238773, a = 1 + k / q + k * k
            return Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a, a2: (1 - k / q + k * k) / a)
        }
    }
}

/// How the episode sounds, apart from what is in it.
public struct Sound: Sendable, Equatable {
    /// What each file is multiplied by. Without a value, it stays as it was recorded.
    public var gains: [String: Double]
    /// Seconds of fade on each side of a cut.
    public var fade: Double
    public init(gains: [String: Double] = [:], fade: Double = 0.006) { self.gains = gains; self.fade = fade }
}
