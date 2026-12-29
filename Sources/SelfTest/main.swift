import AVFoundation
import EditorCore
import Foundation

// swift run SelfTest            tests with audio made here
// swift run SelfTest <folder>   shows how a real folder would be imported, without writing anything
// swift run SelfTest <folder> <library>      imports it into that library folder
// swift run SelfTest --transcribe-project <json>   gives word times to the pieces of a project that have none
// swift run SelfTest --retime <json>               exact word times with the speech recognition of macOS 26
// swift run SelfTest --cuts <json> <folder> <n>    writes n cut fragments of a project, to check the cuts by ear or by transcribing them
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
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--transcribe-project" {
    let u = URL(fileURLWithPath: CommandLine.arguments[2]); var p = try Library.load(u)
    for f in Set(p.pieces.filter { $0.included && ($0.transcript?.words ?? []).isEmpty }.map(\.file)).sorted() {
        let t = try await OpenAI.transcribe(URL(fileURLWithPath: f), language: ProcessInfo.processInfo.environment["LANGUAGE_CODE"] ?? "", key: ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? "")
        for i in p.pieces.indices where p.pieces[i].file == f { p.pieces[i].transcript = t }
        print((f as NSString).lastPathComponent, t.words.count, "words"); try Library.save(p, to: u)
    }
    exit(0)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--retime" {
    let u = URL(fileURLWithPath: CommandLine.arguments[2]), language = ProcessInfo.processInfo.environment["LANGUAGE_CODE"] ?? ""; var p = try Library.load(u)
    let files = Set(p.pieces.map(\.file)).sorted()
    try await withThrowingTaskGroup(of: (String, [Timed]).self) { g in
        var left = files[...]
        func next() { if let f = left.popFirst() { g.addTask { (f, try await MacSpeech.transcribe(URL(fileURLWithPath: f), language: language).words) } } }
        for _ in 0..<3 { next() }
        for try await (f, heard) in g { for i in p.pieces.indices where p.pieces[i].file == f { p.pieces[i].transcript = p.pieces[i].transcript?.timed(by: heard) }; next() }
    }
    try Library.save(p, to: u); exit(0)
}
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "--cuts" {
    // Cuts spread over a real project, each in its own WAV with what should be heard, to check them with a transcription.
    let p = try Library.load(URL(fileURLWithPath: CommandLine.arguments[2])), dir = URL(fileURLWithPath: CommandLine.arguments[3]), wanted = Int(CommandLine.arguments[4])!
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var list: [[String: String]] = []
    let all = p.pieces.flatMap { q in q.transcript.map { t in t.tokens.indices.dropFirst(12).dropLast(12).map { (q, $0) } } ?? [] }
    for n in 0..<wanted {
        let (q, i) = all[(n * all.count + all.count / 2) / wanted], t = q.transcript!.tokens, w = try Waveform.load(q.url, cache: tmp)
        var x = q; x.setDeleted(true, i..<i + 2, tokens: t, wave: w)
        x.from = max(0, t[i - 10].start - 0.1); x.to = min(q.duration, t[i + 11].end + 0.1)
        try await Assembly.exportWAV(Project(name: "", folder: "", pieces: [x]), to: dir.appendingPathComponent("\(n).wav"))
        list.append(["before": t[i - 10..<i].map(\.text).joined(separator: " "), "gone": t[i..<i + 2].map(\.text).joined(separator: " "), "after": t[i + 2...i + 11].map(\.text).joined(separator: " ")])
    }
    try JSONEncoder().encode(list).write(to: dir.appendingPathComponent("expected.json"))
    exit(0)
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

print("Recording")
var rec = Recording()
rec.replace(0, .infinity, with: .init(file: "a", from: 0, to: 10)); rec.replace(6, .infinity, with: .init(file: "b", from: 0, to: 3))
check(rec.duration == 9 && rec.takes == [.init(file: "a", from: 0, to: 6), .init(file: "b", from: 0, to: 3)], "recording over the end")
rec.replace(2, 4, with: .init(file: "c", from: 0, to: 5))
check(rec.duration == 12 && rec.takes.map(\.file) == ["a", "c", "a", "b"] && rec.takes[2] == .init(file: "a", from: 4, to: 6), "recording over the middle")
let spokenPeaks = [UInt8](repeating: 100, count: 100) + [UInt8](repeating: 0, count: 25) + [UInt8](repeating: 100, count: 100)
check(abs(phraseStart(before: 4.4, in: spokenPeaks) - 2.38) < 0.02 && phraseStart(before: 2.5, in: spokenPeaks) == 0, "the phrase before")
do {
    let r = Recorder(), u = tmp.appendingPathComponent("take.caf"), f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 1024)!
    b.frameLength = 1024; for c in 0..<2 { for i in 0..<1024 { b.floatChannelData![c][i] = 0.5 } }
    try r.start(u, rate: 48000, skipping: 0.1)
    for _ in 0..<200 { r.feed(b) }
    // As if the Mac had been switched off: a copy of the file while it is still open.
    let torn = tmp.appendingPathComponent("torn.caf"); try fm.copyItem(at: u, to: torn)
    let s = r.stop(), g = try AVAudioFile(forReading: u), h = try? AVAudioFile(forReading: torn)
    check(abs(s.seconds - (200 * 1024 / 48000.0 - 0.1)) < 0.001 && abs(Double(g.length) / 48000 - s.seconds) < 0.001 && g.fileFormat.channelCount == 1, "writes every sample, in mono")
    check(abs(Double(h?.length ?? 0) / 48000 - s.seconds) < 0.3, String(format: "a file that was never closed can be read (%.2f of %.2f s)", Double(h?.length ?? 0) / 48000, s.seconds))
}

