# Ondalia Manual

## Getting started

Ondalia makes a podcast episode out of recordings. You record your voice or import a folder of voice notes, and you edit the sound by editing its text.

There is no need to read this in order. Use the contents on the left or the search box above them. **A** and **A** at the top right change the size of the text in the whole app.

### Your first episode

You need a folder with the recordings of one episode. Your files are never changed, moved or copied.

1. Press ⌘O and choose the folder. The recordings are placed in order, one track per speaker.
2. If they have no text yet, press **Transcribe** in the toolbar. See [Getting the text](#getting-the-text).
3. Press the space bar to listen.
4. Select the words you don't want and press ⌫.
5. Press ⇧⌘S to export the episode as WAV.

There is no Save button: every change is saved by itself.

### The parts of the window

The window has your episodes on the left, the tabs at the top and the selected tab in the center.

| Part | What it has |
|---|---|
| Left panel | Your episodes, and the buttons to record and to import a folder |
| Toolbar | Playback, timeline zoom, Transcribe, Pauses and Export |
| Edit | The tracks and, under them, the text of each piece |
| Record | Your voice, straight into an episode |
| Document | The whole episode as a page |
| Settings | Everything that can be changed |
| Manual | This page |
| What’s New | What each version brought |

⌘1 to ⌘6 go to each tab. Drag the line between the tracks and the text to give one of them more room.

### Help on every button

Leave the mouse still on a button for four seconds and a card explains it. A click on the card opens this manual at the right section.

In Settings you can change the seconds or turn the cards off. The shortcuts written next to the buttons are hidden with ⌃⌘K.

### Text size

The two **A** buttons at the top right make all the text of the app larger or smaller, from 80 % to 200 %. The keys are ⌘+ and ⌘−. ⌘0 or a click on the percentage goes back to the normal size.

In Settings you can also give the text of Edit and of Document a size of their own. The buttons of the toolbar and the menus always have the size macOS gives them.

## Recording

The Record tab records with the microphone of your Mac. Press ⌘N and speak: it starts at once.

The space bar pauses and goes on. ⌘L plays what you have. Watch the bar at the top right: green is a good level, gray is too quiet and red is too loud. The microphone is the one chosen in System Settings, Sound.

### When you make a mistake

Press ← once. Ondalia goes back a phrase, plays what comes before and records again by itself. Press it more times to go further back.

What you recorded over is not lost: ⌘Z brings it back until you finish. In Settings you choose how many seconds are played before recording again.

### Replacing a part

With the recording paused, drag over the waveform to select a part and record. Only that part is replaced. With a click instead of a drag, you record from that point on.

### Using the recording

**Make an Episode** turns it into a new episode. **Add to** puts it in the one that is open.

Finished recordings are WAV files in `Music/Ondalia/Recordings`. If the app closes before you finish, the recording is still in the Record tab when you come back. **Start Over** moves it to the Trash.

## Playing

The buttons at the top play the episode and go to the previous or the next piece. The space bar plays and pauses, and ← and → move 5 seconds.

A click on a word plays from that word. In Settings you can change the speed, from 0.5× to 2×, and the seconds of the arrow keys.

## Building the episode

An episode is a list of pieces. Each piece is a recording, or a part of one, and the text shows them in the order they are heard.

### Your episodes

The left panel lists your episodes, the last one changed first. The mark at the right of each one says how far it has got.

| Mark | What it means |
|---|---|
| Dotted circle | Some pieces have no text yet |
| Half circle, orange | Being edited |
| Tick, green | Exported, with no changes to the sound since then |

Right-click an episode to show its file, move it to the Trash or open it in Claude Code. Your recordings are not deleted with it.

### Importing a folder

⌘O imports a folder of recordings as a new episode. You can also drop the folder on the window.

Voice notes from WhatsApp are placed in the order they were recorded. Other files are sorted by name. If several folders inside have audio, Ondalia asks which one to use.

### Adding and moving pieces

⇧⌘O adds recordings to the open episode, from any folder. You can also drop files between two pieces.

- Drag a piece by the three lines at its left to move it, or use ⌥⌘↑ and ⌥⌘↓.
- ⌘K splits the piece at the playhead.
- Untick a piece, or press ⌘E, to leave it out. The episode closes the gap.
- The “…” button of each piece can remove it from the episode. The recording stays where it was.

### Speakers

Click the name of a speaker in the text to change who speaks in that piece, or to rename that person everywhere. Each speaker has a track and a color.

### The timeline

The tracks show the sound of each speaker. Click on them to go to that moment.

Hold ⌘ and scroll, pinch, or use the magnifying glasses to zoom. The strip at the bottom shows the whole episode, and a click there takes you to that part. A thin line on the waveform marks each cut.

## Editing by text

What you delete from the text is no longer heard. It stays there, struck through, and can come back at any time.

### Getting the text

**Transcribe**, in the toolbar, writes the text of the pieces that don't have it, with a time for each word. Without those times you can only delete whole sentences, or just read.

| | Without a key | With an OpenAI key |
|---|---|---|
| Where | On your Mac; nothing is sent | The audio is sent to OpenAI |
| Needs | macOS 26 and a language your Mac has | A key of your own, in Settings |
| Cost | Free | OpenAI charges your account |

Ondalia also reads Whisper `.json` files and plain `.txt` files that have the same name as the audio.

### Deleting words

Select the words and press ⌫. A selection always grows to whole words. ⌘R restores the selected words, and ⌘Z undoes the last change.

From a long recording you can do the opposite: select the part that is worth it and choose **Keep Only These Words**.

### Hearing a cut

Select words you have deleted. ⌘J plays that place as it is now, and ⇧⌘J as it was recorded.

If you hear a click or half a word, restore the words and delete one more, or one less. Fast speech is the hardest to cut. In Settings you can make the fade on each side longer.

### Pauses

Long pauses appear in the text in orange, such as [2.3 s]. Click one and press ⌫ to shorten it.

The **Pauses** button of the toolbar shortens all of them at once. You choose which pauses are long and what they become. If pauses with background noise are not found, raise “Count as silence below” in Settings.

### The document

The Document tab shows the whole episode as a page, with large text. Deleting there also cuts the sound.

Untick **Show edits** to see only what is heard. **Copy Text** copies it with the name of each speaker, ready for a word processor.

## Sound and export

Ondalia changes the sound only while it plays and in the exported file. Your recordings stay as they are.

### Volume

Every recording is played at the same volume, −16 LUFS, the usual level for podcasts. Peaks are softened so that they don't distort. In Settings you can choose another level or turn it off.

### Exporting

⇧⌘S exports the episode as a WAV file at 48 kHz, with 24 or 16 bits. It sounds like what you hear while editing. An export never overwrites one of your recordings.

## Working with other apps

An episode is a text file, so other programs can read it and change it. Ondalia shows their changes at once.

### Claude Code

Opens Claude Code in the folder of your episodes, with an explanation of the open one already written. You add what you want, such as “delete the false starts”, and press Return.

The button is in the toolbar, and its shortcut is ⌥⌘C. Nothing is sent before you press Return. From then on, Claude Code sends the text it reads to Anthropic, with your own account. It doesn't need the sound. Listen to the result: ⌘Z undoes its changes.

If Claude Code is not on your Mac, the explanation is copied so that you can paste it in another agent.

### Links to notes and tasks

An episode can have a link to its note in Obsidian or to its task in any app with addresses. This is off until you turn on “Link episodes to notes and tasks” in Settings.

Then right-click an episode, choose **Link to a Note or Task…** and paste the address. A link icon appears next to the episode, and a click on it opens the note.

## Settings

Pauses, cuts, volume, speed, text, export and transcription are changed in the Settings tab. Every change works at once, and **Restore Defaults** goes back to the start.

The OpenAI key is optional and stays in the Keychain of your Mac.

## Your files

Nothing leaves your Mac unless you transcribe with an OpenAI key.

### Where everything is

Each episode is one file in `Music/Ondalia`. It holds the order, the cuts and the text, but not the sound, so don't delete or move the original recordings.

Another program can change that file while the episode is open. The window is updated, and ⌘Z undoes that change too.

### Activity log

Ondalia writes what it does in a file, so that you can find out what happened if something fails: `Library/Logs/Ondalia/activity.log`. **Show Activity Log**, in the Help menu, opens its folder.

It has dates, names of episodes and files, and error messages. It never has the text of your recordings, and it stays on your Mac.

### Undo

⌘Z undoes and ⇧⌘Z redoes, up to 100 steps for the open episode. The steps are forgotten when you open another one, but the cuts can always be restored from the text.

## Versions

The version and the moment it was built are always at the bottom right.

### What’s new

The What’s New tab lists what each version brought. **Manual**, at the end of a line, opens the section that explains it.

### Updates

If you install a newer version while Ondalia is open, a notice at the bottom left offers to restart it. Everything is saved, and the app opens where you left it. While you record or export, the button waits.

New versions are on [GitHub](https://github.com/horacioeps/ondalia/releases). The app never looks for them by itself.

## Keyboard shortcuts

Everything you do often has a key.

| Key | Action |
|---|---|
| ⌘N | New recording |
| ⌘O | Import a folder |
| ⇧⌘O | Add audio to the episode |
| ⇧⌘S | Export WAV |
| Space | Play or pause; in Record, record or pause |
| ← → | 5 seconds back or forward, or what you choose in Settings |
| ← in Record | Go back a phrase and record again |
| ⌘← ⌘→ | Previous or next piece |
| ⌘L | Listen to the recording |
| ⌫ | Delete the selected words, or shorten the selected pause |
| ⌘R | Restore them |
| ⌘J | Hear the cut as it is now |
| ⇧⌘J | Hear it as it was recorded |
| ⌘K | Split at the playhead |
| ⌥⌘↑ ⌥⌘↓ | Move the piece earlier or later |
| ⌘E | Include or leave out the selected piece |
| ⌘Z ⇧⌘Z | Undo, redo |
| ⌘+ ⌘− ⌘0 | Larger, smaller or normal text |
| ⌥⌘C | Open the episode in Claude Code |
| ⌃⌘K | Show or hide the shortcuts next to the buttons |
| ⌘1 … ⌘6 | Tabs |
| ⌘, | Settings |
| ⌘? | This manual |
