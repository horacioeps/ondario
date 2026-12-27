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
                Button("Import Folder…") { editor.chooseFolder() }.keyboardShortcut("o")
                Button("Add Audio to This Episode…") { editor.chooseAudio(before: editor.afterSelected) }
                    .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(editor.project == nil)
                Divider()
                Button("Export WAV…") { editor.chooseExport() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(editor.project == nil || editor.exporting != nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { editor.undo() }.keyboardShortcut("z").disabled(!editor.canUndo)
                Button("Redo") { editor.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo)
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
                Button("Play or Pause") { if let t = typing { t.insertText(" ", replacementRange: t.selectedRange()) } else { editor.playPause() } }.keyboardShortcut(.space, modifiers: [])
                Button("Back 5 Seconds") { if let t = typing { t.moveLeft(nil) } else { editor.seek(editor.transport.time - 5) } }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Forward 5 Seconds") { if let t = typing { t.moveRight(nil) } else { editor.seek(editor.transport.time + 5) } }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Previous Piece") { editor.step(-1) }.keyboardShortcut(.leftArrow)
                Button("Next Piece") { editor.step(1) }.keyboardShortcut(.rightArrow)
                Divider()
                Button("Include or Leave Out Selected Piece") { if let id = editor.selected { editor.toggle(id) } }
                    .keyboardShortcut("e").disabled(editor.selected == nil)
            }
        }
        Settings { SettingsView() }
    }
}