print("Volume")
let loudDir = tmp.appendingPathComponent("loud"); try fm.createDirectory(at: loudDir, withIntermediateDirectories: true)
try tone("quiet.wav", seconds: [(4, 0.05), (3, 0)], in: loudDir); try tone("loud.wav", seconds: [(4, 0.6)], rate: 44100, channels: 2, in: loudDir); try tone("none.wav", seconds: [(2, 0)], in: loudDir)
let quietFile = loudDir.appendingPathComponent("quiet.wav"), loudFile = loudDir.appendingPathComponent("loud.wav")
let q1 = try Loudness.measure(quietFile) ?? 0, l1 = try Loudness.measure(loudFile) ?? 0
// A 440 Hz tone: its power, less 0.691 and what the filters take at that frequency. Silence doesn't count.
check(abs(q1 - (20 * log10(0.05 / 2.0.squareRoot()) - 0.691)) < 0.5, String(format: "quiet: %.2f LUFS", q1))
check(abs(l1 - (20 * log10(0.6) - 0.691)) < 0.5, String(format: "loud, stereo: %.2f LUFS", l1))
check(try Loudness.measure(loudDir.appendingPathComponent("none.wav")) == nil, "silence has no level")
for (n, both) in [[quietFile], [loudFile], [quietFile, loudFile]].enumerated() {
    let p = Project(name: "", folder: "", pieces: both.map { Piece(file: $0.path, duration: $0 == quietFile ? 7 : 4, speaker: $0.lastPathComponent) })
    var gains: [String: Double] = [:]
    for u in both { gains[u.path] = Loudness.gain(from: try Loudness.load(u, cache: tmp)!, to: -16) }
    let out = loudDir.appendingPathComponent("out\(n).wav")
    try await Assembly.exportWAV(p, to: out, sound: Sound(gains: gains), bits: 16)
    let l = try Loudness.measure(out) ?? 0
    check(abs(l + 16) < 0.3, String(format: "%@ at −16: %.2f LUFS", ["quiet", "loud", "both, mono and stereo,"][n], l))
    if n == 2 {
        let a = try rms(out, 1, 3), b = try rms(out, 8.5, 11)
        check(abs(20 * log10(a / b)) < 0.3, String(format: "both sound the same (%.2f dB apart)", 20 * log10(a / b)))
        check(try AVAudioFile(forReading: out).fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16, "16 bits")
    }
}
try await Assembly.exportWAV(Project(name: "", folder: "", pieces: [Piece(file: loudFile.path, duration: 4, speaker: "A")]), to: loudDir.appendingPathComponent("max.wav"), sound: Sound(gains: [loudFile.path: 5]))
let top = try AVAudioFile(forReading: loudDir.appendingPathComponent("max.wav")), topBuffer = AVAudioPCMBuffer(pcmFormat: top.processingFormat, frameCapacity: 96000)!
try top.read(into: topBuffer, frameCount: 96000)
let highest = (0..<96000).map { abs(topBuffer.floatChannelData![0][$0]) }.max()!
check(highest <= 0.892 && highest > 0.85, String(format: "too much volume never passes −1 dB (%.3f)", highest))

