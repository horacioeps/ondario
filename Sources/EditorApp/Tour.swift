import AppKit
import AVFoundation
import EditorCore

/// ONDALIA_TOUR=<folder> opens the app, uses it by itself, checks what happens, saves pictures and quits.
/// The window is never shown, and there is no sound and no Dock icon, so it doesn't disturb whoever is working.
/// It makes the README screenshots and is the test of everything that needs a window.
@MainActor enum Tour {
    static let folder = ProcessInfo.processInfo.environment["ONDALIA_TOUR"]

    static func run(_ editor: Editor, _ handle: TimelineHandle) async {
        guard let path = folder else { return }
        setlinebuf(stdout)
        editor.mute()
        window?.setContentSize(NSSize(width: 1280, height: 748))
        let dir = URL(fileURLWithPath: path)
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  " : "FAIL  ", what); if !ok { failures += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) async { await wait(0.8); check(picture(dir.appendingPathComponent(name + ".png")), "picture \(name)") }

        for _ in 0..<40 where editor.project == nil || editor.waveforms.count < editor.project!.pieces.count { await wait(0.25) }
        guard let p = editor.project else { print("FAIL   no project"); exit(1) }
        check(editor.waveforms.count == p.pieces.count, "a waveform for every piece")
        editor.seek(0); editor.play(); await wait(3); editor.pause()
        print("  memory while playing: \(memory()) MB")
        editor.seek(0); await shot("whole")

        let second = p.placed[min(2, p.placed.count - 1)]
        editor.seek(piece: second.id, offset: 1)
        for _ in 0..<5 where (handle.view?.scale ?? 0) < 32 { handle.view?.zoom(1.6) }
        check(handle.zoomed, "zoom")
        let from = editor.transport.time
        editor.play(); await wait(2); editor.pause()
        let moved = editor.transport.time - from
        check(moved > 1.2 && moved < 2.6, String(format: "playback advances (%.2f s in 2 s)", moved))
        await shot("zoomed")

        let last = p.placed.last!, words = editor.transport.time - second.start
        editor.toggle(p.pieces[0].id)
        check(editor.project!.placed.count == p.placed.count - 1, "leave a piece out")
        check(abs(editor.transport.time - editor.project!.placed.first { $0.id == second.id }!.start - words) < 0.01, "the playhead stays on the same words")
        await shot("left-out")
        editor.undo(); check(editor.project!.pieces == p.pieces, "undo")
        editor.redo(); editor.undo()
        editor.rename(speaker: p.speakers[0], to: "Someone"); check(editor.project!.speakers.contains("Someone"), "rename a speaker"); editor.undo()

        await editing(editor, p, check, wait, shot, dir)
        await tabs(editor, p, check, wait, shot)
        await recording(editor, p, check, wait, shot)
        await extras(editor, p, check, wait, shot, dir)

        editor.seek(last.end - 0.6); editor.play(); await wait(1.6)
        check(!editor.transport.playing, "stops by itself at the end")

        await wait(0.6)
        check((try? Library.load(editor.file!))?.pieces == editor.project!.pieces, "saved by itself")
        var other = editor.project!; other.pieces[1].included = false
        try? Library.save(other, to: editor.file!); await wait(2.6)
        check(editor.project!.pieces[1].included == false, "a change made by another program appears")
        editor.undo(); await wait(0.6)
        print("  memory at the end, pictures included: \(memory()) MB")
        print(failures == 0 ? "Tour passed" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    static func texts(_ v: NSView?) -> [WordsView] { (v.map { [$0] } ?? []).flatMap { v in (v as? WordsView).map { [$0] } ?? v.subviews.flatMap { texts($0) } } }

    /// Recording, with a sound made here in place of the microphone: phrases of 1 s with 0.5 s of silence.
    private static func recording(_ editor: Editor, _ p: Project, _ check: (Bool, String) -> Void, _ wait: (Double) async -> Void, _ shot: (String) async -> Void) async {
        let m = editor.recorder, file = editor.file!
        m.fake = { sink in
            let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 960)!
            b.frameLength = 960
            var n = 0; let began = Date()
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
                while Double(n) * 0.02 < Date().timeIntervalSince(began) {
                    let voice = (Double(n) * 0.02).truncatingRemainder(dividingBy: 1.5) < 1
                    for i in 0..<960 { b.floatChannelData![0][i] = voice ? 0.3 * sinf(Float(n * 960 + i) * 0.05) * (0.5 + 0.5 * sinf(Float(n) * 0.7)) : 0 }
                    sink.feed(b); n += 1
                }
            }
        }
        editor.newRecording(); await wait(5.2)
        check(editor.tab == .record && m.state == .recording && m.liveSeconds > 4.5, String(format: "records at once (%.1f s in 5.2 s)", m.liveSeconds))
        await shot("recording")
        let before = m.now
        m.back(); check(m.head < before - 0.5 && m.head > before - 3.5, String(format: "← goes back a phrase, from %.1f to %.1f s", before, m.head))
        let first = m.head; m.back(); check(m.head < first - 0.5, String(format: "and another, to %.1f s", m.head))
        let at = m.head
        await wait(1); check(m.state == .leadIn, "plays what comes before")
        await wait(3); check(m.state == .recording, "and records again by itself")
        m.toggle(); let again = m.recording.duration
        check(m.state == .still && abs(m.head - again) < 0.01 && again > at + 1, String(format: "it replaces what followed (%.1f s)", again))
        m.undo(); check(m.recording.duration >= before - 0.1, "undo brings it back"); m.redo()
        m.select(1, 2); editor.prefs.leadIn = 0; m.record(); await wait(1.6); m.pause()
        check(abs(m.recording.duration - (again - 1 + m.recording.takes[1].length)) < 0.05 && m.recording.takes.count >= 3 && m.head == m.recording.duration, "a selected part is replaced and the rest stays")
        await shot("recorded")
        m.listen(); await wait(0.8); check(m.state == .listening && m.now > 0.2, "listening"); m.pause()
        let left = RecordModel(library: editor.library)
        check(left.recording.takes == m.recording.takes && !left.kept.isEmpty, "an unfinished recording is still there after closing")
        let length = m.recording.duration, count = editor.entries.count
        m.name = "Tour recording"; m.finish(newEpisode: true); for _ in 0..<40 where m.saving { await wait(0.1) }
        check(editor.entries.count == count + 1 && editor.project?.name == "Tour recording" && abs((editor.project?.duration ?? 0) - length) < 0.05 && editor.tab == .edit, "it becomes an episode")
        check(m.isEmpty, "and leaves nothing pending")
        if let e = editor.entries.first(where: { $0.url == editor.file }), editor.file != file {
            editor.open(file); try? FileManager.default.removeItem(at: e.url); editor.refresh()
        }
        for _ in 0..<40 where editor.waveforms.count < p.pieces.count { await wait(0.1) }
        m.record(); await wait(1); m.finish(newEpisode: false); for _ in 0..<40 where m.saving { await wait(0.1) }
        check(editor.project!.pieces.count == p.pieces.count + 1 && editor.project!.pieces.contains { $0.speaker == "Me" }, "or a piece of the open one"); editor.undo()
        check(editor.project!.pieces == p.pieces, "which can be undone")
        editor.prefs = Preferences()
    }

