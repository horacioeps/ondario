import EditorCore
import SwiftUI

@main struct EditorApp: App {
    @StateObject private var editor = Editor()
    init() { NSApplication.shared.setActivationPolicy(Tour.folder == nil ? .regular : .prohibited) }

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView(editor: editor).frame(minWidth: 860, minHeight: 520)
                .onAppear { if Tour.folder == nil { NSApp.activate() } }
                .onOpenURL { if $0.hasDirectoryPath { editor.importFolder($0) } }  // a folder dropped on the Dock icon
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) { Button("Import Folder…") { editor.chooseFolder() }.keyboardShortcut("o") }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { editor.undo() }.keyboardShortcut("z").disabled(!editor.canUndo)
                Button("Redo") { editor.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo)
            }
            CommandMenu("Playback") {
                Button("Play or Pause") { editor.playPause() }.keyboardShortcut(.space, modifiers: [])
                Button("Back 5 Seconds") { editor.seek(editor.transport.time - 5) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Forward 5 Seconds") { editor.seek(editor.transport.time + 5) }.keyboardShortcut(.rightArrow, modifiers: [])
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
