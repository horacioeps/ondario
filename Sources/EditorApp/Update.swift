import AppKit
import EditorCore

/// Notices that a newer build has been installed over the running one. Two equal readings in a row are needed, so a
/// half-copied app doesn't count.
struct UpdateWatcher {
    struct Stamp: Equatable {
        let inode: Int, size: Int, modified: Date
        static func read(_ u: URL?) -> Stamp? {
            guard let u, let a = try? FileManager.default.attributesOfItem(atPath: u.path), let i = a[.systemFileNumber] as? Int, let s = a[.size] as? Int, let m = a[.modificationDate] as? Date else { return nil }
            return Stamp(inode: i, size: s, modified: m)
        }
    }
    private let first: Stamp?
    private var last: Stamp?
    init(_ s: Stamp?) { first = s; last = s }
    mutating func isNew(_ now: Stamp?) -> Bool {
        defer { last = now }
        guard let first, let now else { return false }
        return now != first && now == last
    }
}

enum Relauncher {
    /// Opens the app again as soon as this process ends: a small shell waits for it.
    @MainActor static func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $n -lt 150 ]; do n=$((n+1)); sleep 0.2; done; exec /usr/bin/open \"$2\"", "relaunch", "\(getpid())", Bundle.main.bundlePath]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { NSSound.beep(); return }
        NSApp.terminate(nil)
    }
}

/// Opens Claude Code in the folder of the episodes with the first lines already written. Nothing is sent until the person presses Return.
enum ClaudeCode {
    static func prompt(for file: URL, _ p: Project) -> String {
        """
        Edit the podcast episode in "\(file.path)", a project of \(AppInfo.name). The app may be open: it reloads the file when it changes, and ⌘Z undoes your change.

        How it works: `pieces` are played in order, with `gap` seconds of silence between them. Each piece uses the recording in `file` from `from` to `to` (seconds of the recording; without them, all of it), and its `cuts` (`start`, `end`, `pause`) are not heard. `included: false` leaves the piece out. `transcript.words` has the time of each word in the recording: to delete words, add a cut from the first to the last, with its edges in the silences beside them.

        Rules: first copy the file to a `Backups` folder next to it. Change only what I ask. Never modify, move or delete the recordings. Keep every other field as it is. Write the file in one step and check that it is valid JSON.

        What I want: 
        """
    }
    static func link(for file: URL, _ p: Project) -> URL? {
        var c = URLComponents(); c.scheme = "claude-cli"; c.host = "open"
        // A plus sign would be read as a space.
        let safe = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&=;"))
        func item(_ n: String, _ v: String) -> URLQueryItem { URLQueryItem(name: n, value: v.addingPercentEncoding(withAllowedCharacters: safe)) }
        c.percentEncodedQueryItems = [item("cwd", file.deletingLastPathComponent().path), item("q", prompt(for: file, p))]
        return c.url
    }
}
