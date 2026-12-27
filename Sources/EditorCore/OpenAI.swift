import AVFoundation
import Security

/// API keys live in the macOS Keychain. They are never written to a project or a preferences file.
public enum Keychain {
    static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: AppInfo.id, kSecAttrAccount: account]
    }
    public static func get(_ account: String) -> String? {
        var q = query(account), out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult public static func set(_ value: String, for account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        if value.isEmpty { return true }
        var q = query(account); q[kSecValueData] = Data(value.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

public enum OpenAI {
    public enum Failure: LocalizedError {
        case noKey, export(String), server(Int, String)
        public var errorDescription: String? {
            switch self {
            case .noKey: return "Add your OpenAI key in Settings to transcribe."
            case .export(let f): return "“\(f)” could not be prepared for transcription."
            case .server(let c, let m): return "OpenAI answered with an error (\(c)): \(m)"
            }
        }
    }

    public static var key: String? {
        let k = Keychain.get("openai") ?? ProcessInfo.processInfo.environment["OPENAI_API_KEY"]
        return k?.isEmpty == false ? k : nil
    }

    /// Transcribes with a time for every word. `language` is an ISO code, or empty to detect it.
    /// `breaks` divides long recordings: the API takes 25 MB at most.
    public static func transcribe(_ url: URL, language: String, key: String, breaks: [Double] = []) async throws -> Transcript {
        guard !breaks.isEmpty else { return try await part(url, nil, language: language, key: key) }
        var all = Transcript(text: "")
        for (a, b) in zip([0] + breaks, breaks.map(Optional.some) + [nil]) {
            let range = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 48000), end: b.map { CMTime(seconds: $0, preferredTimescale: 48000) } ?? .positiveInfinity)
            let t = try await part(url, range, language: language, key: key)
            let move = { (x: Timed) in Timed(text: x.text, start: x.start + a, end: x.end + a) }
            all.text += (all.text.isEmpty ? "" : " ") + t.text
            all.segments += t.segments.map(move); all.words += t.words.map(move)
        }
        return all
    }

    private static func part(_ url: URL, _ range: CMTimeRange?, language: String, key: String) async throws -> Transcript {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: tmp) }
        // The API refuses .opus, so everything goes as M4A.
        guard let ex = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetAppleM4A) else { throw Failure.export(url.lastPathComponent) }
        ex.outputURL = tmp; ex.outputFileType = .m4a
        if let range { ex.timeRange = range }
        await ex.export()
        guard ex.status == .completed, let audio = try? Data(contentsOf: tmp) else { throw Failure.export(url.lastPathComponent) }

        let boundary = UUID().uuidString
        var body = Data()
        func field(_ n: String, _ v: String) { body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".utf8)) }
        field("model", "whisper-1"); field("response_format", "verbose_json")
        field("timestamp_granularities[]", "word"); field("timestamp_granularities[]", "segment")
        if !language.isEmpty { field("language", language) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audio); body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var r = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!, timeoutInterval: 600)
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, resp) = try await URLSession.shared.upload(for: r, from: body)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let e = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            throw Failure.server(code, e?["message"] as? String ?? "no details")
        }
        guard let t = Transcript(whisper: data) else { throw Failure.server(code, "no speech found") }
        return t
    }
}
