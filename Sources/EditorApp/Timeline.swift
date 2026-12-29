import AppKit
import EditorCore
import SwiftUI

enum Palette {
    static let speakers: [NSColor] = [.systemTeal, .systemOrange, .systemPurple, .systemGreen, .systemPink, .systemYellow, .systemBlue, .systemRed]
    static func color(_ speaker: String, in p: Project) -> NSColor { speakers[(p.speakers.firstIndex(of: speaker) ?? 0) % speakers.count] }
}

/// Draws only what is visible, so an hour and a half costs the same memory as a minute.
final class TimelineView: NSView {
    weak var editor: Editor?
    var project: Project?, selected: UUID?
    var waveforms: [String: Waveform] = [:] {
        // Quiet recordings are drawn taller, all by the same amount, so loud and soft pieces can still be compared.
        didSet { gain = min(8, 0.95 / max(0.05, waveforms.values.map(\.loud).max() ?? 1)) }
    }
    private var gain = 1.0
    var offset = 0.0            // seconds at the left edge
    var scale: Double?          // points per second; nil = the whole episode fits
    var onScale: ((Bool) -> Void)?
    private let playhead = CALayer()
    private var time = 0.0

    /// The size of its text.
    var text: CGFloat = 1 { didSet { if text != oldValue { needsLayout = true; needsDisplay = true } } }
    private var header: CGFloat { (104 * text).rounded() }
    private var ruler: CGFloat { (22 * text).rounded() }
    private var overview: CGFloat { max(26, (19 * text).rounded()) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        playhead.backgroundColor = NSColor.systemRed.cgColor
        playhead.zPosition = 10
        playhead.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "frame": NSNull()]
        layer?.addSublayer(playhead)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Timeline")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var width: Double { max(1, Double(bounds.width - header) - 12) }
    private var total: Double { max(1, project?.duration ?? 1) }
    private var fit: Double { width / total }
    private var pps: Double { max(fit, scale ?? fit) }
    private func x(_ t: Double) -> CGFloat { header + CGFloat((t - offset) * pps) }
    private func clampOffset() { offset = min(max(0, offset), max(0, total - width / pps)) }

    func show(time t: Double, playing: Bool) {
        // A jump made from the text: the timeline goes to that place too.
        if !playing, t != time, scale != nil, x(t) > bounds.width || x(t) < header { offset = t - 0.3 * width / pps; clampOffset(); needsDisplay = true }
        time = t
        if playing, scale != nil, x(t) > bounds.width - 30 || x(t) < header { offset = t - 0.05 * width / pps; clampOffset(); needsDisplay = true }
        placePlayhead()
    }
    private func placePlayhead() {
        let px = x(time)
        playhead.isHidden = px < header - 1 || px > bounds.width
        // The layer's origin follows the view, which is flipped.
        playhead.frame = CGRect(x: px, y: 0, width: 1.5, height: max(0, bounds.height - overview))
    }
    override func layout() { super.layout(); clampOffset(); needsDisplay = true; placePlayhead() }

