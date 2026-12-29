import AppKit
import EditorCore

/// Everything that can be set in the Settings tab, with its default.
struct Preferences: Equatable, Codable {
    var language = ""
    var pauseMinimum = 1.0, pauseTarget = 0.5, silenceLevel = 6.0
    var levels = true, loudness = -16.0
    var fade = 6.0, margin = 1.5
    var gap = 0.7
    var speed = 1.0, skip = 5.0
    var bits = 24
    var leadIn = 2.0, me = ""
    var textSize = 13.0, documentSize = 17.0, serif = false, documentEdits = true
    var look = "", scale = 1.0, keys = true, cards = true, cardDelay = 4.0, links = false
    static let scales = 0.8...2.0

    private static let key = "preferences"
    @MainActor static func load() -> Preferences {
        guard Tour.folder == nil else { return Preferences() }  // the tests don't depend on what each person has chosen
        let d = UserDefaults.standard
        // The choices made when the app was called Ondario.
        if d.object(forKey: "lastProject") == nil, let old = d.persistentDomain(forName: "com.horacio.ondario") {
            for (k, v) in old where !k.hasPrefix("NS") { d.set((v as? String)?.replacingOccurrences(of: "/Music/Ondario/", with: "/Music/\(AppInfo.name)/") ?? v, forKey: k) }
        }
        var all = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences()))) as? [String: Any] ?? [:]
        // Version 0.2 kept these three on their own.
        for k in ["pauseMinimum", "pauseTarget", "language"] { if let v = d.object(forKey: k) { all[k] = v } }
        // A setting that an older version didn't have keeps its default.
        if let s = d.dictionary(forKey: key) { all.merge(s) { $1 } }
        return (try? JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: all))) ?? Preferences()
    }
    @MainActor func save() {
        guard Tour.folder == nil, let o = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) else { return }
        UserDefaults.standard.set(o, forKey: Self.key)
    }
    @MainActor func applyLook() { NSApp?.appearance = look.isEmpty ? nil : NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
}

/// The version and the moment it was compiled, written by scripts/build-app.sh.
enum Build {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    static let date: Date? = (Bundle.main.object(forInfoDictionaryKey: "OndaliaBuilt") as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
    static var label: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM yyyy, HH:mm"
        return "\(AppInfo.name) \(version)" + (date.map { " · built \(f.string(from: $0))" } ?? "")
    }
}
