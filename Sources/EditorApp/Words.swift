import AppKit
import Combine
import EditorCore
import SwiftUI

/// Words and punctuation of each transcript, worked out once.
@MainActor enum Tokens {
    private static var known: [UUID: (Transcript, [Token])] = [:]
    static func of(_ p: Piece) -> [Token] {
        guard let t = p.transcript else { return [] }
        if let k = known[p.id], k.0 == t { return k.1 }
        let tokens = t.tokens
        known[p.id] = (t, tokens)
        return tokens
    }
    static func forget() { known = [:] }
}

/// What is selected in the text: words, or a single pause.
struct WordSelection: Equatable { var piece: UUID; var tokens: Range<Int> = 0..<0; var pause: ClosedRange<Double>? }

final class WordsView: NSTextView {
    weak var words: PieceWords.Coordinator?
    override func mouseDown(with e: NSEvent) {
        super.mouseDown(with: e)  // returns when the mouse is released
        if selectedRange().length == 0 { words?.clicked(at: characterIndexForInsertion(at: convert(e.locationInWindow, from: nil))) }
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 51, 117: words?.editor?.deleteSelection()
        case 53: words?.editor?.selection = nil
        default: super.keyDown(with: e)
        }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let m = NSMenu()
        guard let ed = words?.editor, ed.selection != nil else { return super.menu(for: e) }
        func add(_ title: String, _ on: Bool, _ a: @escaping () -> Void) {
            let i = ActionItem(title: title, action: #selector(ActionItem.run), keyEquivalent: ""); i.target = i; i.act = a
            if on { m.addItem(i) }
        }
        add(ed.selection?.pause == nil ? "Delete Words" : "Shorten Pause", ed.canDelete) { ed.deleteSelection() }
        add("Restore", ed.canRestore) { ed.restoreSelection() }
        add("Hear Original", ed.canRestore) { ed.hear(original: true) }
        add("Hear Edited", ed.canRestore) { ed.hear(original: false) }
        add("Keep Only These Words", ed.selection?.pause == nil) { ed.keepOnlySelection() }
        m.addItem(.separator())
        m.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        return m
    }
    /// The text has to be laid out at the width it is shown, not at the last one SwiftUI asked about.
    override func layout() {
        if let c = textContainer, abs(c.size.width - bounds.width) > 0.5 { c.size.width = bounds.width }
        super.layout()
    }
    func height(for width: CGFloat) -> CGFloat {
        guard let c = textContainer, let l = layoutManager else { return 20 }
        if abs(c.size.width - width) > 0.5 { c.size.width = width; needsLayout = true }
        l.ensureLayout(for: c)
        return ceil(l.usedRect(for: c).height) + 1
    }
}
private final class ActionItem: NSMenuItem { var act: () -> Void = {}; @objc func run() { act() } }

