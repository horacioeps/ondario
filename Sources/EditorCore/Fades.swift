import AVFoundation
import MediaToolbox

/// Lowers the volume to zero at every cut and raises it again, sample by sample.
/// The volume ramps of AVAudioMix move in coarse steps and let clicks through, so this works on the audio itself.
final class Fades {
    /// Where the cuts are, in samples of the episode, in order.
    let edges: [Double]
    private var rate = Assembly.scale, interleaved = false, channels = 1, usable = false

    init(edges: [Double]) { self.edges = edges.sorted() }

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
        let first = start * rate, fade = Assembly.fade * rate, k = rate / Assembly.scale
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
