import AVFoundation

/// The episode as macOS plays it: references to the original files, one track per speaker. Nothing is copied or converted.
public enum Assembly {
    public struct Result: @unchecked Sendable {
        public let composition: AVMutableComposition
        /// Very short fades on both sides of every cut, so none of them clicks.
        public let mix: AVMutableAudioMix
        public let missing: [String]
        public let channels: Int
    }
    static let scale = 48000.0

    public static func build(_ project: Project, sound: Sound = Sound()) async -> Result {
        let comp = AVMutableComposition(), mix = AVMutableAudioMix()
        var edges: [String: [Double]] = [:], tracks: [String: AVMutableCompositionTrack] = [:]
        var sources: [String: (AVURLAsset, AVAssetTrack, CMTimeRange)] = [:], missing: [String] = [], channels = 1, mono = Set<String>(), files: [String: [(Double, String)]] = [:]
        func ticks(_ s: Double) -> CMTime { CMTime(value: Int64((s * scale).rounded()), timescale: Int32(scale)) }
        let placed = project.placed
        for (n, p) in placed.enumerated() {
            if sources[p.piece.file] == nil {
                let asset = AVURLAsset(url: p.piece.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                if let t = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await t.load(.timeRange) {
                    sources[p.piece.file] = (asset, t, range)
                    if let f = try? await t.load(.formatDescriptions).first, let d = f.audioStreamBasicDescription { if d.mChannelsPerFrame > 1 { channels = 2 } else { mono.insert(p.piece.file) } }
                }
            }
            guard let (_, src, range) = sources[p.piece.file] else { missing.append(p.piece.fileName); continue }
            if tracks[p.piece.speaker] == nil, let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                tracks[p.piece.speaker] = t
            }
            guard let track = tracks[p.piece.speaker] else { continue }
            let joinsBefore = n > 0 && placed[n - 1].piece.speaker == p.piece.speaker && placed[n - 1].piece.continues(in: p.piece)
            let joinsAfter = n + 1 < placed.count && placed[n + 1].piece.speaker == p.piece.speaker && p.piece.continues(in: placed[n + 1].piece)
            // In whole samples, and never over what is already there: that would push it forward.
            var at = CMTimeMaximum(ticks(p.start), track.timeRange.end.isValid ? track.timeRange.end : .zero)
            let kept = p.piece.kept
            files[p.piece.speaker, default: []].append((at.seconds * scale, p.piece.file))
            for (i, k) in kept.enumerated() {
                let a = ticks(k.start), d = CMTimeMinimum(ticks(k.end) - a, range.duration - a)
                guard d > .zero else { continue }
                do { try track.insertTimeRange(CMTimeRange(start: range.start + a, duration: d), of: src, at: at) }
                catch { missing.append(p.piece.fileName); break }
                if i > 0 || !joinsBefore { edges[p.piece.speaker, default: []].append(at.seconds * scale) }
                if i + 1 == kept.count, !joinsAfter { edges[p.piece.speaker, default: []].append((at + d).seconds * scale) }
                at = at + d
            }
        }
        // In a stereo episode a mono recording sounds on both sides, which is 3 dB more.
        func level(_ from: Double, _ file: String) -> Fades.Level {
            Fades.Level(from: from, gain: sound.gains[file].map { channels == 2 && mono.contains(file) ? $0 * 0.5.squareRoot() : $0 } ?? 1)
        }
        mix.inputParameters = tracks.map { speaker, track in
            let v = AVMutableAudioMixInputParameters(track: track)
            v.audioTapProcessor = Fades(edges: edges[speaker] ?? [], levels: (files[speaker] ?? []).map(level), fade: sound.fade).tap()
            return v
        }
        return Result(composition: comp, mix: mix, missing: missing, channels: channels)
    }

    /// For hearing a recording by itself at the volume it has in the episode.
    public static func mix(for asset: AVAsset, gain: Double) async -> AVAudioMix? {
        guard let t = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let v = AVMutableAudioMixInputParameters(track: t), m = AVMutableAudioMix()
        v.audioTapProcessor = Fades(edges: [], levels: [Fades.Level(from: 0, gain: gain)], fade: 0).tap()
        m.inputParameters = [v]
        return m
    }

    public enum Failure: LocalizedError {
        case missing([String]), empty, reading(String)
        public var errorDescription: String? {
            switch self {
            case .missing(let f): return "Nothing was exported, because these files are missing or can't be opened: \(f.joined(separator: ", "))"
            case .empty: return "There is nothing to export."
            case .reading(let m): return "The export stopped: \(m)"
            }
        }
    }

    /// Writes what is heard to a WAV: 48 kHz, stereo only if some recording is. The file appears when it is complete.
    public static func exportWAV(_ project: Project, to url: URL, sound: Sound = Sound(), bits: Int = 24, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let r = await build(project, sound: sound)
        guard r.missing.isEmpty else { throw Failure.missing(r.missing) }
        let tracks = try await r.composition.loadTracks(withMediaType: .audio), total = project.duration
        guard !tracks.isEmpty, total > 0 else { throw Failure.empty }
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: part) }
        try write(r, tracks, total, bits, to: part, progress)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: part) }
        else { try FileManager.default.moveItem(at: part, to: url) }
    }

    private static func write(_ r: Result, _ tracks: [AVAssetTrack], _ total: Double, _ bits: Int, to part: URL, _ progress: (Double) -> Void) throws {
        let reader = try AVAssetReader(asset: r.composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: scale, AVNumberOfChannelsKey: r.channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        out.audioMix = r.mix
        reader.add(out)
        let file = try AVAudioFile(forWriting: part, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: scale,
            AVNumberOfChannelsKey: r.channels, AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: true)
        guard reader.startReading() else { throw Failure.reading(reader.error?.localizedDescription ?? "the audio can't be read") }
        while !Task.isCancelled {
            let more: Bool = try autoreleasepool {
                guard let s = out.copyNextSampleBuffer() else { return false }
                let n = AVAudioFrameCount(CMSampleBufferGetNumSamples(s))
                guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else { return true }
                b.frameLength = n
                let e = CMSampleBufferCopyPCMDataIntoAudioBufferList(s, at: 0, frameCount: Int32(n), into: b.mutableAudioBufferList)
                guard e == noErr else { throw Failure.reading("error \(e)") }
                try file.write(from: b)
                progress(min(1, Double(file.length) / scale / total))
                return true
            }
            if !more { break }
        }
        if Task.isCancelled { reader.cancelReading(); return }
        if reader.status == .failed { throw Failure.reading(reader.error?.localizedDescription ?? "unknown error") }
    }
}
