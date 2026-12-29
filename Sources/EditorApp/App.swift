import EditorCore
import SwiftUI

@main struct EditorApp: App {
    @StateObject private var editor = Editor()
    init() { NSApplication.shared.setActivationPolicy(Tour.folder == nil ? .regular : .prohibited) }

    /// A text field being edited: there, the space bar and the arrows are for writing.
    private var typing: NSTextView? { (NSApp.keyWindow?.firstResponder as? NSTextView).flatMap { $0.isEditable ? $0 : nil } }

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView(editor: editor).frame(minWidth: 860, minHeight: 520)
                .onAppear { if Tour.folder == nil { NSApp.activate() } }
                .onOpenURL { if $0.hasDirectoryPath { editor.importFolder($0) } }  // a folder dropped on the Dock icon
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) { 
                Button("New Recording") { editor.newRecording() }.keyboardShortcut("n")
                Button("Import Folder…") { editor.chooseFolder() }.keyboardShortcut("o")
                Button("Add Audio to This Episode…") { editor.chooseAudio(before: editor.afterSelected) }
                    .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(editor.project == nil)
                Divider()
                Button("Open in Claude Code") { editor.openInClaude() }.keyboardShortcut("c", modifiers: [.command, .option]).disabled(editor.project == nil)
                Button("Export WAV…") { editor.chooseExport() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(editor.project == nil || editor.exporting != nil)
            }
            CommandGroup(replacing: .appSettings) { Button("Settings…") { editor.tab = .settings }.keyboardShortcut(",") }
            CommandGroup(before: .toolbar) {
                ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                    Button(t.rawValue) { editor.tab = t }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
                Button("Larger Text") { editor.zoomText(1) }.keyboardShortcut("+")
                Button("Smaller Text") { editor.zoomText(-1) }.keyboardShortcut("-")
                Button("Normal Text Size") { editor.zoomText(0) }.keyboardShortcut("0")
                Toggle("Show Shortcuts", isOn: $editor.prefs.keys).keyboardShortcut("k", modifiers: [.command, .control])
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("\(AppInfo.name) Manual") { editor.tab = .manual }.keyboardShortcut("?")
                Button("Keyboard Shortcuts") { editor.openManual("keyboard-shortcuts") }
                Button("What’s New") { editor.tab = .news }
                Divider()
                Button("Show Activity Log") { Log.flush(); NSWorkspace.shared.activateFileViewerSelecting([Log.file]) }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { if editor.tab == .record { editor.recorder.undo() } else { editor.undo() } }.keyboardShortcut("z").disabled(editor.tab != .record && !editor.canUndo)
                Button("Redo") { if editor.tab == .record { editor.recorder.redo() } else { editor.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(editor.tab != .record && !editor.canRedo)
            }
            CommandMenu("Piece") {
                Button("Delete Words") { editor.deleteSelection() }.keyboardShortcut(.delete).disabled(!editor.canDelete)
                Button("Restore Words") { editor.restoreSelection() }.keyboardShortcut("r").disabled(!editor.canRestore)
                Button("Keep Only These Words") { editor.keepOnlySelection() }.disabled(editor.selection?.tokens.isEmpty ?? true)
                Divider()
                Button("Hear Original") { editor.hear(original: true) }.keyboardShortcut("j", modifiers: [.command, .shift]).disabled(!editor.canRestore)
                Button("Hear Edited") { editor.hear(original: false) }.keyboardShortcut("j").disabled(!editor.canRestore)
                Divider()
                Button("Split at Playhead") { editor.split() }.keyboardShortcut("k").disabled(editor.project == nil)
                Button("Move Earlier") { editor.shift(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option]).disabled(editor.selected == nil)
                Button("Move Later") { editor.shift(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option]).disabled(editor.selected == nil)
            }
            CommandMenu("Playback") {
                Button("Play or Pause") { if let t = typing { t.insertText(" ", replacementRange: t.selectedRange()) } else if editor.tab == .record { editor.recorder.toggle() } else { editor.playPause() } }.keyboardShortcut(.space, modifiers: [])
                Button("Back \(Int(editor.prefs.skip)) Seconds") { if let t = typing { t.moveLeft(nil) } else if editor.tab == .record { editor.recorder.back() } else { editor.seek(editor.transport.time - editor.prefs.skip) } }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Forward \(Int(editor.prefs.skip)) Seconds") { if let t = typing { t.moveRight(nil) } else if editor.tab == .record { editor.recorder.forward() } else { editor.seek(editor.transport.time + editor.prefs.skip) } }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Listen to the Recording") { editor.recorder.listen() }.keyboardShortcut("l").disabled(editor.tab != .record)
                Button("Previous Piece") { editor.step(-1) }.keyboardShortcut(.leftArrow)
                Button("Next Piece") { editor.step(1) }.keyboardShortcut(.rightArrow)
                Divider()
                Button("Include or Leave Out Selected Piece") { if let id = editor.selected { editor.toggle(id) } }
                    .keyboardShortcut("e").disabled(editor.selected == nil)
            }
        }
    }
}
