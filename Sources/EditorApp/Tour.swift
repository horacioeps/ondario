import AppKit
import EditorCore

/// ONDARIO_TOUR=<folder> opens the app, uses it by itself, checks what happens, saves pictures and quits.
/// The window is never shown, and there is no sound and no Dock icon, so it doesn't disturb whoever is working.
/// It makes the README screenshots and is the test of everything that needs a window.
@MainActor enum Tour {
    static let folder = ProcessInfo.processInfo.environment["ONDARIO_TOUR"]

    static func run(_ editor: Editor, _ handle: TimelineHandle) async {
        guard let path = folder else { return }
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
