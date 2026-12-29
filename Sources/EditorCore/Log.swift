import Foundation

/// What the app did and when, in ~/Library/Logs, to find out what happened if something fails. It stays on this Mac and
/// holds names of episodes and errors, never the text of a transcript. Above 1 MB it starts again and keeps the previous one.
public enum Log {
    public static let file: URL = {
        let e = ProcessInfo.processInfo.environment
        if let t = e["ONDALIA_TOUR"] { return URL(fileURLWithPath: t).appendingPathComponent("activity.log") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(AppInfo.name)/activity.log")
    }()
    private static let queue = DispatchQueue(label: "log", qos: .utility)

    public static func add(_ line: String) { let now = Date(); queue.async { write(line, at: now, to: file) } }
    /// Waits until everything is written.
    public static func flush() { queue.sync {} }

    /// Local time, always in the same format.
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    static func write(_ line: String, at date: Date, to u: URL, limit: Int = 1_000_000) {
        let fm = FileManager.default
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if ((try? fm.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0) > limit {
            let old = u.appendingPathExtension("1")
            try? fm.removeItem(at: old); try? fm.moveItem(at: u, to: old)
        }
        let text = Data("\(day.string(from: date))  \(line.replacingOccurrences(of: "\n", with: " "))\n".utf8)
        if let h = try? FileHandle(forWritingTo: u) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: text) }
        else { try? text.write(to: u) }
    }
}