    func zoom(_ factor: Double, around t: Double? = nil) {
        let center = t ?? (x(time) >= header && x(time) <= bounds.width ? time : offset + width / pps / 2)
        let at = Double(x(center) - header)
        let new = min(400, pps * factor)
        scale = new <= fit * 1.001 ? nil : new
        offset = center - at / pps
        clampOffset(); needsDisplay = true; placePlayhead(); onScale?(scale != nil)
    }
    func zoomToFit() { scale = nil; offset = 0; needsDisplay = true; placePlayhead(); onScale?(false) }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            let p = convert(e.locationInWindow, from: nil)
            zoom(exp(Double(e.scrollingDeltaY) * 0.01), around: offset + Double(p.x - header) / pps); return
        }
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        offset -= Double(d) * (e.hasPreciseScrollingDeltas ? 1 : 10) / pps
        clampOffset(); needsDisplay = true; placePlayhead()
    }
    override func magnify(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        zoom(1 + Double(e.magnification), around: offset + Double(p.x - header) / pps)
    }

    override func mouseDown(with e: NSEvent) { track(e, first: true) }
    override func mouseDragged(with e: NSEvent) { track(e, first: false) }
    private func track(_ e: NSEvent, first: Bool) {
        guard project != nil else { return }
        let p = convert(e.locationInWindow, from: nil)
        if p.y > bounds.height - overview {
            let t = Double((p.x - header) / CGFloat(width)) * total
            offset = t - width / pps / 2; clampOffset(); needsDisplay = true
            if first { editor?.seek(t) }
            placePlayhead(); return
        }
        guard p.x >= header else { return }
        let t = offset + Double(p.x - header) / pps
        editor?.seek(t)
        if first, p.y > ruler { 
            if let id = editor?.place(at: t).flatMap({ t <= $0.end ? $0.id : nil }) { editor?.show(id) } else { editor?.selected = nil }
        }
    }

    // MARK: Drawing

    private var small: [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: 10 * text), .foregroundColor: NSColor.secondaryLabelColor] }
    private var title: [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: 10.5 * text, weight: .semibold), .foregroundColor: NSColor.labelColor] }
    private var words: [NSAttributedString.Key: Any] {
        let s = NSMutableParagraphStyle(); s.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: 11 * text), .foregroundColor: NSColor.labelColor, .paragraphStyle: s]
    }

    override func draw(_ dirty: NSRect) {
        NSColor.textBackgroundColor.setFill(); bounds.fill()
        guard let p = project, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let speakers = p.speakers
        let area = bounds.height - ruler - overview
        let lane = max(40, area / CGFloat(max(1, speakers.count)))

        for (i, s) in speakers.enumerated() {
            let y = ruler + CGFloat(i) * lane
            if i % 2 == 1 { NSColor.quaternaryLabelColor.withAlphaComponent(0.05).setFill(); NSRect(x: 0, y: y, width: bounds.width, height: lane).fill() }
            NSColor.separatorColor.setFill(); NSRect(x: 0, y: y, width: bounds.width, height: 0.5).fill()
            Palette.color(s, in: p).setFill()
            NSBezierPath(ovalIn: NSRect(x: 10, y: y + lane / 2 - 4, width: 8, height: 8)).fill()
            (s as NSString).draw(with: NSRect(x: 24, y: y + lane / 2 - 7 * text, width: header - 30, height: 16 * text),
                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: title)
        }

        ctx.saveGState()
        ctx.clip(to: CGRect(x: header, y: 0, width: bounds.width - header, height: bounds.height - overview))
        drawRuler()
        for pl in p.placed where x(pl.end) >= header && x(pl.start) <= bounds.width {
            let i = speakers.firstIndex(of: pl.piece.speaker) ?? 0
            let r = NSRect(x: x(pl.start), y: ruler + CGFloat(i) * lane + 4, width: max(2, CGFloat((pl.end - pl.start) * pps)), height: lane - 8)
            draw(pl, in: r, color: Palette.color(pl.piece.speaker, in: p), ctx)
        }
        ctx.restoreGState()
        drawOverview(p, speakers)
    }

    private func draw(_ pl: Project.Placed, in r: NSRect, color: NSColor, _ ctx: CGContext) {
        let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
        color.withAlphaComponent(0.16).setFill(); path.fill()
        ctx.saveGState(); path.addClip()
        let wave = waveforms[pl.piece.file]
        let textH: CGFloat = r.height > 90 ? min(48 * text, r.height * 0.4) : 0
        let body = NSRect(x: r.minX, y: r.minY + 16 * text, width: r.width, height: max(8, r.height - 16 * text - textH - 2))
        let from = max(r.minX, header), to = min(r.maxX, bounds.width)
        if let wave, to > from {
            color.withAlphaComponent(0.9).setFill()
            var bars: [CGRect] = []; bars.reserveCapacity(Int(to - from) / 2 + 2)
            // Bars sit on a grid of the piece, not of the screen, so they don't shimmer while scrolling.
            let kept = pl.piece.kept
            var run = 0, before = 0.0  // seconds of the piece already drawn in earlier runs
            var bx = r.minX + floor((from - r.minX) / 2) * 2
            while bx < to {
                let a = Double(bx - r.minX) / pps
                while run + 1 < kept.count, a >= before + kept[run].length { before += kept[run].length; run += 1 }
                let s = kept[run].start + a - before
                let h = max(1, CGFloat(min(1, wave.peak(from: s, to: min(kept[run].end, s + 2 / pps)) * gain)) * body.height)
                bars.append(CGRect(x: bx, y: body.midY - h / 2, width: 1.4, height: h)); bx += 2
            }
            ctx.fill(bars)
            // A thin line where something was taken out.
            if kept.count > 1 {
                NSColor.labelColor.withAlphaComponent(0.35).setFill()
                var t = 0.0
                for k in kept.dropLast() { t += k.length; NSRect(x: r.minX + CGFloat(t * pps) - 0.5, y: body.minY, width: 1, height: body.height).fill(using: .sourceOver) }
            }
        }
        if r.width > 34 * text {
            let label = "\(pl.piece.kind.isEmpty ? "" : pl.piece.kind.capitalized + " · ")\(pl.piece.fileName)"
            (label as NSString).draw(with: NSRect(x: max(r.minX, header) + 5, y: r.minY + 2, width: r.maxX - max(r.minX, header) - 8, height: 13 * text),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: title)
        }
        if textH > 0, r.width > 44, pl.piece.transcript != nil {
            let y = r.maxY - textH, lines = Self.lines(of: pl.piece)
            // Each sentence under its own sound when there is room; otherwise the whole text together.
            if lines.count < 2 || r.width / CGFloat(lines.count) < 110 * text {
                let left = max(r.minX, header), room = NSRect(x: left + 5, y: y, width: r.maxX - left - 10, height: textH - 2)
                var all = ""
                for l in lines where all.count < fits(room) { all += (all.isEmpty ? "" : " ") + l.text }
                write(all, room)
            } else {
                for s in lines {
                    let a = r.minX + CGFloat(s.start * pps), b = r.minX + CGFloat(max(s.end, s.start + 0.3) * pps)
                    if b < header || a > bounds.width || b - a < 40 { continue }
                    write(s.text, NSRect(x: a + 4, y: y, width: max(10, b - a - 6), height: textH - 2))
                }
            }
        }
        ctx.restoreGState()
        if selected == pl.id { NSColor.controlAccentColor.setStroke(); path.lineWidth = 2; path.stroke() }
    }
    private func fits(_ r: NSRect) -> Int { Int(r.width * r.height / (60 * text * text)) + 20 }
    private func write(_ s: String, _ r: NSRect) {
        // Laying out a ten minute answer to show three lines would be slow.
        (String(s.prefix(fits(r))) as NSString)
            .draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: words)
    }

    /// The sentences that are left after the cuts, with their time inside the piece. Kept until the piece changes.
    private static var known: [UUID: (Piece, [Timed])] = [:]
    private static func lines(of p: Piece) -> [Timed] {
        if let k = known[p.id], k.0 == p { return k.1 }
        let tokens = Tokens.of(p), segments = p.transcript?.segments ?? []
        var out: [Timed] = [], last = -1, s = 0
        for i in p.visible(tokens) where !p.isDeleted(tokens[i]) {
            let t = tokens[i]
            while s + 1 < segments.count, segments[s + 1].start <= t.middle { s += 1 }
            if s != last || out.isEmpty { out.append(Timed(text: t.text, start: p.heard(at: t.start), end: p.heard(at: t.end))); last = s }
            else { out[out.count - 1].text += " " + t.text; out[out.count - 1].end = p.heard(at: t.end) }
        }
        if tokens.isEmpty, let t = p.transcript?.text { out = [Timed(text: t, start: 0, end: p.length)] }
        if known.count > 500 { known = [:] }
        known[p.id] = (p, out)
        return out
    }

    private func drawRuler() {
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1200, 1800]
        let step = steps.first { $0 * pps >= 60 * text } ?? 3600
        var t = floor(offset / step) * step
        while x(t) < bounds.width, t <= total + step {
            NSColor.separatorColor.setFill(); NSRect(x: x(t), y: ruler - 6, width: 1, height: 6).fill()
            (clock(t) as NSString).draw(at: NSPoint(x: x(t) + 3, y: 4), withAttributes: small)
            t += step
        }
    }

    private func drawOverview(_ p: Project, _ speakers: [String]) {
        let y = bounds.height - overview
        NSColor.separatorColor.setFill(); NSRect(x: 0, y: y, width: bounds.width, height: 0.5).fill()
        ("Overview" as NSString).draw(at: NSPoint(x: 24, y: y + (overview - 12 * text) / 2), withAttributes: small)
        for pl in p.placed {
            Palette.color(pl.piece.speaker, in: p).withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: NSRect(x: header + CGFloat(pl.start * fit), y: y + 8, width: max(1.5, CGFloat((pl.end - pl.start) * fit) - 1), height: 10), xRadius: 2, yRadius: 2).fill()
        }
        guard scale != nil else { return }
        let r = NSRect(x: header + CGFloat(offset * fit), y: y + 4, width: max(6, CGFloat(width / pps * fit)), height: 18)
        NSColor.labelColor.withAlphaComponent(0.12).setFill(); let b = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3); b.fill()
        NSColor.secondaryLabelColor.setStroke(); b.stroke()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

