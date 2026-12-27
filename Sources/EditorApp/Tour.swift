import AppKit
import AVFoundation
import EditorCore

/// ONDARIO_TOUR=<folder> opens the app, uses it by itself, checks what happens, saves pictures and quits.
/// The window is never shown, and there is no sound and no Dock icon, so it doesn't disturb whoever is working.
/// It makes the README screenshots and is the test of everything that needs a window.
@MainActor enum Tour {
    static let folder = ProcessInfo.processInfo.environment["ONDARIO_TOUR"]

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

    /// Uses the text itself, with the same clicks and keys as a person.
    private static func editing(_ editor: Editor, _ p: Project, _ check: (Bool, String) -> Void, _ wait: (Double) async -> Void,
                                _ shot: (String) async -> Void, _ dir: URL) async {
        // The answer with the most to edit among the first pieces, so that it is on screen.
        guard let id = p.placed.prefix(5).filter({ Tokens.of($0.piece).count > 3 }).max(by: { Tokens.of($0.piece).count < Tokens.of($1.piece).count })?.id else {
            print("  --   no times in the text: editing not tried"); return
        }
        func texts(_ v: NSView?) -> [WordsView] { (v.map { [$0] } ?? []).flatMap { v in (v as? WordsView).map { [$0] } ?? v.subviews.flatMap { texts($0) } } }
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
