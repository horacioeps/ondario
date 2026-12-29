import EditorCore
import SwiftUI

/// The shortcut of a button, written next to it. View > Show Shortcuts hides them all.
struct Key: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }
    @Environment(\.showKeys) private var on
    var body: some View { if on { Text(keys).sized(10).foregroundStyle(.secondary).opacity(0.8).fixedSize().accessibilityHidden(true) } }
}
private struct ShowKeys: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues { var showKeys: Bool { get { self[ShowKeys.self] } set { self[ShowKeys.self] = newValue } } }

extension Stage {
    var icon: String { switch self { case .noText: "circle.dotted"; case .editing: "circle.lefthalf.filled"; case .exported: "checkmark.circle.fill" } }
    var color: Color { switch self { case .noText: .secondary; case .editing: .orange; case .exported: .green } }
    var label: String { switch self { case .noText: "Some pieces have no text yet"; case .editing: "Being edited"; case .exported: "Exported, with no changes since then" } }
}

/// An episode in the left panel.
struct EpisodeRow: View {
    @ObservedObject var editor: Editor
    let entry: Editor.Entry
    @State private var linking = false
    @State private var link = ""

    var body: some View {
        let facts = editor.facts(of: entry), k = editor.prefs.scale
        HStack(spacing: 6) {
            Label(entry.name, systemImage: "waveform").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if editor.prefs.links, let s = facts?.link, let u = Editor.linkURL(s) {
                Button { NSWorkspace.shared.open(u) } label: { Label("Open Link", systemImage: "link") }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help(s).explains("links-to-notes-and-tasks")
            }
            if let s = facts?.stage { Image(systemName: s.icon).foregroundStyle(s.color).help(s.label).accessibilityLabel(s.label) }
        }
        .font(.system(size: 13 * k)).padding(.vertical, 6 * (k - 1)).help(entry.name).explains("your-episodes")
        .contextMenu {
            Button("Open in Claude Code") { editor.open(entry.url); editor.openInClaude() }
            if editor.prefs.links {
                Button(facts?.link == nil ? "Link to a Note or Task…" : "Change Link…") { link = facts?.link ?? ""; linking = true }
                if facts?.link != nil { Button("Remove Link") { editor.setLink(nil, of: entry) } }
            }
            Divider()
            Button("Show Project File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
            Button("Move Project to Trash") { editor.trash(entry) }
        }
        .alert("Link to a note or task", isPresented: $linking) {
            TextField("Address", text: $link, prompt: Text("obsidian://… or https://…"))
            Button("Cancel", role: .cancel) {}
            Button("Save") { editor.setLink(link, of: entry) }
        } message: { Text("Paste its address. In Obsidian: right-click the note, Copy Obsidian URL.") }
    }
}
