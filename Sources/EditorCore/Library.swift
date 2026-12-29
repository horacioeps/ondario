import Foundation

/// Projects are plain JSON files, one per episode, so any other program can read or change them.
public struct Library: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public static var standard: Library {
        if let p = ProcessInfo.processInfo.environment["ONDALIA_LIBRARY"] { return Library(folder: URL(fileURLWithPath: p)) }
        let music = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music"), new = music.appendingPathComponent(AppInfo.name)
        if Rename.move(music.appendingPathComponent("Ondario"), to: new) { Log.add("moved the episodes from Music/Ondario") }
        return Library(folder: new)
    }

    public var files: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return all.filter { $0.pathExtension == "json" }.sorted { Self.modified($0) > Self.modified($1) }
    }

    public static func modified(_ u: URL) -> Date {
        // Through FileManager: URL caches its resource values and would miss changes made by others.
        ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date) ?? .distantPast
    }

    /// A file name that isn't taken, so importing never overwrites a project.
    public func newFile(for name: String) -> URL {
        let base = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var u = folder.appendingPathComponent(base + ".json"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = folder.appendingPathComponent("\(base) \(n).json"); n += 1 }
        return u
    }

    public static func load(_ u: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: u)) }

    /// Atomic: a crash or a power cut leaves the previous version whole.
    public static func save(_ p: Project, to u: URL) throws {
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(p).write(to: u, options: .atomic)
    }
}
