import AVFoundation
import CryptoKit

/// Peaks of a file, 50 per second and one byte each: an hour takes 180 KB. The audio is read in small blocks.
public struct Waveform: Sendable {
    public static let rate = 50.0
    public let peaks: [UInt8]
    /// Level of the loudest speech, without counting isolated knocks. 0...1.
    public let loud: Double
    public init(peaks: [UInt8]) {
        self.peaks = peaks
        loud = peaks.isEmpty ? 0 : Double(peaks.sorted()[(peaks.count - 1) * 99 / 100]) / 255
    }

    /// Peak between two times, 0...1.
    public func peak(from a: Double, to b: Double) -> Double {
        let i = max(0, Int(a * Self.rate)), j = min(peaks.count, max(i + 1, Int(b * Self.rate)))
        guard i < j else { return 0 }
        return Double(peaks[i..<j].max()!) / 255
    }

    /// Stretches much quieter than the speech that last at least `minimum` seconds.
    public func silences(minimum: Double = 1, level: Double = 0.06) -> [ClosedRange<Double>] {
        guard !peaks.isEmpty else { return [] }
        let loud = Double(peaks.sorted()[peaks.count * 9 / 10])
        let limit = UInt8(max(2, loud * level))
        var out: [ClosedRange<Double>] = [], from: Int?
        for i in 0...peaks.count {
            if i < peaks.count, peaks[i] <= limit { from = from ?? i; continue }
            if let f = from, Double(i - f) / Self.rate >= minimum { out.append(Double(f) / Self.rate...Double(i) / Self.rate) }
            from = nil
        }
        return out
    }

    public static func load(_ url: URL, cache: URL) throws -> Waveform {
        let file = cacheFile(url, cache, "peaks")
        if let d = try? Data(contentsOf: file) { return Waveform(peaks: [UInt8](d)) }
        let w = try read(url)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? Data(w.peaks).write(to: file, options: .atomic)
        return w
    }

    /// Changes with the recording, so an edited file is measured again.
    static func cacheFile(_ url: URL, _ cache: URL, _ kind: String) -> URL {
        let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = "\(url.path)|\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(v?.fileSize ?? 0)"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return cache.appendingPathComponent("\(hash).\(kind)")
    }

    public static func read(_ url: URL) throws -> Waveform {
        let f = try AVAudioFile(forReading: url)
        let fmt = f.processingFormat
        let block = AVAudioFrameCount(fmt.sampleRate / rate)
        let perRead = block * 50
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: perRead) else { return Waveform(peaks: []) }
        var peaks: [UInt8] = [], current: Float = 0, filled: AVAudioFrameCount = 0
        peaks.reserveCapacity(Int(Double(f.length) / fmt.sampleRate * rate) + 1)
        while f.framePosition < f.length {
            try autoreleasepool { try f.read(into: buf, frameCount: perRead) }
            guard buf.frameLength > 0, let ch = buf.floatChannelData else { break }
            for i in 0..<Int(buf.frameLength) {
                for c in 0..<Int(fmt.channelCount) { current = max(current, abs(ch[c][i])) }
                filled += 1
                if filled == block { peaks.append(UInt8(min(1, current) * 255)); current = 0; filled = 0 }
            }
        }
        if filled > 0 { peaks.append(UInt8(min(1, current) * 255)) }
        return Waveform(peaks: peaks)
    }
}