    /// Help cards, the state of the episode, links, Claude Code, the notice of a new version and the log.
    private static func extras(_ editor: Editor, _ p: Project, _ check: (Bool, String) -> Void, _ wait: (Double) async -> Void, _ shot: (String) async -> Void, _ dir: URL) async {
        let cards = Explainer.shared, ids = Set(ManualBook.shared.sections.map(\.id)), me = editor.entries.first { $0.url == editor.file }!
        editor.tab = .document; await wait(0.4); editor.tab = .edit; await wait(0.4)
        check(cards.topics.count > 12 && cards.topics.isSubset(of: ids), "\(cards.topics.count) buttons are explained in the manual \(cards.topics.subtracting(ids))")
        check(Tab.allCases.allSatisfy { ids.contains($0.topic) } && ManualBook.shared.sections.allSatisfy { !$0.summary.isEmpty }, "every tab has its section, and every section a summary")
        check(NewsView.links.count > 5 && Set(NewsView.links).isSubset(of: ids), "the news lead to the manual \(Set(NewsView.links).subtracting(ids))")
        if let c = cards.center(of: "pauses") {
            editor.prefs.cardDelay = 1; cards.testMouse = c; await wait(0.7); check(cards.shown == nil, "no card at once")
            await wait(1); check(cards.shown == "pauses", "a card after a moment")
            if let v = cards.card, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("card.png")) }
            cards.openManual(); check(editor.tab == .manual && editor.manualAt == "pauses" && cards.shown == nil, "a click on it opens the manual there")
            editor.prefs.cards = false; cards.testMouse = CGPoint(x: c.x + 5, y: c.y); await wait(1.6); check(cards.shown == nil, "and they can be turned off")
        } else { check(false, "the Pauses button is explained") }
        cards.testMouse = nil; editor.manualAt = nil; editor.tab = .edit; editor.prefs = Preferences()

        // The export of the earlier test had a deleted word, so the episode is being edited again.
        check(editor.facts(of: me)?.stage == p.stage && p.stage != .exported, "state: \(p.stage.rawValue)")
        let out = dir.appendingPathComponent("state.wav")
        editor.export(to: out, reveal: false); for _ in 0..<240 where editor.exporting != nil { await wait(0.1) }
        try? FileManager.default.removeItem(at: out)
        check(editor.facts(of: me)?.stage == .exported, "exported")
        editor.toggle(p.pieces[0].id); check(editor.facts(of: me)?.stage != .exported, "after a change, no longer"); editor.undo()
        check(editor.facts(of: me)?.stage == .exported, "undone, exported again")
        editor.prefs.links = true; editor.setLink("file:///etc/hosts", of: me); check(editor.project?.link == nil && editor.message != nil, "a file is not a link"); editor.message = nil
        editor.setLink(" obsidian://open?vault=Notes&file=River ", of: me); check(editor.facts(of: me)?.link == "obsidian://open?vault=Notes&file=River", "link to a note")
        editor.updated = true; await shot("extras"); editor.updated = false
        editor.setLink(nil, of: me); check(editor.project?.link == nil, "without a link"); editor.prefs = Preferences()
        editor.prefs.keys = false; await shot("no-keys"); editor.prefs = Preferences()

        let link = ClaudeCode.link(for: editor.file!, p), q = link.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        check(link?.scheme == "claude-cli" && q?.last?.value == ClaudeCode.prompt(for: editor.file!, p) && q?.first?.value == editor.library.folder.path && q!.last!.value!.count < 4000, "Claude Code gets the whole explanation")
        func stamp(_ n: Int) -> UpdateWatcher.Stamp { .init(inode: n, size: 1, modified: .distantPast) }
        var w = UpdateWatcher(stamp(1))
        check(!w.isNew(stamp(1)) && !w.isNew(nil) && !w.isNew(stamp(2)) && w.isNew(stamp(2)), "a new version is noticed once it is whole")
        check(!editor.updated, "and not when there is none")
        Log.flush(); let log = (try? String(contentsOf: Log.file, encoding: .utf8)) ?? ""
        check(["started", "opened “", "exported “", "recorded "].allSatisfy(log.contains) && log.split(separator: "\n").allSatisfy { $0.hasPrefix("20") }, "the log has what was done")
        check(!p.pieces.compactMap { $0.transcript?.text }.contains { $0.count > 30 && log.contains($0.prefix(30)) }, "and nothing of what is said")
    }

    /// The other tabs, and that each setting does something.
    private static func tabs(_ editor: Editor, _ p: Project, _ check: (Bool, String) -> Void, _ wait: (Double) async -> Void, _ shot: (String) async -> Void) async {
        editor.seek(0)
        if let pl = p.placed.prefix(3).first(where: { Tokens.of($0.piece).count > 6 }) {
            editor.tab = .document; await wait(0.8)
            let page = texts(window?.contentView).first { $0.words?.piece?.id == pl.id && $0.words?.style.size == editor.prefs.documentSize }
            check(page != nil, "the document has large text")
            if let page, let words = page.words {
                check(abs(page.frame.height - page.height(for: page.frame.width)) < 2, "and it fits")
                let two = words.items.filter { $0.token != nil }[2...3]
                page.setSelectedRange(NSUnionRange(two.first!.range, two.last!.range))
                editor.deleteSelection(); await wait(0.4)
                check(editor.project!.duration < p.duration - 0.05, "deleting in the document cuts the audio")
                await shot("document")
                editor.prefs.documentEdits = false; await wait(0.4)
                check(!words.items.contains { $0.gone || $0.pause != nil }, "without edits, only what is heard")
                let all = Tokens.of(pl.piece)
                check(editor.cleanText.hasPrefix("\(p.placed[0].piece.speaker):") && !editor.cleanText.contains("\(all[1].text) \(all[2].text) \(all[3].text) \(all[4].text)"), "the copied text has no deleted words")
                editor.prefs.documentEdits = true
                editor.undo(); check(editor.project!.pieces == p.pieces, "undone")
                let size = editor.prefs.documentSize; editor.zoomText(1); await wait(0.3); check(abs(words.style.size - size * 1.1) < 0.01, "larger text"); editor.zoomText(0)
            }
        }
        editor.tab = .settings; await shot("settings")
        let few = editor.silences.values.map(\.count).reduce(0, +)
        editor.prefs.pauseMinimum = 0.4; check(editor.silences.values.map(\.count).reduce(0, +) >= few, "shorter pauses are found")
        editor.change { $0.gap = 2 }; check(abs(editor.project!.duration - p.duration - (2 - p.gap) * Double(p.placed.count - 1)) < 0.01, "silence between pieces"); editor.undo()
        editor.prefs.speed = 2; editor.seek(0); editor.play(); await wait(2); editor.pause()
        check(editor.transport.time > 2.8, String(format: "double speed (%.1f s in 2 s)", editor.transport.time))
        check(editor.sound.gains.count == Set(p.pieces.map(\.file)).count, "every recording has its volume")
        editor.prefs.levels = false; check(editor.sound.gains.isEmpty, "and it can be turned off")
        editor.prefs = Preferences()
        editor.tab = .news; await shot("news")
        let book = ManualBook.shared
        check(book.chapters.count > 5 && book.broken.isEmpty && Set(book.sections.map(\.id)).count == book.sections.count, "the manual has \(book.sections.count) sections and every link works \(book.broken)")
        check(book.search("pauses toolbar").contains { $0.id == "pauses" } && book.search("xyzzy").isEmpty, "search in the manual")
        editor.manualAt = "deleting-words"; editor.tab = .manual; await shot("manual"); editor.manualAt = nil
        for _ in 0..<20 { editor.zoomText(1) }; check(editor.prefs.scale == 2, "text at most 200 %")
        for t in [Tab.edit, .record, .document] { editor.tab = t; await shot("largest-\(t.rawValue.lowercased())") }
        for _ in 0..<5 { editor.zoomText(-1) }
        for t in Tab.allCases where t != .news { editor.tab = t; await shot("large-\(t.rawValue.lowercased())") }
        for _ in 0..<20 { editor.zoomText(-1) }; check(editor.prefs.scale == 0.8, "and at least 80 %"); editor.tab = .edit; await shot("small")
        editor.prefs = Preferences()
        check(Build.date != nil, Build.label)
        editor.tab = .edit; await wait(0.5)
    }

    /// Uses the text itself, with the same clicks and keys as a person.
    private static func editing(_ editor: Editor, _ p: Project, _ check: (Bool, String) -> Void, _ wait: (Double) async -> Void,
                                _ shot: (String) async -> Void, _ dir: URL) async {
        // The answer with the most to edit among the first pieces, so that it is on screen.
        guard let id = p.placed.prefix(5).filter({ Tokens.of($0.piece).count > 3 }).max(by: { Tokens.of($0.piece).count < Tokens.of($1.piece).count })?.id else {
            print("  --   no times in the text: editing not tried"); return
        }
        editor.show(id); await wait(1)
        guard let text = texts(window?.contentView).first(where: { $0.words?.piece?.id == id }), let words = text.words else { check(false, "the text of the piece is on screen"); return }
        let items = words.items.filter { $0.token != nil }, k = items.count / 3
        // From the middle of one word to the middle of the next.
        let from = items[k].range.location + 1
        text.setSelectedRange(NSRange(location: from, length: items[k + 1].range.location + 1 - from))
        check(editor.selection?.tokens.count == 2, "a selection grows to whole words")
        let before = editor.project!.duration
        func press(_ code: UInt16) { text.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!) }
        press(51); await wait(0.5)
        let after = editor.project!.duration
        check(after < before - 0.1, String(format: "the delete key cuts the audio (%.2f s)", before - after))
        check(words.items.filter { $0.token != nil && $0.gone }.count == 2, "both words are struck through")
        check(text.frame.height > 10 && abs(text.frame.height - text.height(for: text.frame.width)) < 2, "the text fits its row")
        editor.pauseMinimum = 1; editor.pauseTarget = 0.5; await wait(0.3)
        let todo = editor.pausesToShorten
        if todo.count > 0 {
            editor.shortenPauses(); await wait(0.5)
            check(abs(after - editor.project!.duration - todo.seconds) < 0.01, String(format: "%d pauses shortened, %.1f s", todo.count, todo.seconds))
        }
        editor.seek(piece: id, offset: items[k + 4 < items.count ? k + 4 : k].at, reveal: false)
        words.clicked(at: words.items.first { $0.token == items[k].token }!.range.location + 1)  // the labels of the pauses have moved it
        check(editor.canRestore && editor.selection?.tokens.count == 2, "a click on struck words selects them all")
        await shot("edited")
        let marked = editor.transport.time
        editor.hear(original: false); await wait(4.2)
        check(!editor.transport.playing && editor.transport.time > marked, "hearing the edit stops by itself")
        editor.hear(original: true); await wait(0.6); check(editor.hearingOriginal, "hearing the original"); editor.playPause()
        check(!editor.hearingOriginal, "and the space bar stops it")

        let out = dir.appendingPathComponent("episode.wav")
        editor.export(to: out, reveal: false)
        let began = Date()
        for _ in 0..<240 where editor.exporting != nil { await wait(0.25) }
        let f = try? AVAudioFile(forReading: out), seconds = f.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
        check(abs(seconds - editor.project!.duration) < 0.01, String(format: "exported %.2f s in %.1f s", seconds, Date().timeIntervalSince(began)))
        let level = (try? Loudness.measure(out)) ?? 0
        check(abs(level - editor.prefs.loudness) < 1, String(format: "the export is at %.1f LUFS", level))
        try? FileManager.default.removeItem(at: out)
        editor.message = nil
        editor.export(to: p.pieces[0].url, reveal: false)
        check(editor.message != nil && editor.exporting == nil, "never exports over a recording"); editor.message = nil

        editor.restoreSelection(); editor.restorePauses()
        check(editor.project!.pieces == p.pieces, "restoring leaves everything as it was")
        let short = p.pieces.min { $0.duration < $1.duration }!, language = MacSpeech.language(of: p.pieces.compactMap { $0.transcript?.text })
        if await MacSpeech.ready(language: language) {
            editor.edit(short.id) { $0.transcript = nil }
            editor.transcribe([short], here: true); for _ in 0..<80 where !editor.transcribing.isEmpty { await wait(0.25) }
            check((editor.piece(short.id)?.transcript?.words.count ?? 0) > 3 && editor.message == nil, "transcribed on this Mac (\(editor.message ?? "no message")): \(editor.piece(short.id)?.transcript?.text.prefix(50) ?? "")")
            while editor.canUndo, editor.project!.pieces != p.pieces { editor.undo() }
        }
        let order = p.pieces.map(\.id)
        editor.move(order[0], before: order[2]); check(editor.project!.pieces.map(\.id).prefix(2) == [order[1], order[0]], "move a piece"); editor.undo()
        editor.seek(piece: id, offset: items[k].at); editor.split()
        check(editor.project!.pieces.count == p.pieces.count + 1 && abs(editor.project!.duration - p.duration) < 0.001, "split without changing the length")
        editor.insert([p.pieces[0].url], before: editor.selected); for _ in 0..<20 where editor.busy != nil { await wait(0.2) }
        check(editor.project!.pieces.count == p.pieces.count + 2, "add a recording in the middle")
        editor.undo(); editor.undo()
        editor.selection = WordSelection(piece: id, tokens: k..<k + 2); editor.keepOnlySelection()
        check((editor.piece(id)?.length ?? 99) < 4, "keep only the selected words"); editor.undo(); editor.selection = nil
        check(editor.project!.pieces == p.pieces, "all of it can be undone")
        await wait(0.6)
    }

    static var window: NSWindow? { NSApp.windows.first { $0.styleMask.contains(.titled) } }

    /// The same figure as the Memory column of Activity Monitor.
    static func memory() -> Int {
        var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Int(info.phys_footprint) / 1_048_576
    }

    /// The window draws itself into a picture, so it needs neither the screen nor its recording permission.
    static func picture(_ file: URL) -> Bool {
        autoreleasepool {
            guard let v = window?.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
            v.cacheDisplay(in: v.bounds, to: rep)
            return (try? rep.representation(using: .png, properties: [:])?.write(to: file)) != nil
        }
    }
}