/// The text of a piece. A click plays from that word, and what is deleted here is cut from the audio.
struct PieceWords: NSViewRepresentable {
    let editor: Editor, transport: Transport
    let piece: Piece, start: Double?, silences: [ClosedRange<Double>], selection: WordSelection?
    /// The same text, small under the tracks or large as a document.
    struct Style: Equatable { var size = 13.0, serif = false, paragraphs = false, edits = true }
    var style = Style()

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WordsView {
        let c = context.coordinator, layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        box.lineFragmentPadding = 0
        c.storage.addLayoutManager(layout); layout.addTextContainer(box)
        let v = WordsView(frame: NSRect(x: 0, y: 0, width: 600, height: 20), textContainer: box)
        v.isEditable = false; v.isSelectable = true; v.drawsBackground = false; v.textContainerInset = .zero
        v.isVerticallyResizable = false; v.isHorizontallyResizable = false
        v.delegate = c; v.words = c; c.view = v; c.editor = editor
        v.setAccessibilityLabel("Transcript")
        c.clock = transport.$time.sink { [weak c] t in MainActor.assumeIsolated { c?.highlight(at: t) } }
        return v
    }
    func updateNSView(_ v: WordsView, context: Context) {
        let c = context.coordinator
        if c.piece != piece || c.silences != silences || c.style != style { c.show(piece, silences, style) }
        c.start = start
        c.highlight(at: transport.time)
        c.mark(selection?.piece == piece.id ? selection : nil)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView v: WordsView, context: Context) -> CGSize? {
        let w = proposal.width ?? 600
        guard w.isFinite, w > 20 else { return nil }
        return CGSize(width: w, height: v.height(for: w))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        struct Item { var range: NSRange; var token: Int?; var pause: ClosedRange<Double>?; var at: Double; var gone: Bool }
        let storage = NSTextStorage()
        weak var view: WordsView?, editor: Editor?
        var clock: AnyCancellable?
        fileprivate(set) var piece: Piece?, silences: [ClosedRange<Double>] = [], start: Double?, style = Style()
        private(set) var items: [Item] = []
        private var lit: Int?, own = false

        func show(_ p: Piece, _ silences: [ClosedRange<Double>], _ look: Style) {
            piece = p; style = look; self.silences = silences; items = []; lit = nil
            let tokens = Tokens.of(p), out = NSMutableAttributedString(), w = p.window
            let style = NSMutableParagraphStyle(); style.lineSpacing = look.size * 0.23; style.paragraphSpacing = look.size * 0.6
            var font = NSFont.systemFont(ofSize: look.size)
            if look.serif, let d = font.fontDescriptor.withDesign(.serif) { font = NSFont(descriptor: d, size: look.size) ?? font }
            let body: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
            let struck: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.tertiaryLabelColor, .strikethroughStyle: NSUnderlineStyle.single.rawValue]
            func append(_ s: String, _ extra: [NSAttributedString.Key: Any], token: Int? = nil, pause: ClosedRange<Double>? = nil, at: Double, gone: Bool) {
                items.append(Item(range: NSRange(location: out.length, length: (s as NSString).length), token: token, pause: pause, at: at, gone: gone))
                out.append(NSAttributedString(string: s, attributes: body.merging(extra) { $1 }))
                // The space between two deleted words is struck too, so the line has no holes; it is redone below.
                out.append(NSAttributedString(string: " ", attributes: body))
            }
            var pauses = (look.edits ? silences : []).filter { $0.upperBound > w.start && $0.lowerBound < w.end }[...]
            func pause(_ r: ClosedRange<Double>) {
                let mid = (r.lowerBound + r.upperBound) / 2, long = r.upperBound - r.lowerBound
                let gone = p.cuts.contains { !$0.pause && $0.start <= mid && $0.end > mid }
                let label = p.shortening(of: r).map { String(format: "[%.1f → %.1f s]", long, long - ($0.end - $0.start)) } ?? String(format: "[%.1f s]", long)
                var dress: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: look.size - 1, weight: .regular), .foregroundColor: NSColor.systemOrange]
                if gone { dress.merge(struck) { $1 } }
                append(label, dress, pause: r, at: r.lowerBound, gone: gone)
            }
            var sinceBreak = 0, ended = false
            for i in p.visible(tokens) {
                while let r = pauses.first, (r.lowerBound + r.upperBound) / 2 <= tokens[i].middle { pause(r); pauses.removeFirst() }
                let gone = p.isDeleted(tokens[i])
                if gone, !look.edits { continue }
                // A page of continuous speech is hard to read: a new paragraph after some sentences.
                if look.paragraphs, ended, sinceBreak >= 55 { out.replaceCharacters(in: NSRange(location: out.length - 1, length: 1), with: "\n"); sinceBreak = 0 }
                sinceBreak += 1; ended = tokens[i].text.last.map { ".?!…".contains($0) } ?? false
                append(tokens[i].text, gone ? struck : [:], token: i, at: tokens[i].start, gone: gone)
            }
            if tokens.isEmpty, let t = p.transcript?.text { out.append(NSAttributedString(string: t + (pauses.isEmpty ? "" : "\nPauses: "), attributes: body)) }
            pauses.forEach(pause)
            for (a, b) in zip(items, items.dropFirst()) where a.gone && b.gone && NSMaxRange(a.range) + 1 == b.range.location {
                out.addAttributes(struck, range: NSRange(location: NSMaxRange(a.range), length: 1))
            }
            own = true; storage.setAttributedString(out); own = false
        }

        /// Marks the word that is being heard, without laying out the text again.
        func highlight(at t: Double) {
            guard let v = view, let l = v.layoutManager, let p = piece else { return }
            var now: Int?
            if let start, t >= start - 0.001, t < start + p.length {
                let s = p.source(at: t - start) + 0.02
                now = items.lastIndex { $0.token != nil && !$0.gone && $0.at <= s }
            }
            guard now != lit else { return }
            if let i = lit, i < items.count { l.removeTemporaryAttribute(.backgroundColor, forCharacterRange: items[i].range) }
            if let i = now { l.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.4), forCharacterRange: items[i].range) }
            lit = now
        }

        /// Shows the selection the editor has, which may have changed with a button or in another piece.
        func mark(_ s: WordSelection?) {
            guard let v = view else { return }
            var r = NSRange(location: 0, length: 0)
            if let s {
                let chosen = items.filter { i in s.pause != nil ? i.pause == s.pause : i.token.map(s.tokens.contains) ?? false }
                if let a = chosen.first, let b = chosen.last { r = NSUnionRange(a.range, b.range) }
            }
            guard r.length > 0 || v.selectedRange().length > 0, v.selectedRange() != r else { return }
            own = true; v.setSelectedRange(r); own = false
        }

        func clicked(at index: Int) {
            guard let editor, let p = piece else { return }
            guard let n = items.firstIndex(where: { index >= $0.range.location && index <= NSMaxRange($0.range) }) else { editor.selection = nil; return }
            let i = items[n]
            if let r = i.pause, !i.gone { editor.selection = WordSelection(piece: p.id, pause: r) }
            else if i.gone {
                // The whole run of deleted words, to hear it or bring it back.
                var a = n, b = n
                while a > 0, items[a - 1].gone { a -= 1 }
                while b + 1 < items.count, items[b + 1].gone { b += 1 }
                let t = items[a...b].compactMap(\.token)
                editor.selection = t.isEmpty ? nil : WordSelection(piece: p.id, tokens: t.first!..<t.last! + 1)
            } else { editor.selection = nil }
            editor.seek(piece: p.id, offset: i.at, reveal: false)
        }

        /// Selections grow to whole words.
        func textView(_ v: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            guard !own, new.length > 0 else { return new }
            let hit = items.filter { NSIntersectionRange($0.range, new).length > 0 }
            guard let a = hit.first, let b = hit.last else { return items.isEmpty ? new : NSRange(location: new.location, length: 0) }
            return NSUnionRange(a.range, b.range)
        }
        func textViewDidChangeSelection(_ n: Notification) {
            guard !own, let v = view, let p = piece, let editor else { return }
            let r = v.selectedRange()
            guard r.length > 0 else { if editor.selection?.piece == p.id { editor.selection = nil }; return }
            let hit = items.filter { NSIntersectionRange($0.range, r).length > 0 }, t = hit.compactMap(\.token)
            if let a = t.first, let b = t.last { editor.selection = WordSelection(piece: p.id, tokens: a..<b + 1) }
            else if let q = hit.first?.pause { editor.selection = WordSelection(piece: p.id, pause: q) }
        }
    }
}