/// Lets the zoom buttons reach the view.
@MainActor final class TimelineHandle: ObservableObject { weak var view: TimelineView?; @Published var zoomed = false }

struct Timeline: NSViewRepresentable {
    @ObservedObject var editor: Editor
    @ObservedObject var transport: Transport
    let handle: TimelineHandle

    func makeNSView(context: Context) -> TimelineView {
        let v = TimelineView(); v.editor = editor; handle.view = v
        v.onScale = { [weak handle] z in if handle?.zoomed != z { handle?.zoomed = z } }
        return v
    }
    func updateNSView(_ v: TimelineView, context: Context) {
        let sameProject = context.coordinator.file == editor.file
        if !sameProject { context.coordinator.file = editor.file; v.scale = nil; v.offset = 0 }
        // Drawing again is only for changes on screen; the playhead is a layer that moves by itself.
        if !sameProject || v.project != editor.project || v.waveforms.count != editor.waveforms.count || v.selected != editor.selected {
            v.project = editor.project; v.waveforms = editor.waveforms; v.selected = editor.selected
            v.needsLayout = true; v.needsDisplay = true
        }
        v.text = editor.prefs.scale
        v.show(time: transport.time, playing: transport.playing)
    }
    final class Coordinator { var file: URL? }
    func makeCoordinator() -> Coordinator { Coordinator() }
}