print("Assembly, measured on the exported audio")
func export(_ p: Project, _ name: String) async throws -> URL {
    let out = tmp.appendingPathComponent(name)
    try await Assembly.exportWAV(p, to: out)
    return out
}
func samples(_ u: URL) throws -> [Float] {
    let f = try AVAudioFile(forReading: u), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: b)
    return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}
func length(_ u: URL) throws -> Double { let f = try AVAudioFile(forReading: u); return Double(f.length) / f.processingFormat.sampleRate }
var out = try await export(p, "all.wav")
let whole = try rms(out, 4, 5.4)
check(whole > 0.2, "44.1 kHz stereo sounds next to 48 kHz mono")
let gap = try rms(out, 3.15, 3.6)
check(gap < 0.01, "silence between pieces")
p.pieces[1].included = false
check(abs(p.duration - 4.7) < 0.01 && p.placed.map(\.piece.kind) == ["question", "closing"], "leaving a piece out closes the gap")
out = try await export(p, "less.wav")
check(abs(try length(out) - 4.7) < 0.001, "and the audio is shorter")
var gone = p; gone.pieces[0].file = "/nowhere/a.wav"
let missing = await Assembly.build(gone).missing
check(missing == ["a.wav"], "a missing original is reported")

do { try await Assembly.exportWAV(gone, to: tmp.appendingPathComponent("gone.wav")); check(false, "an incomplete episode isn't exported") }
catch { check(!fm.fileExists(atPath: tmp.appendingPathComponent("gone.wav").path), "an incomplete episode isn't exported") }

