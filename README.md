# Ondalia

**A light, native Mac editor for podcasts made of voice notes.** Record your voice or import a folder of recordings, and see the episode already assembled: one track per speaker, the file each piece comes from, and the transcript under the sound.

![Ondalia: three speakers on their own tracks; in the text, two words are struck through and a pause has been shortened](docs/screenshot.png)

<sub>The episode in the pictures is invented. `scripts/make_demo.py` makes it with the Mac's own voices.</sub>

**[Download for Mac](https://github.com/horacioeps/ondalia/releases/latest)** · macOS 14 or later, Apple silicon and Intel

## What it does

- **Record in one step.** Press ⌘N and speak. If you make a mistake, press ← once: it goes back a phrase, plays what comes before and records again. Nothing you recorded over is lost until you finish, and an unfinished recording survives a crash. Then it becomes an episode, or part of the open one.
- **From a folder to an episode.** Voice notes are placed in the order they were recorded. It understands the names WhatsApp gives on iPhone, Android and Mac, and opens its `.opus` files without converting them.
- **Cut by deleting words.** Select words in the transcript and press ⌫. They are struck through and no longer heard. Select them again to bring them back.
- **Read it like a document.** The Document tab shows the whole episode as a page with large text, and deleting there cuts too. Hide the edits and copy the clean text.
- **Hear every cut before and after.** One button plays the original around the cut, another the edited version. A six-millisecond fade on each side keeps cuts from clicking.
- **Shorten long pauses,** one by one or all at once: you choose which are long and what they become.
- **Reorder and combine.** Drag pieces, split them, and add recordings from any other folder. From a long recording you can keep only the words you select.
- **One track per speaker,** with the waveform and the original file of every piece. Untick a piece and the episode closes the gap.
- **The same volume for every recording,** −16 LUFS unless you choose another, while editing and in the exported file.
- **Export to WAV,** 48 kHz, 24 or 16 bits.
- **Text as large as you need,** from 80 % to 200 % in the whole app, with two buttons always in sight.
- **A manual inside,** with contents and search. It is also [here](MANUAL.md).
- **Settings at hand,** in their own tab: pauses, cuts, volume, speed, text size, appearance and more.
- **Your recordings are never changed,** copied or moved. A project only stores where they are and what is cut.
- **Saves by itself,** also where you left off. Undo goes back 100 steps.
- **Light.** The app takes about 3 MB of disk and, in our tests, 65 to 90 MB of memory while playing episodes from 1 to 91 minutes.
- **Works with Claude Code.** One button opens it with the episode already explained, and you write what to change. You see the changes at once and can undo them.
- **Help where you need it.** Leave the mouse still on a button and a card explains it.
- **Open to other programs.** A project is one JSON file in `~/Music/Ondalia`. If a script or an agent such as Claude Code changes it, the window updates, and you can undo it.

![The Record tab: a large record button, the waveform and a button to go back a phrase](docs/record.png)

![The Document tab: the episode as a page with large text](docs/document.png)

## Install

Download the zip from [Releases](https://github.com/horacioeps/ondalia/releases/latest), open it and move Ondalia to Applications. The app is signed and notarized by Apple.

Or build it yourself, with Xcode 26 and no other dependencies. The Command Line Tools are enough if you don't need transcription on the Mac:

```bash
git clone https://github.com/horacioeps/ondalia.git
cd ondalia
scripts/build-app.sh --install     # to ~/Applications
```

To try it without recordings of your own, run `python3 scripts/make_demo.py ~/Desktop/river-episode` and import that folder.

## Transcripts and keys

To cut by words, the text needs a time for each word. Press **Transcribe** in the toolbar. There are two ways:

| | Without a key | With your own OpenAI key |
|---|---|---|
| Where | On your Mac; nothing is sent | The audio is sent to OpenAI |
| Needs | macOS 26, Apple silicon and a language your Mac already has | A key from [platform.openai.com/api-keys](https://platform.openai.com/api-keys) |
| Cost | Free | OpenAI charges your account |
| Text | Plainer | Better punctuation and names |

To use a key, open **Settings** (⌘,), paste it and press **Save**. It is stored in the macOS Keychain, never in a project or in this repository.

With a key on macOS 26, Ondalia takes the text from OpenAI and the word times from your Mac, which are more exact. On earlier systems cuts rely on OpenAI's times, often a fifth of a second off: listen to each cut.

Ondalia also reads transcripts you already have: Whisper `.json` or plain `.txt` files with the same name as the audio, next to it or in a folder whose name starts with `transcri`. With times per sentence you can delete whole sentences; with plain text you can only read.

## File names

Any name works: pieces are sorted by name and you choose who speaks from the menu next to each one. With this pattern, order, speaker and kind are filled in for you:

```
episode_R01_03_nora_answer.m4a
        │   │  │    └ kind: intro, question, answer, closing…
        │   │  └ speaker
        │   └ order
        └ round
```

## Keys

| Key | Action |
|---|---|
| ⌘N | New recording |
| Space | Play or pause; in Record, record or pause |
| ← | In Record, go back a phrase and record again |
| ⌘1 … ⌘6 | Tabs |
| ⌘+ ⌘− ⌘0 | Larger, smaller or normal text |
| ⌥⌘C | Open in Claude Code |
| ⌃⌘K | Show or hide the shortcuts next to the buttons |
| ⌘? | Manual |
| ← → | 5 seconds back or forward, or what you choose in Settings |
| ⌘← ⌘→ | Previous or next piece |
| ⌫ | Delete the selected words, or shorten the selected pause |
| ⌘R | Restore them |
| ⌘J ⇧⌘J | Hear the cut: edited, original |
| ⌘K | Split at the playhead |
| ⌥⌘↑ ⌥⌘↓ | Move the piece earlier or later |
| ⇧⌘O | Add audio to the episode |
| ⇧⌘S | Export WAV |
| ⌘E | Include or leave out the selected piece |
| ⌘Z ⇧⌘Z | Undo, redo |
| ⌘ + scroll, or pinch | Zoom |

## Roadmap

- **0.3 Sound:** matching voices, Auphonic with your own key, checking the final file, chapters.
- **0.4 Music and structure:** music by name and under speech, markers, effects, a view of the episode by layers.
- **0.5 AI, clips and languages:** an assistant that edits the project, clips from selected text, other languages with your own cloned voice.

## How it is made

| Folder | What it holds |
|---|---|
| `Sources/EditorCore` | Import, transcripts, cuts, waveforms, assembly, export, project files |
| `Sources/EditorApp` | The Mac app |
| `Sources/SelfTest` | Tests that build audio, assemble it and measure the result: `swift run SelfTest` |
| `scripts` | App bundle, icon and demo episode |

`ONDALIA_TOUR=<folder>` makes the app use itself without showing a window, check what happens and save the pictures of this page.

## Name

Until version 0.2.2 this app was called Ondario. It has no relation to the music player called Ondalia in the App Store.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, change and share for any noncommercial purpose.
