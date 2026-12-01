#!/usr/bin/env python3
"""Render a frame log from tools/preview/display.lua: an MP4 of every display, and PNG screenshots.

Usage (from the repository root):
    python3 tools/preview/display.py build/preview/display-frames.txt build/preview/display.mp4 [shots_dir]

Monitors are drawn to scale (a block is the same size on every monitor, whatever its text scale),
stacked top to bottom. With shots_dir, one clean PNG per state in SHOTS is written there.
"""
import os
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from render import CH, CW, FPS, load_font, rgb  # noqa: E402

PX = 2              # output pixels per font pixel at text scale 1
BLOCK = 64 * PX     # a monitor block, in output pixels
BORDER = 10 * PX    # monitor frame around the text area (CC:Tweaked's border + margin)
EDGE = 2 * PX       # the margin part of it: CC:Tweaked paints it in the colour of the nearest cell's background
GAP = 26
LABEL_W = 70
MARGIN = 24
CAPTION_H = 56
FRAME = (60, 60, 66)
BACK = (22, 22, 26)

# (file name, caption of the scripted step, ms into that step)
SHOTS = [
    ("waiting", "Displays boot before the jukebox: waiting for it", 3000),
    ("idle", "Jukebox on, nothing playing yet", 2500),
    ("playing", "Playing: a short title", 5000),
    ("paused", "Paused", 2500),
    ("scrolling", "A long title scrolls", 6500),
]


def parse(path):
    with open(path, "r", encoding="latin-1") as f:
        lines = f.read().split("\n")
    i = 0
    while i < len(lines):
        line = lines[i]
        i += 1
        if not line:
            continue
        k = line[0]
        if k == "D":
            _, n, bx, by, label = line.split(" ", 4)
            yield ("D", int(n), int(bx), int(by), label)
        elif k == "C":
            yield ("C", line[2:])
        elif k == "S":
            yield ("S", int(line.split()[1]))
        elif k == "F":
            _, n, w, h, scale = line.split()
            w, h = int(w), int(h)
            pal = [int(v, 16) for v in lines[i][2:].split()]
            i += 1
            rows = []
            for _ in range(h):
                text, fg, bg = lines[i].split(" ")
                i += 1
                rows.append((bytes.fromhex(text), fg, bg))
            yield ("F", n, w, h, float(scale), pal, rows)


class Glyphs:
    def __init__(self):
        self.base = load_font()  # at 2 output px per font px
        self.cache = {}

    def get(self, c, gw, gh):
        key = (c, gw, gh)
        g = self.cache.get(key)
        if g is None:
            g = self.base[c].resize((gw, gh), Image.NEAREST)
            self.cache[key] = g
        return g


