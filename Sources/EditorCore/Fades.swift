import AVFoundation
import MediaToolbox

/// Gives each piece its volume, and lowers it to zero at every cut and raises it again, sample by sample.
/// The volume ramps of AVAudioMix move in coarse steps and let clicks through, so this works on the audio itself.
final class Fades {
    /// Where the cuts are, in samples of the episode, in order.
    let edges: [Double]
    /// The volume from each point on, in the same samples.
    struct Level { var from: Double, gain: Double }
    let levels: [Level], seconds: Double
    private var rate = Assembly.scale, interleaved = false, channels = 1, usable = false

    init(edges: [Double], levels: [Level] = [], fade: Double = 0.006) {
        self.edges = edges.sorted(); seconds = fade
        // If nothing changes the volume, the audio isn't touched.
        self.levels = levels.contains { $0.gain != 1 } ? levels.sorted { $0.from < $1.from } : []
    }

    /// Above −3 dB peaks are rounded, and they never pass −1 dB. The rest isn't altered.
    static func soften(_ x: Float) -> Float {
        let knee: Float = 0.7, room: Float = 0.19, a = abs(x)
        return a <= knee ? x : (x < 0 ? -1 : 1) * (knee + room * tanh((a - knee) / room))
    }

    func tap() -> MTAudioProcessingTap? {
        var calls = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { Unmanaged<Fades>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
            prepare: { tap, _, format in
                let me = Unmanaged<Fades>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue(), f = format.pointee
                me.rate = f.mSampleRate
                me.interleaved = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
                me.channels = Int(f.mChannelsPerFrame)
                me.usable = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                var range = CMTimeRange.invalid
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr, range.start.isNumeric else { return }
                Unmanaged<Fades>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .apply(UnsafeMutableAudioBufferListPointer(buffers), Int(framesOut.pointee), from: range.start.seconds)
            })
        #if compiler(>=6.2)  // the SDK of Xcode 26 manages its memory by itself
        var out: MTAudioProcessingTap?
        #else
        var out: Unmanaged<MTAudioProcessingTap>?
        #endif
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PostEffects, &out) == noErr else {
            Unmanaged<Fades>.fromOpaque(calls.clientInfo!).release(); return nil
        }
        #if compiler(>=6.2)
        return out
        #else
        return out?.takeRetainedValue()
        #endif
    }

    private func apply(_ list: UnsafeMutableAudioBufferListPointer, _ frames: Int, from start: Double) {
        guard usable, frames > 0 else { return }
        let first = start * rate, fade = seconds * rate, k = rate / Assembly.scale
        if !levels.isEmpty {
            var n = levels.lastIndex { $0.from * k <= first + 0.5 } ?? 0, i = 0
            while i < frames {
                let end = n + 1 < levels.count ? min(frames, max(i, Int((levels[n + 1].from * k - first).rounded(.up)))) : frames
                let g = Float(levels[n].gain)
                if g != 1 {
                    for buffer in list {
                        guard let d = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                        let step = interleaved ? channels : 1
                        for j in (i * step)..<(end * step) { d[j] = Self.soften(d[j] * g) }
                    }
                }
                i = end; n += 1
                if n == levels.count { break }
            }
        }
        guard fade > 0 else { return }
        // First edge that can reach this block.
        var lo = 0, hi = edges.count
        while lo < hi { let m = (lo + hi) / 2; if edges[m] * k < first - fade { lo = m + 1 } else { hi = m } }
        while lo < edges.count, edges[lo] * k < first + Double(frames) + fade {
            let e = edges[lo] * k
            let a = max(0, Int((e - fade - first).rounded(.up))), b = min(frames, Int((e + fade - first).rounded(.up)))
            if a < b {
                for buffer in list {
                    guard let d = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let step = interleaved ? channels : 1
                    for i in a..<b {
                        let g = Float(min(1, abs(first + Double(i) - e) / fade))
                        for c in 0..<step { d[i * step + c] *= g }
                    }
                }
            }
            lo += 1
        }
    }
}
