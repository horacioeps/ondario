# Ondario

**A light, native Mac editor for podcasts made of voice notes.** Import a folder of recordings and see the episode already assembled: one track per speaker, the file each piece comes from, and the transcript under the sound.

![Ondario: three speakers on their own tracks, each piece with its waveform, file and text, and the transcript below](docs/screenshot.png)

<sub>The episode in the pictures is invented. `scripts/make_demo.py` makes it with the Mac's own voices.</sub>

**[Download for Mac](https://github.com/horacioeps/ondario/releases/latest)** · macOS 14 or later, Apple silicon and Intel

> This is version 0.1: it shows, plays and selects. Cutting audio by deleting words comes next. See the [roadmap](#roadmap).

## What it does

- **From a folder to an episode.** Voice notes are placed in the order they were recorded. It understands the names WhatsApp gives on iPhone, Android and Mac, and opens its `.opus` files without converting them.
- **One track per speaker,** with the waveform and the original file of every piece. One click shows the file in the Finder.
- **The transcript under each piece.** Click a sentence to hear it. Pauses longer than a second show how long they last, like `[2.1 s]`.
- **In or out.** Untick a piece and the episode closes the gap. Nothing is deleted.
- **Your recordings are never changed,** copied or moved. A project only stores where they are.
- **Saves by itself,** also where you left off. Undo goes back 100 steps.
- **Light.** The app takes about 2 MB of disk. In our tests it used 55 to 80 MB of memory while playing, with episodes from 1 to 91 minutes.
- **Open to other programs.** A project is one JSON file in `~/Music/Ondario`. If a script or an agent such as Claude Code changes it, the window updates, and you can undo it.

![A closer look: the text sits under the sound where it is spoken](docs/zoomed.png)

## Install

1. Download the zip from [Releases](https://github.com/horacioeps/ondario/releases/latest), open it and move Ondario to Applications.
2. Open it. The app isn't notarized by Apple yet, so macOS blocks it the first time.
3. Go to **System Settings → Privacy & Security**, scroll down and press **Open Anyway**.

Or build it yourself, with Xcode or its Command Line Tools and no other dependencies:

```bash
git clone https://github.com/horacioeps/ondario.git
cd ondario
scripts/build-app.sh --install     # to ~/Applications
```

To try it without recordings of your own, run `python3 scripts/make_demo.py ~/Desktop/river-episode` and import that folder.

## Transcripts and keys

**You don't need any key** to import, see, play and select. Ondario reads transcripts you already have: Whisper `.json` or plain `.txt` files with the same name as the audio, next to it or in a folder whose name starts with `transcri`. With plain text you can read, but not jump to a sentence, because it has no times.

To transcribe inside the app you need your own OpenAI key:

1. Create one at [platform.openai.com/api-keys](https://platform.openai.com/api-keys).
2. In Ondario, open **Settings** (⌘,), paste it and press **Save**.
3. Press **Transcribe** in the toolbar. It says how much audio will be sent before sending it.

The key is stored in the macOS Keychain, never in a project or in this repository. OpenAI receives the audio of those pieces and charges your account. Nothing else leaves your Mac.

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
| Space | Play or pause |
| ← → | 5 seconds back or forward |
| ⌘← ⌘→ | Previous or next piece |
| ⌘E | Include or leave out the selected piece |
| ⌘Z ⇧⌘Z | Undo, redo |
| ⌘ + scroll, or pinch | Zoom |

## Roadmap

- **0.2 Edit by text:** delete words and the audio is cut, shorten long pauses, reorder pieces, hear each cut before and after.
- **0.3 Sound and export:** loudness, matching voices, export, Auphonic with your own key, checking the final file, chapters.
- **0.4 Music and structure:** music by name and under speech, markers, effects, a view of the episode by layers.
- **0.5 AI, clips and languages:** an assistant that edits the project, clips from selected text, other languages with your own cloned voice.

## How it is made

| Folder | What it holds |
|---|---|
| `Sources/EditorCore` | Import, transcripts, waveforms, assembly, project files |
| `Sources/EditorApp` | The Mac app |
| `Sources/SelfTest` | Tests that build audio, assemble it and measure the result: `swift run SelfTest` |
| `scripts` | App bundle, icon and demo episode |

`ONDARIO_TOUR=<folder>` makes the app use itself without showing a window, check what happens and save the pictures of this page.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, change and share for any noncommercial purpose.