def draw_monitor(glyphs, bx, by, frame):
    """The monitor face, bx x by blocks, with its text area drawn to scale."""
    img = Image.new("RGB", (bx * BLOCK, by * BLOCK), FRAME)
    if frame is None:
        ImageDraw.Draw(img).rectangle((BORDER, BORDER, img.width - BORDER - 1, img.height - BORDER - 1), fill=(0, 0, 0))
        return img
    _, _, w, h, scale, pal, rows = frame
    cols = [rgb(v) for v in pal]
    # Cells fill the inner area exactly (CC:Tweaked stretches the text area slightly to fit).
    iw, ih = img.width - 2 * BORDER, img.height - 2 * BORDER
    d = ImageDraw.Draw(img)
    # The margin between the frame and the cells takes the background colour of the edge cells next to
    # it, as in CC:Tweaked: an inverted teletext cell (background = the lit colour) on the top row
    # shows a lit strip above it.
    f0 = BORDER - EDGE
    for y, (_, _, bg) in enumerate(rows):
        y0, y1 = BORDER + y * ih // h, BORDER + (y + 1) * ih // h
        if y == 0:
            y0 = f0
        if y == h - 1:
            y1 = img.height - f0
        d.rectangle((f0, y0, BORDER - 1, y1 - 1), fill=cols[int(bg[0], 16)])
        d.rectangle((img.width - BORDER, y0, img.width - f0 - 1, y1 - 1), fill=cols[int(bg[w - 1], 16)])
    for y in (0, h - 1):
        bg = rows[y][2]
        y0, y1 = (f0, BORDER) if y == 0 else (img.height - BORDER, img.height - f0)
        for x in range(w):
            x0, x1 = BORDER + x * iw // w, BORDER + (x + 1) * iw // w
            d.rectangle((x0, y0, x1 - 1, y1 - 1), fill=cols[int(bg[x], 16)])
    for y, (text, fg, bg) in enumerate(rows):
        y0, y1 = BORDER + y * ih // h, BORDER + (y + 1) * ih // h
        for x in range(w):
            x0, x1 = BORDER + x * iw // w, BORDER + (x + 1) * iw // w
            d.rectangle((x0, y0, x1 - 1, y1 - 1), fill=cols[int(bg[x], 16)])
            c = text[x]
            if c != 32:
                img.paste(cols[int(fg[x], 16)], (x0, y0), glyphs.get(c, x1 - x0, y1 - y0))
    return img


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else "build/preview/display-frames.txt"
    dst = sys.argv[2] if len(sys.argv) > 2 else "build/preview/display.mp4"
    shots_dir = sys.argv[3] if len(sys.argv) > 3 else None
    glyphs = Glyphs()
    try:
        font = ImageFont.truetype("DejaVuSans.ttf", 22)
        small = ImageFont.truetype("DejaVuSans.ttf", 18)
    except OSError:
        font = small = ImageFont.load_default()

    records = list(parse(src))
    displays = [r for r in records if r[0] == "D"]
    widest = max(d[2] for d in displays) * BLOCK
    fw = MARGIN * 2 + LABEL_W + widest
    fw += fw % 2
    stack_h = sum(d[3] * BLOCK for d in displays) + GAP * (len(displays) - 1)
    fh = MARGIN * 2 + stack_h + CAPTION_H
    fh += fh % 2

    current = {d[1]: None for d in displays}
    faces = {}

    def compose(caption, t, with_caption=True):
        frame = Image.new("RGB", (fw, fh if with_caption else fh - CAPTION_H), BACK)
        fd = ImageDraw.Draw(frame)
        y = MARGIN
        for _, n, bx, by, label in displays:
            face = faces.get(n)
            if face is None:
                face = faces[n] = draw_monitor(glyphs, bx, by, current[n])
            frame.paste(face, (MARGIN + LABEL_W, y))
            fd.text((MARGIN, y + by * BLOCK // 2 - 11), label, font=small, fill=(150, 150, 158))
            y += by * BLOCK + GAP
        if with_caption:
            cy = MARGIN * 2 + stack_h + (CAPTION_H - 26) // 2
            fd.text((MARGIN, cy), caption, font=font, fill=(235, 235, 240))
            stamp = f"{t // 60000}:{(t // 1000) % 60:02d}"
            fd.text((fw - MARGIN - fd.textlength(stamp, font=font), cy), stamp, font=font, fill=(140, 140, 150))
        return frame

    proc = subprocess.Popen([
        "ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{fw}x{fh}", "-r", str(FPS), "-i", "-",
        "-c:v", "libx264", "-preset", "slow", "-crf", "20", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", dst,
    ], stdin=subprocess.PIPE)
    if shots_dir:
        os.makedirs(shots_dir, exist_ok=True)
    wanted = {cap: (name, ms) for name, cap, ms in SHOTS}
    caption, cap_t = "", 0
    done = set()
    nframes = 0
    for rec in records:
        if rec[0] == "C":
            caption, cap_t = rec[1], None
            continue
        if rec[0] == "F":
            n = int(rec[1])
            current[n] = rec
            faces.pop(n, None)
            continue
        if rec[0] != "S":
            continue
        t = rec[1]
        if cap_t is None:
            cap_t = t
        img = compose(caption, t)
        proc.stdin.write(img.tobytes())
        nframes += 1
        if shots_dir and caption in wanted and caption not in done and t - cap_t >= wanted[caption][1]:
            done.add(caption)
            path = os.path.join(shots_dir, wanted[caption][0] + ".png")
            compose(caption, t, with_caption=False).save(path, optimize=True)
            print(f"wrote {path}")
    proc.stdin.close()
    proc.wait()
    print(f"wrote {dst}: {nframes} frames ({nframes / FPS:.1f} s)")


if __name__ == "__main__":
    main()