print("Cutting words, measured on the exported audio")
// Five words of 0.4 s, each louder than the one before. Pauses: 0.1, 0.5, 0.1 and 2 s.
let levels: [Float] = [0.1, 0.2, 0.3, 0.4, 0.5], pauses = [0.1, 0.5, 0.1, 2.0]
var sound: [(Double, Float)] = [], words: [Timed] = [], clockTime = 0.0
for (i, w) in ["Hola", "qué", "tal", "estás", "amigo"].enumerated() {
    sound.append((0.4, levels[i])); words.append(Timed(text: w, start: clockTime, end: clockTime + 0.4)); clockTime += 0.4
    if i < 4 { sound.append((pauses[i], 0)); clockTime += pauses[i] }
}
try tone("words.wav", seconds: sound, in: tmp)
let wordsURL = tmp.appendingPathComponent("words.wav"), wave = try Waveform.load(wordsURL, cache: tmp.appendingPathComponent("cache"))
let spoken = Transcript(text: "Hola, ¿qué tal estás, amigo?", segments: [], words: words), tokens = spoken.tokens
check(tokens.map(\.text) == ["Hola,", "¿qué", "tal", "estás,", "amigo?"], "each word keeps its punctuation")
let intact = Piece(file: wordsURL.path, duration: clockTime, speaker: "A", transcript: spoken)
func project(_ pieces: Piece...) -> Project { Project(name: "x", folder: "/", pieces: pieces) }
var one = intact
one.setDeleted(true, 2..<3, tokens: tokens, wave: wave)
check(tokens.map(one.isDeleted) == [false, false, true, false, false], "only that word is deleted")
check(abs(one.length - (clockTime - 0.5)) < 0.05, String(format: "the longer pause around it stays (%.2f s)", one.length))
let cutAudio = try samples(try await export(project(one), "cut.wav"))
let found = stride(from: 0, to: cutAudio.count - 4800, by: 2400).map { cutAudio[$0..<$0 + 4800].map(abs).max()! }
check(!found.contains { abs($0 - 0.3) < 0.03 } && found.contains { abs($0 - 0.2) < 0.03 } && found.contains { abs($0 - 0.4) < 0.03 }, "it isn't heard, and its neighbours are")
var hard = intact; hard.cuts = [Cut(start: 0.2003, end: 1.4007)]  // in the middle of two words
let joined = try samples(try await export(project(hard), "hard.wav"))
let normal = zip(cutAudio, cutAudio.dropFirst()).map { abs($0 - $1) }.max()!, jump = zip(joined, joined.dropFirst()).map { abs($0 - $1) }.max()!
check(jump <= normal * 1.05, String(format: "a cut inside a word doesn't click (step %.3f, normal %.3f)", jump, normal))
let edge = Int(0.2003 * 48000)
check(joined[(edge - 10)..<(edge + 10)].map(abs).max()! < 0.03, "both sides fade at the cut")
one.setDeleted(true, 1..<2, tokens: tokens, wave: wave)
check(one.cuts.count == 1, "neighbouring words become one cut")
one.setDeleted(false, 2..<3, tokens: tokens, wave: wave)
check(tokens.map(one.isDeleted) == [false, true, false, false, false], "restore one of two")
one.setDeleted(false, 1..<2, tokens: tokens, wave: wave)
check(one == intact, "restoring everything leaves the piece as it was")
one.setDeleted(true, 0..<5, tokens: tokens, wave: wave)
check(one.length == 0 && project(one, intact).placed.count == 1, "a piece without words leaves no gap")

let better = spoken.timed(by: [Timed(text: "hola", start: 0.1, end: 0.3), Timed(text: "que", start: 0.6, end: 0.8), Timed(text: "esto", start: 1.5, end: 1.9), Timed(text: "amigo", start: 4, end: 4.4)])
check(better.words.map(\.text) == words.map(\.text) && better.words[1].start == 0.6 && better.words[4].end == 4.4, "exact times from another transcription, with the same text")
check(better.words[2].start >= 0.8 && better.words[3].end <= 4 && zip(better.words, better.words.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 }, "a word written differently stays between its neighbours")
check(spoken.timed(by: [Timed(text: "nothing", start: 9, end: 10)]) == spoken, "another conversation changes nothing")

print("Pauses")
let quiet = wave.silences(minimum: 1)
check(quiet.count == 1, "one long pause")
one = intact; one.shorten(quiet[0], to: 0.5)
check(abs(one.length - (clockTime - 1.5)) < 0.06 && !tokens.contains(where: one.isDeleted), "2 s become 0.5 s and no word is lost")
one.shorten(quiet[0], to: 1); check(one.cuts.count == 1 && abs(one.length - (clockTime - 1)) < 0.06, "changing the length again doesn't add up")
one.restorePause(quiet[0]); check(one == intact, "a pause comes back")

