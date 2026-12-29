import AppKit
import SwiftUI

// A CARD THAT EXPLAINS A BUTTON. Leave the mouse still on it for a few seconds and a card says what it is, with the first
// paragraph of its section of the manual; a click on the card opens the manual there. The yellow tag of macOS comes out
// first and makes way for it. The card goes away when the mouse leaves, and on any click, key or turn of the wheel.

extension View {
    /// `topic`: the section of the manual that explains this.
    func explains(_ topic: String) -> some View { background(ExplainedArea(topic: topic)) }
}

/// Marks where the button is. The smallest area under the mouse is the one explained.
private struct ExplainedArea: NSViewRepresentable {
    let topic: String
    func makeNSView(context: Context) -> Area { let v = Area(); v.topic = topic; return v }
    func updateNSView(_ v: Area, context: Context) { v.topic = topic }

    final class Area: NSView {
        var topic = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { Explainer.shared.areas.add(self) } else { Explainer.shared.areas.remove(self) }
        }
        /// On the screen, without the part scrolled out of sight.
        var place: CGRect? {
            guard let window, window.isVisible || Tour.folder != nil, !isHiddenOrHasHiddenAncestor else { return nil }
            let seen = visibleRect.intersection(bounds)
            return seen.isEmpty ? nil : window.convertToScreen(convert(seen, to: nil))
        }
    }
}

@MainActor final class Explainer {
    static let shared = Explainer()
    weak var editor: Editor?
    fileprivate let areas = NSHashTable<ExplainedArea.Area>.weakObjects()
    private var panel: NSPanel?
    private(set) var shown: String?
    private var at = CGPoint(x: -1, y: -1), since = 0.0, spent = true, around = CGRect.zero, lastInside = 0.0
    /// The button just clicked: nothing more about it until the mouse leaves.
    private var done: CGRect?
    /// The tests put the mouse where they want.
    var testMouse: CGPoint?
    private var mouse: CGPoint { testMouse ?? NSEvent.mouseLocation }

    func start(_ e: Editor) {
        guard editor == nil else { return }
        editor = e
        let t = Timer(timeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { Explainer.shared.tick() } }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { e in
            MainActor.assumeIsolated { Explainer.shared.passes(e) } ? e : nil
        }
    }
    private func passes(_ e: NSEvent) -> Bool {
        if e.type == .leftMouseDown, let panel, shown != nil, e.window === panel { openManual(); return false }
        spent = true
        if e.type != .scrollWheel, e.type != .keyDown { done = area(at: mouse)?.place }
        hide()
        return true
    }
    /// A click on the card.
    func openManual() {
        guard let topic = shown else { return }
        spent = true; hide()
        editor?.openManual(topic)
    }

    func tick() {
        guard let editor, NSApp.isActive || testMouse != nil else { hide(); return }
        let now = ProcessInfo.processInfo.systemUptime, p = mouse
        if shown != nil {
            if around.insetBy(dx: -4, dy: -4).contains(p) || panel?.frame.insetBy(dx: -4, dy: -4).contains(p) == true { lastInside = now }
            if now - lastInside > 0.5 { hide() }  // time to go from the button to the card
            return
        }
        if hypot(p.x - at.x, p.y - at.y) > 2 { at = p; since = now; spent = false; return }
        if let d = done, !d.contains(p) { done = nil }
        guard editor.prefs.cards, !spent, done == nil, now - since >= editor.prefs.cardDelay, NSEvent.pressedMouseButtons == 0 || testMouse != nil else { return }
        spent = true
        guard let a = area(at: p), let s = ManualBook.shared.sections.first(where: { $0.id == a.topic }) else { return }
        show(s, by: a, mouse: p); lastInside = now
    }

    /// The smallest one under the mouse, unless another window covers it.
    private func area(at p: CGPoint) -> (topic: String, place: CGRect, window: NSWindow)? {
        let front = testMouse == nil ? NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) : nil
        return areas.allObjects.compactMap { a -> (topic: String, place: CGRect, window: NSWindow)? in
            guard let w = a.window, front == nil || w.windowNumber == front, w.attachedSheet == nil, let f = a.place, f.contains(p) else { return nil }
            return (a.topic, f, w)
        }.min { $0.place.width * $0.place.height < $1.place.width * $1.place.height }
    }
    /// For the tests: the center of the button with this topic, and the topics there are.
    func center(of topic: String) -> CGPoint? { areas.allObjects.first { $0.topic == topic && $0.place != nil }?.place.map { CGPoint(x: $0.midX, y: $0.midY) } }
    var topics: Set<String> { Set(areas.allObjects.map(\.topic)) }
    var card: NSView? { panel?.contentView }

    private func hide() { guard shown != nil else { return }; shown = nil; panel?.orderOut(nil) }

    private func show(_ s: ManualBook.Section, by a: (topic: String, place: CGRect, window: NSWindow), mouse p: CGPoint) {
        let panel = panel ?? Self.makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: Card(title: s.title, text: s.summary).textScale(editor?.prefs.scale ?? 1))
        panel.contentView = host
        panel.appearance = a.window.effectiveAppearance
        let size = host.fittingSize, screen = (a.window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        // Under the button, or over it if there is no room; next to the mouse when the button is a tall area.
        let tall = a.place.height > 60, top = tall ? p.y - 14 : a.place.minY - 6, bottom = tall ? p.y + 14 : a.place.maxY + 6
        let x = max(screen.minX + 6, min(p.x - 24, screen.maxX - size.width - 6))
        let y = top - size.height >= screen.minY + 6 ? top - size.height : min(bottom, screen.maxY - size.height - 6)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        // The yellow tag says less and would be on top.
        for w in NSApp.windows where w.isVisible && String(describing: type(of: w)).contains("ToolTip") { w.orderOut(nil) }
        if Tour.folder == nil { panel.orderFrontRegardless() }
        shown = s.id; around = a.place
    }
    private static func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        return p
    }

    private struct Card: View {
        let title: String, text: String
        @Environment(\.textScale) private var scale
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).sized(13, .semibold)
                Text((try? AttributedString(markdown: text)) ?? AttributedString(text)).sized(12.5).lineSpacing(2)
                Text("Read more in the manual ›").sized(12, .medium).foregroundStyle(Color.accentColor)
            }
            .fixedSize(horizontal: false, vertical: true).frame(width: 300 * scale, alignment: .leading).padding(12)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.15)))
        }
    }
}
