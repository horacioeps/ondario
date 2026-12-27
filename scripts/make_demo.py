#!/usr/bin/env python3
"""Makes an invented episode with the Mac's own voices: make_demo.py <folder>

Every sentence is spoken on its own, so the transcript has exact times without any transcription service.
"""
import json, os, subprocess, sys, tempfile, wave
from concurrent.futures import ThreadPoolExecutor

RATE = 48000
VOICES = {"nora": "Samantha", "theo": "Daniel", "iris": "Karen"}
# (speaker, kind, [sentence or seconds of silence])
SCRIPT = [
    ("nora", "intro", ["Welcome to the show.", 0.4, "Today we ask two people who study rivers a simple question.", 0.3, "What does a river remember?"]),
    ("nora", "question", ["Theo, you have measured the same river for twenty years.", 0.3, "What surprised you the most?"]),
    ("theo", "answer", ["The silence, really.", 1.6, "After a flood everybody expects noise, and what you find is a very quiet valley.", 0.4, "The water moves the stones, and then it leaves them in a new order.", 0.5, "If you know how to read that order, you can tell what happened."]),
    ("nora", "question", ["Iris, you work with the people who live next to it.", 0.3, "Do they read the river in the same way?"]),
    ("iris", "answer", ["They read it better than we do.", 0.5, "A farmer showed me a line on her kitchen wall.", 0.3, "It was the flood of nineteen eighty two.", 2.1, "Sorry, I lost my thread for a moment.", 0.4, "She said that the wall was her logbook."]),
    ("iris", "extra", ["One more thing that I forgot to say.", 0.4, "Her grandchildren now measure the line every spring."]),
    ("nora", "question", ["Last question for both of you.", 0.3, "What should we measure next?"]),
    ("theo", "answer", ["The small floods.", 0.4, "Nobody writes them down, and they do most of the work."]),
    ("iris", "answer", ["I would measure the stories.", 0.4, "They are data too, only with better characters."]),
    ("nora", "closing", ["Thank you both.", 0.4, "And thank you for listening.", 0.3, "See you by the river."]),
]

def say(voice, text, tmp):
    path = os.path.join(tmp, f"{abs(hash((voice, text)))}.wav")
    subprocess.run(["say", "-v", voice, "-o", path, f"--data-format=LEI16@{RATE}", text], check=True)
    with wave.open(path) as w: return w.readframes(w.getnframes())

def main(root):
    audio, texts = os.path.join(root, "audio"), os.path.join(root, "transcripts")
    os.makedirs(audio, exist_ok=True); os.makedirs(texts, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(4) as pool:
        lines = {(s, x) for s, _, parts in SCRIPT for x in parts if isinstance(x, str)}
        spoken = dict(zip(lines, pool.map(lambda l: say(VOICES[l[0]], l[1], tmp), lines)))
    for n, (speaker, kind, parts) in enumerate(SCRIPT, 1):
        data, segments = b"", []
        for x in parts:
            if isinstance(x, str):
                start = len(data) / 2 / RATE
                data += spoken[speaker, x]
                segments.append({"text": x, "start": round(start, 3), "end": round(len(data) / 2 / RATE, 3)})
            else: data += b"\0\0" * int(x * RATE)
        stem = f"river_R01_{n:02d}_{speaker}_{kind}"
        with wave.open(os.path.join(audio, stem + ".wav"), "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(data)
        with open(os.path.join(texts, stem + ".json"), "w") as f:
            json.dump({"text": " ".join(s["text"] for s in segments), "segments": segments}, f, indent=1)
    print(f"Import this folder: {root}")

if __name__ == "__main__":
    if len(sys.argv) != 2: sys.exit(__doc__)
    main(sys.argv[1])
