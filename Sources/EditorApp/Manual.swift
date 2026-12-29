import SwiftUI

/// MANUAL.md, the same file that is on GitHub: chapters (##) with sections (###). A link to a section is the one GitHub uses.
struct ManualBook {
    enum Block { case paragraph(String), item(String, String), table([[String]]) }
    struct Section: Identifiable { let id: String, title: String, isChapter: Bool; var text = "", blocks: [Block] = []
        /// The first paragraph, which is also what the card over a button says.
        var summary: String { for case .paragraph(let t) in blocks { return t }; return "" }
    }
    private(set) var chapters: [[Section]] = []
    var sections: [Section] { chapters.flatMap { $0 } }

    static let shared = ManualBook(Bundle.main.url(forResource: "MANUAL", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")

    init(_ source: String) {
        var found: [Section] = []
        for line in source.components(separatedBy: "\n") {
            if line.hasPrefix("## ") || line.hasPrefix("### ") {
                let chapter = line.hasPrefix("## "), title = String(line.dropFirst(chapter ? 3 : 4))
                found.append(Section(id: Self.anchor(title), title: title, isChapter: chapter))
            } else if !found.isEmpty { found[found.count - 1].text += line + "\n" }
        }
        for var s in found {
            s.blocks = Self.blocks(s.text)
            if s.isChapter || chapters.isEmpty { chapters.append([s]) } else { chapters[chapters.count - 1].append(s) }
        }
    }
    static func anchor(_ title: String) -> String { String(title.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.map { $0 == " " ? "-" : $0 }) }

    private static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        for part in text.components(separatedBy: "\n\n") {
            let lines = part.split(separator: "\n").map(String.init)
            guard let first = lines.first else { continue }
            if first.hasPrefix("|") {
                out.append(.table(lines.filter { !$0.hasPrefix("|---") }.map { $0.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast().map { $0.trimmingCharacters(in: .whitespaces) } }))
            } else if first.hasPrefix("- ") { out += lines.map { .item("•", String($0.dropFirst(2))) } }
            else if first.first?.isNumber == true, first.contains(". ") {
                out += lines.map { l in let r = l.range(of: ". ")!; return .item(String(l[..<r.lowerBound]) + ".", String(l[r.upperBound...])) }
            } else { out.append(.paragraph(lines.joined(separator: " "))) }
        }
        return out
    }

    func chapter(of id: String) -> [Section]? { chapters.first { $0.contains { $0.id == id } } }
    /// Sections with every word, accents and capitals aside.
    func search(_ query: String) -> [Section] {
        let words = query.split(separator: " ")
        return words.isEmpty ? [] : sections.filter { s in words.allSatisfy { s.title.localizedStandardContains($0) || s.text.localizedStandardContains($0) } }
    }
    /// Links that lead nowhere, for the tests.
    var broken: [String] {
        let ids = Set(sections.map(\.id))
        return sections.flatMap { $0.text.matches(of: #/\]\(#([^)]+)\)/#).map { String($0.1) } }.filter { !ids.contains($0) }
    }
}

/// Contents and search on the left, one chapter on the right.
struct ManualView: View {
    @ObservedObject var editor: Editor
    @Environment(\.textScale) private var scale
    private let book = ManualBook.shared
    private var at: String { editor.manualAt ?? book.sections.first?.id ?? "" }

    var body: some View {
        HStack(spacing: 0) {
            contents.frame(width: 150 + 80 * scale)
            Divider()
            chapter
        }
        .background(Color(nsColor: .textBackgroundColor))
        .environment(\.openURL, OpenURLAction { u in
            guard u.scheme == nil, let to = u.fragment else { return .systemAction }
            editor.manualAt = to; return .handled
        })
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Search the manual", text: $editor.manualSearch).textFieldStyle(.roundedBorder).padding(10)
                .onSubmit { if let f = book.search(editor.manualSearch).first { editor.manualAt = f.id } }
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if editor.manualSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                        let open = book.chapter(of: at)?.first?.id
                        ForEach(book.chapters, id: \.[0].id) { c in
                            entry(c[0])
                            if c[0].id == open { ForEach(c.dropFirst()) { entry($0) } }
                        }
                    } else {
                        let found = book.search(editor.manualSearch)
                        if found.isEmpty { Text("Not in the manual.").foregroundStyle(.secondary).padding(8) }
                        ForEach(found) { entry($0) }
                    }
                }.padding(.horizontal, 8).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private func entry(_ s: ManualBook.Section) -> some View {
        Button { editor.manualAt = s.id } label: {
            Text(s.title).sized(13, s.isChapter ? .semibold : .regular).foregroundStyle(s.isChapter || s.id == at ? Color.primary : .secondary)
                .multilineTextAlignment(.leading).padding(.leading, s.isChapter ? 8 : 20).padding(.trailing, 6).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(s.id == at ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(s.id == at ? .isSelected : [])
    }

    private var chapter: some View {
        GeometryReader { g in ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    if let c = book.chapter(of: at) {
                        ForEach(c) { s in
                            Text(s.title).sized(s.isChapter ? 24 : 17, .bold).padding(.top, s.isChapter ? 0 : 16 * scale).id(s.id)
                            ForEach(Array(s.blocks.enumerated()), id: \.offset) { block($1) }
                        }
                    } else { Text("The manual is missing from this build.") }
                }
                .sized(14).lineSpacing(4 * scale).textSelection(.enabled)
                .frame(maxWidth: 680 * scale, alignment: .leading).padding(.horizontal, 36).padding(.top, 28)
                .padding(.bottom, g.size.height * 0.8)  // so the last section can reach the top too
                .frame(maxWidth: .infinity)
            }
            .id(book.chapter(of: at)?.first?.id)
            .onAppear { go(proxy) }.onChange(of: at) { go(proxy) }
        } }
    }
    private func go(_ proxy: ScrollViewProxy) { DispatchQueue.main.async { proxy.scrollTo(at, anchor: .top) } }

    @ViewBuilder private func block(_ b: ManualBook.Block) -> some View {
        switch b {
        case .paragraph(let t): rich(t).fixedSize(horizontal: false, vertical: true)
        case .item(let mark, let t):
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(mark).foregroundStyle(.secondary).frame(minWidth: 18 * scale, alignment: .trailing); rich(t).fixedSize(horizontal: false, vertical: true) }
        case .table(let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 18 * scale, verticalSpacing: 7 * scale) {
                ForEach(rows.indices, id: \.self) { r in
                    if r > 0 { Divider() }
                    GridRow { ForEach(rows[r].indices, id: \.self) { rich(rows[r][$0]).fontWeight(r == 0 ? .semibold : .regular).foregroundStyle(r == 0 ? .secondary : .primary).fixedSize(horizontal: false, vertical: true) } }
                }
            }.padding(12 * scale).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }
    private func rich(_ s: String) -> Text { Text((try? AttributedString(markdown: s)) ?? AttributedString(s)) }
}
