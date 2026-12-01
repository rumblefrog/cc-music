#!/usr/bin/env python3
"""Export clean screenshots (monitor only, no captions or tap rings) from a record.lua frame log.

Usage (from the repository root):
    python3 tools/preview/shots.py build/preview/frames.txt docs/screenshots/6x4

Writes one PNG per screen listed in SHOTS below, named <name>.png.
"""
import os
import sys

from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from render import CH, CW, SCALE, draw_screen, load_font, parse  # noqa: E402

BEZEL = 12

# (file name, caption of the scripted step, which frame of that step)
#   "end": the last frame before the next step starts
#   "before_last_tap": the frame just before the step's last tap
SHOTS = [
    ("library", "Library: every song, sorted by title", "end"),
    ("action-sheet", "Tap a song for its action sheet", "end"),
    ("now-playing", "Play Now", "end"),
    ("up-next", "Up Next", "end"),
    ("search", "Search with the on-screen keyboard", "end"),
    ("speakers", "Speakers: every speaker computer, its state, position and volume", "end"),
    ("speaker-detail", "Tap a speaker for its details", "end"),
    ("rename", "Rename it from the monitor: the speaker computer relabels itself", "before_last_tap"),
    ("delete", "The playing song: it warns the music will skip", "end"),
]


def main():
    src, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    glyphs = load_font()
    records = parse(src)
    _, w, h = next(records)

    # Collect, per caption, the frames in order and where the taps fell.
    caption = ""
    frames = {}      # caption -> [(t, pal, rows, tapped_before)]
    tapped = False
    last = None
    for rec in records:
        if rec[0] == "C":
            caption = rec[1]
        elif rec[0] == "T":
            tapped = True
        elif rec[0] == "F":
            last = (rec[2], rec[3])
            frames.setdefault(caption, []).append((rec[1], rec[2], rec[3], tapped))
            tapped = False
        elif rec[0] == "S" and last is not None:
            frames.setdefault(caption, []).append((rec[1], last[0], last[1], tapped))
            tapped = False

    for name, cap, which in SHOTS:
        seq = frames.get(cap)
        if not seq:
            print(f"skipped {name}: no frames for {cap!r}")
            continue
        pick = seq[-1]
        if which == "before_last_tap":
            taps = [i for i, f in enumerate(seq) if f[3]]
            if taps and taps[-1] > 0:
                pick = seq[taps[-1] - 1]
        screen = draw_screen(glyphs, w, h, pick[1], pick[2])
        sw, sh = w * CW * SCALE, h * CH * SCALE
        img = Image.new("RGB", (sw + 2 * BEZEL, sh + 2 * BEZEL), (60, 60, 66))
        ImageDraw.Draw(img).rectangle((0, 0, img.width - 1, img.height - 1), outline=(40, 40, 44), width=2)
        img.paste(screen, (BEZEL, BEZEL))
        path = os.path.join(out_dir, name + ".png")
        img.save(path, optimize=True)
        print(f"wrote {path} ({os.path.getsize(path) // 1024} KB)")


if __name__ == "__main__":
    main()
