import AVFoundation

/// The episode as macOS plays it: references to the original files, one track per speaker. Nothing is copied or converted.
public enum Assembly {
    public static func composition(for project: Project) async -> (AVMutableComposition, missing: [String]) {
        let comp = AVMutableComposition()
        var tracks: [String: AVMutableCompositionTrack] = [:], missing: [String] = []
        for p in project.placed {
            let asset = AVURLAsset(url: p.piece.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let src = try? await asset.loadTracks(withMediaType: .audio).first,
                  let range = try? await src.load(.timeRange) else { missing.append(p.piece.fileName); continue }
            let speaker = p.piece.speaker
            guard let track = tracks[speaker] ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            tracks[speaker] = track
            let d = CMTimeMinimum(range.duration, CMTime(seconds: p.piece.duration, preferredTimescale: 48000))
            do { try track.insertTimeRange(CMTimeRange(start: range.start, duration: d), of: src, at: CMTime(seconds: p.start, preferredTimescale: 48000)) }
            catch { missing.append(p.piece.fileName) }
        }
        return (comp, missing)
    }
}
