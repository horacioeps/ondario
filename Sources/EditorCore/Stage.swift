import CryptoKit
import Foundation

/// How far an episode has got.
public enum Stage: String, Sendable { case noText, editing, exported }

extension Project {
    /// Changes when the sound of the episode changes: order, cuts, silences and what is left out. Not with names or text.
    public var fingerprint: String {
        struct Sound: Encodable { var file: String, from: Double?, to: Double?, cuts: [Cut] }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        let data = (try? e.encode(pieces.filter(\.included).map { Sound(file: $0.file, from: $0.from, to: $0.to, cuts: $0.cuts) })) ?? Data()
        return SHA256.hash(data: data + Data("\(gap)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    public var stage: Stage {
        if let exported, exported == fingerprint { return .exported }
        return pieces.contains { $0.included && $0.transcript == nil } ? .noText : .editing
    }
}

/// Before version 0.2.3 the app was called Ondario and kept its episodes in Music/Ondario.
public enum Rename {
    /// Moves the folder, and changes the paths of the recordings made in it. Does nothing if there is already a new one.
    @discardableResult public static func move(_ old: URL, to new: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path), (try? fm.moveItem(at: old, to: new)) != nil else { return false }
        let files = (fm.enumerator(at: new, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "json" }
        func escaped(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "\\/") }
        for u in files {
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let t = s.replacingOccurrences(of: old.path + "/", with: new.path + "/").replacingOccurrences(of: escaped(old.path + "/"), with: escaped(new.path + "/"))
            guard t != s else { continue }
            let date = Library.modified(u)
            try? Data(t.utf8).write(to: u, options: .atomic)
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: u.path)  // the list is in order of last change
        }
        return true
    }
}