print("Splitting, moving and times")
one = intact; one.shorten(quiet[0], to: 0.5)
for t in [0.0, 0.7, 1.9, 2.2] { check(abs(one.heard(at: one.source(at: t)) - t) < 0.0001, "time \(t) goes to the file and back") }
let halves = one.split(at: 0.95, wave: wave)!
check(abs(project(halves.0, halves.1).duration - one.length) < 0.0001, "two halves in a row last the same as the whole")
let wholeAudio = try samples(try await export(project(one), "whole.wav")), halvesAudio = try samples(try await export(project(halves.0, halves.1), "halves.wav"))
check(abs(wholeAudio.count - halvesAudio.count) <= 2 && !zip(wholeAudio, halvesAudio).contains { abs($0 - $1) > 0.02 }, "and sound the same")
check(abs(project(halves.0, p.pieces[2], halves.1).duration - (one.length + 1 + 1.4)) < 0.001, "another recording fits between them")
var many = intact; many.cuts = (0..<30).map { Cut(start: 0.05 + Double($0) * 0.1, end: 0.09 + Double($0) * 0.1) }
check(abs(try length(try await export(project(many), "many.wav")) - many.length) < 0.001, "thirty cuts add no error")
check(Waveform(peaks: (0..<100_000).map { $0 % 500 < 480 ? 200 : 0 }).breaks(maximum: 900).allSatisfy { Int($0 * 50) % 500 >= 479 }, "a long recording is divided at its pauses")

print("Library")
let old = #"{"format":1,"name":"a","folder":"/","gap":0.7,"position":0,"pieces":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","file":"/a.wav","duration":3,"speaker":"A","kind":"","included":true}]}"#
check(try JSONDecoder().decode(Project.self, from: Data(old.utf8)).duration == 3, "a project of version 0.1 opens")
let lib = Library(folder: tmp.appendingPathComponent("library"))
let u = lib.newFile(for: "Ep 1/2: test")
p.position = 1.25
try Library.save(p, to: u)
let back = try Library.load(u)
check(back == p, "a project comes back the same")
check(lib.newFile(for: "Ep 1/2: test") != u, "a second import never overwrites")
check(try fm.contentsOfDirectory(atPath: audio.path).sorted() == before, "nothing was written next to the originals")

print("State of an episode")
var state = p; for i in state.pieces.indices { state.pieces[i].transcript = Transcript(text: "hello") }
check(state.stage == .editing, "with text, being edited")
state.exported = state.fingerprint; state.position = 9; state.pieces[0].speaker = "Other"; check(state.stage == .exported, "exported, whatever the names")
state.gap += 1; check(state.stage == .editing, "until its sound changes")
state.pieces[0].transcript = nil; check(state.stage == .noText, "without text")

print("Old name")
let oldHome = tmp.appendingPathComponent("Ondario"), newHome = tmp.appendingPathComponent("Ondalia")
let takes = oldHome.appendingPathComponent("Recordings/In Progress"); try fm.createDirectory(at: takes, withIntermediateDirectories: true)
var moved = p; moved.pieces[0].file = oldHome.path + "/Recordings/a.wav"
try Library.save(moved, to: oldHome.appendingPathComponent("a.json"))
try JSONEncoder().encode([takes.path + "/take.caf"]).write(to: takes.appendingPathComponent("recording.json"))
let day = Date(timeIntervalSince1970: 1_700_000_000); try fm.setAttributes([.modificationDate: day], ofItemAtPath: oldHome.appendingPathComponent("a.json").path)
check(Rename.move(oldHome, to: newHome) && !fm.fileExists(atPath: oldHome.path), "the folder moves")
let after = try Library.load(newHome.appendingPathComponent("a.json"))
check(after.pieces[0].file == newHome.path + "/Recordings/a.wav" && after.pieces[1...] == p.pieces[1...], "its recordings are found, and the others are not touched")
check(try JSONDecoder().decode([String].self, from: Data(contentsOf: newHome.appendingPathComponent("Recordings/In Progress/recording.json"))) == [newHome.path + "/Recordings/In Progress/take.caf"], "also an unfinished one")
check(Library.modified(newHome.appendingPathComponent("a.json")) == day, "and the order of the list stays")
try fm.createDirectory(at: oldHome, withIntermediateDirectories: true); check(!Rename.move(oldHome, to: newHome), "never over a new folder")

print(failures == 0 ? "All tests passed" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
