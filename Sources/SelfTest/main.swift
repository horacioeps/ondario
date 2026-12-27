import AVFoundation
import EditorCore
import Foundation

// swift run SelfTest            tests with audio made here
// swift run SelfTest <folder>   shows how a real folder would be imported, without writing anything
// swift run SelfTest <folder> <library>      imports it into that library folder
// swift run SelfTest --transcribe <file>     sends one file to OpenAI with OPENAI_API_KEY
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  " : "FAIL  ", what); if !ok { failures += 1 } }

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-" + UUID().uuidString)
let fm = FileManager.default

func tone(_ name: String, seconds: [(Double, Float)], rate: Double = 48000, channels: AVAudioChannelCount = 1, in dir: URL) throws {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let f = try AVAudioFile(forWriting: dir.appendingPathComponent(name), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16])
    for (d, level) in seconds {
        let n = AVAudioFrameCount(d * rate), b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        b.frameLength = n
        for c in 0..<Int(channels) { for i in 0..<Int(n) { b.floatChannelData![c][i] = level * sinf(Float(i) * 440 * 2 * .pi / Float(rate)) } }
        try f.write(from: b)
    }
}

func rms(_ u: URL, _ a: Double, _ b: Double) throws -> Float {
    let f = try AVAudioFile(forReading: u), r = f.processingFormat.sampleRate
    f.framePosition = AVAudioFramePosition(a * r)
    let n = AVAudioFrameCount((b - a) * r), buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n)!
    try f.read(into: buf, frameCount: n)
    let s = UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))
    return sqrt(s.reduce(0) { $0 + $1 * $1 } / Float(max(1, s.count)))
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--transcribe" {
    let t = try await OpenAI.transcribe(URL(fileURLWithPath: CommandLine.arguments[2]), language: "", key: ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? "")
    print(t.text); print(t.segments.count, "sentences,", t.words.count, "words, first:", t.words.prefix(4).map { "\($0.text) \($0.start)" })
    exit(t.words.isEmpty ? 1 : 0)
}
if CommandLine.arguments.count > 1 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    print("Folders with audio:", Importer.candidates(in: dir).map(\.lastPathComponent))
    let (p, skipped) = try await Importer.project(from: Importer.candidates(in: dir).first ?? dir)
    for x in p.placed { print(clock(x.start), x.piece.speaker, x.piece.kind, x.piece.fileName, x.piece.transcript.map { "\($0.segments.count) sentences, \($0.words.count) words" } ?? "no text") }
    print("Total", clock(p.duration), "skipped", skipped)
    if CommandLine.arguments.count == 3 {
        let lib = Library(folder: URL(fileURLWithPath: CommandLine.arguments[2])); try Library.save(p, to: lib.newFile(for: p.name))
    }
    exit(0)
}

let audio = tmp.appendingPathComponent("episode/audio"), texts = tmp.appendingPathComponent("episode/transcripts")
for d in [audio, texts] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
defer { try? fm.removeItem(at: tmp) }

print("Order")
let names = ["WhatsApp Audio 2026-11-16 at 18.55.02 (1).opus", "WhatsApp Audio 2026-11-16 at 18.55.02.opus", "WhatsApp Audio 2026-11-16 at 9.55.02.opus", "WhatsApp Audio 2025-12-31 at 23.00.00.opus"]
check(Importer.ordered(names.map { URL(fileURLWithPath: "/x/" + $0) }).map(\.lastPathComponent) == [names[3], names[2], names[1], names[0]], "WhatsApp names go by date, then by copy number")
let us = ["WhatsApp Audio 2026-11-16 at 1.05.02 PM.m4a", "WhatsApp Audio 2026-11-16 at 11.05.02 AM.m4a"]
check(Importer.ordered(us.map { URL(fileURLWithPath: "/x/" + $0) }).first?.lastPathComponent == us[1], "12-hour names")
let plain = ["Q10.m4a", "Q2.m4a", "Q1.m4a"]
check(Importer.ordered(plain.map { URL(fileURLWithPath: "/x/" + $0) }).map(\.lastPathComponent) == ["Q1.m4a", "Q2.m4a", "Q10.m4a"], "numbers in plain names: 2 before 10")

