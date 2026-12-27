import AVFoundation
import NaturalLanguage
import Speech

/// The speech recognition of macOS 26, which works on this Mac without sending anything.
/// Its text is plainer than Whisper's, and its word times are better.
public enum MacSpeech {
    public enum Failure: LocalizedError {
        case unavailable, nothing(String)
        public var errorDescription: String? {
            switch self {
            case .unavailable: return "This Mac can't transcribe that language by itself. Choose the spoken language in Settings, or add an OpenAI key."
            case .nothing(let f): return "This Mac didn't understand any words in “\(f)”. Check the spoken language in Settings."
            }
        }
    }

    /// Whether this Mac can do it now, without downloading a language.
    public static func ready(language: String) async -> Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return await Recognizer.installed(language) != nil }
        #endif
        return false
    }

    /// The language most of these texts are in, or nothing if there is little to go by.
    public static func language(of texts: [String]) -> String {
        let all = texts.joined(separator: " ").prefix(3000)
        return all.count > 40 ? NLLanguageRecognizer.dominantLanguage(for: String(all))?.rawValue ?? "" : ""
    }

    /// The same transcript with exact word times, if this Mac knows its language. Otherwise, as it was.
    public static func retimed(_ t: Transcript, _ url: URL, language: String) async -> Transcript {
        let code = language.isEmpty ? Self.language(of: [t.text]) : language
        guard !code.isEmpty, await ready(language: code), let mine = try? await transcribe(url, language: code) else { return t }
        return t.timed(by: mine.words)
    }

    public static func transcribe(_ url: URL, language: String) async throws -> Transcript {
        #if compiler(>=6.2)
        if #available(macOS 26, *), let r = await Recognizer.installed(language) { return try await r.transcribe(url) }
        #endif
        throw Failure.unavailable
    }
}

#if compiler(>=6.2)  // the SDK of Xcode 26
@available(macOS 26, *) private enum Recognizer {
    case speech(Locale), dictation(Locale)

    static func installed(_ language: String) async -> Recognizer? {
        let mine = Locale.current, code = language.isEmpty ? mine.language.languageCode?.identifier ?? "en" : language
        func pick(_ all: [Locale]) -> Locale? {
            let same = all.filter { $0.language.languageCode?.identifier == code }
            return same.first { $0.region == mine.region } ?? same.sorted { $0.identifier < $1.identifier }.first
        }
        if let l = pick(await SpeechTranscriber.installedLocales) { return .speech(l) }
        if let l = pick(await DictationTranscriber.installedLocales) { return .dictation(l) }
        return nil
    }

    func transcribe(_ url: URL) async throws -> Transcript {
        let file = try AVAudioFile(forReading: url)
        switch self {
        case .speech(let l):
            let t = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await Self.run(file, t) { var out: [AttributedString] = []; for try await r in t.results { out.append(r.text) }; return out }
        case .dictation(let l):
            let t = DictationTranscriber(locale: l, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await Self.run(file, t) { var out: [AttributedString] = []; for try await r in t.results { out.append(r.text) }; return out }
        }
    }

    private static func run(_ file: AVAudioFile, _ module: any SpeechModule, _ collect: @escaping @Sendable () async throws -> [AttributedString]) async throws -> Transcript {
        let analyzer = SpeechAnalyzer(modules: [module])
        async let results = collect()
        if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
        var all = Transcript(text: "")
        for r in try await results {
            let text = String(r.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            var words: [Timed] = []
            for part in r.runs {
                let s = String(r[part.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let t = part.audioTimeRange, t.start.isNumeric, t.end.isNumeric, s.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                words.append(Timed(text: s, start: t.start.seconds, end: t.end.seconds))
            }
            guard let a = words.first, let b = words.last else { continue }
            all.text += (all.text.isEmpty ? "" : " ") + text
            all.segments.append(Timed(text: text, start: a.start, end: b.end)); all.words += words
        }
        guard !all.words.isEmpty else { throw MacSpeech.Failure.nothing(file.url.lastPathComponent) }
        return all
    }
}
#endif