print("Import")
try tone("EP_R01_01_host_question.wav", seconds: [(1, 0.5), (1.5, 0), (0.5, 0.5)], in: audio)
try tone("EP_R01_02_guest_answer.wav", seconds: [(2, 0.5)], rate: 44100, channels: 2, in: audio)
try tone("EP_R01_03_host_closing.wav", seconds: [(1, 0.5)], in: audio)
try Data("not audio".utf8).write(to: audio.appendingPathComponent("broken.m4a"))
try Data(#"{"text":" Hello there. Bye.","segments":[{"text":" Hello there.","start":0,"end":1},{"text":" Bye.","start":2.5,"end":3}],"words":[{"word":"Hello","start":0,"end":0.5}]}"#.utf8).write(to: texts.appendingPathComponent("EP_R01_01_host_question.json"))
try "Only text\n".write(to: texts.appendingPathComponent("EP_R01_02_guest_answer.txt"), atomically: true, encoding: .utf8)
let before = try fm.contentsOfDirectory(atPath: audio.path).sorted()
check(Importer.candidates(in: tmp).map(\.lastPathComponent) == ["audio"], "finds the audio inside subfolders")
var (p, skipped) = try await Importer.project(from: audio)
check(skipped == ["broken.m4a"], "a broken file is reported, not hidden")
check(p.speakers == ["Host", "Guest"] && p.pieces.map(\.kind) == ["question", "answer", "closing"], "speakers and kinds from the names")
check(p.pieces[0].transcript?.segments.count == 2 && p.pieces[0].transcript?.words.count == 1, "transcript with times")
check(p.pieces[1].transcript?.text == "Only text" && p.pieces[2].transcript == nil, "plain text and no text")
check(abs(p.duration - (3 + 0.7 + 2 + 0.7 + 1)) < 0.01, "total length with pauses")

print("Waveform")
let w = try Waveform.load(p.pieces[0].url, cache: tmp.appendingPathComponent("cache"))
check(abs(Double(w.peaks.count) - 150) <= 1, "50 peaks per second")
let s = w.silences()
check(s.count == 1 && abs(s[0].lowerBound - 1) < 0.05 && abs(s[0].upperBound - 2.5) < 0.05, "finds the 1.5 s pause")
let again = try Waveform.load(p.pieces[0].url, cache: tmp.appendingPathComponent("cache"))
check(again.peaks == w.peaks, "same from the cache")

print("Assembly, measured on the exported audio")
func export(_ p: Project, _ name: String) async throws -> URL {
    let (comp, missing) = await Assembly.composition(for: p)
    check(missing.isEmpty, "no missing files")
    let out = tmp.appendingPathComponent(name)
    let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A)!
    ex.outputURL = out; ex.outputFileType = .m4a
    await ex.export()
    if let e = ex.error { print(e) }
    return out
}
var out = try await export(p, "all.m4a")
let whole = try rms(out, 4, 5.4)
check(whole > 0.2, "44.1 kHz stereo sounds next to 48 kHz mono")
let gap = try rms(out, 3.15, 3.6)
check(gap < 0.01, "silence between pieces")
p.pieces[1].included = false
check(abs(p.duration - 4.7) < 0.01 && p.placed.map(\.piece.kind) == ["question", "closing"], "leaving a piece out closes the gap")
out = try await export(p, "less.m4a")
let shorter = try AVAudioFile(forReading: out)
check(abs(Double(shorter.length) / shorter.processingFormat.sampleRate - 4.7) < 0.1, "and the audio is shorter")
var gone = p; gone.pieces[0].file = "/nowhere/a.wav"
let missing = await Assembly.composition(for: gone).missing
check(missing == ["a.wav"], "a missing original is reported")

print("Library")
let lib = Library(folder: tmp.appendingPathComponent("library"))
let u = lib.newFile(for: "Ep 1/2: test")
p.position = 1.25
try Library.save(p, to: u)
let back = try Library.load(u)
check(back == p, "a project comes back the same")
check(lib.newFile(for: "Ep 1/2: test") != u, "a second import never overwrites")
check(try fm.contentsOfDirectory(atPath: audio.path).sorted() == before, "nothing was written next to the originals")

print(failures == 0 ? "All tests passed" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
