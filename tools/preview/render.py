#!/usr/bin/env python3
"""Render a frame log from tools/preview/record.lua into an MP4 (and a few PNG stills).

Usage (from the repository root):
    python3 tools/preview/render.py build/preview/frames.txt build/preview/monitor-ui.mp4

Needs Pillow, ffmpeg, and CC:Tweaked's terminal font (term_font.png). The font is looked up next to
this script, then downloaded from the CC:Tweaked repository into build/preview/ if missing.
"""
import os
import subprocess
import sys
import urllib.request

from PIL import Image, ImageDraw, ImageFont

FONT_URL = ("https://raw.githubusercontent.com/cc-tweaked/CC-Tweaked/mc-1.16.x/"
            "src/main/resources/assets/computercraft/textures/gui/term_font.png")
CW, CH = 6, 9           # CC character cell in font pixels
SCALE = 2               # output pixels per font pixel
FPS = 20                # record.lua captures one frame per 50 ms tick
BEZEL = 20
CAPTION_H = 56
TOUCH_MS = 600


def load_font():
    here = os.path.dirname(os.path.abspath(__file__))
    for p in (os.path.join(here, "term_font.png"), "build/preview/term_font.png"):
        if os.path.exists(p):
            break
    else:
        p = "build/preview/term_font.png"
        os.makedirs(os.path.dirname(p), exist_ok=True)
        urllib.request.urlretrieve(FONT_URL, p)
    sheet = Image.open(p).convert("RGBA")
    glyphs = []
    for c in range(256):
        x, y = 1 + (c % 16) * 8, 1 + (c // 16) * 11
        g = sheet.crop((x, y, x + CW, y + CH)).getchannel("A")
        glyphs.append(g.resize((CW * SCALE, CH * SCALE), Image.NEAREST))
    return glyphs


def parse(path):
    """Yield (kind, ...) records."""
    with open(path, "r", encoding="latin-1") as f:
        lines = f.read().split("\n")
    i = 0
    w = h = 0
    while i < len(lines):
        line = lines[i]
        i += 1
        if not line:
            continue
        k = line[0]
        if k == "M":
            _, w, h = line.split()
            w, h = int(w), int(h)
            yield ("M", w, h)
        elif k == "C":
            yield ("C", line[2:])
        elif k == "T":
            _, x, y = line.split()
            yield ("T", int(x), int(y))
        elif k == "S":
            yield ("S", int(line.split()[1]))
        elif k == "F":
            t = int(line.split()[1])
            pal = [int(v, 16) for v in lines[i][2:].split()]
            i += 1
            rows = []
            for _ in range(h):
                text, fg, bg = lines[i].split(" ")
                i += 1
                rows.append((bytes.fromhex(text), fg, bg))
            yield ("F", t, pal, rows)


def rgb(v):
    return ((v >> 16) & 255, (v >> 8) & 255, v & 255)


def draw_screen(glyphs, w, h, pal, rows):
    cols = [rgb(v) for v in pal]
    img = Image.new("RGB", (w * CW * SCALE, h * CH * SCALE))
    d = ImageDraw.Draw(img)
    gw, gh = CW * SCALE, CH * SCALE
    for y, (text, fg, bg) in enumerate(rows):
        for x in range(w):
            b = cols[int(bg[x], 16)]
            box = (x * gw, y * gh, x * gw + gw - 1, y * gh + gh - 1)
            d.rectangle(box, fill=b)
            c = text[x]
            if c != 32:
                img.paste(cols[int(fg[x], 16)], (x * gw, y * gh), glyphs[c])
    return img


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else "build/preview/frames.txt"
    dst = sys.argv[2] if len(sys.argv) > 2 else "build/preview/monitor-ui.mp4"
    stills_dir = os.path.splitext(dst)[0] + "-stills"
    os.makedirs(stills_dir, exist_ok=True)
    glyphs = load_font()
    try:
        cap_font = ImageFont.truetype("DejaVuSans.ttf", 22)
    except OSError:
        cap_font = ImageFont.load_default()

    records = parse(src)
    _, w, h = next(records)
    sw, sh = w * CW * SCALE, h * CH * SCALE
    fw, fh = sw + 2 * BEZEL, sh + 2 * BEZEL + CAPTION_H
    proc = subprocess.Popen([
        "ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{fw}x{fh}", "-r", str(FPS), "-i", "-",
        "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", dst,
    ], stdin=subprocess.PIPE)

    screen = None
    caption = ""
    touches = []  # (x, y, t_ms)
    pending_touch = []
    still_captions = set()
    nframes = 0

    def emit(t):
        nonlocal nframes
        frame = Image.new("RGB", (fw, fh), (22, 22, 26))
        fd = ImageDraw.Draw(frame)
        fd.rectangle((BEZEL - 6, BEZEL - 6, BEZEL + sw + 5, BEZEL + sh + 5), fill=(60, 60, 66))
        frame.paste(screen, (BEZEL, BEZEL))
        # Touch markers
        overlay = Image.new("RGBA", (fw, fh), (0, 0, 0, 0))
        od = ImageDraw.Draw(overlay)
        for (tx, ty, tt) in touches:
            age = t - tt
            if 0 <= age < TOUCH_MS:
                a = int(230 * (1 - age / TOUCH_MS))
                cx = BEZEL + (tx - 0.5) * CW * SCALE
                cy = BEZEL + (ty - 0.5) * CH * SCALE
                r = 10 + 14 * age / TOUCH_MS
                od.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(255, 214, 64, a), width=3)
                od.ellipse((cx - 5, cy - 5, cx + 5, cy + 5), fill=(255, 214, 64, a))
        frame.paste(overlay, (0, 0), overlay)
        # Caption
        cy0 = BEZEL * 2 + sh
        secs = t / 1000
        fd.text((BEZEL, cy0 + (CAPTION_H - 26) // 2), caption, font=cap_font, fill=(235, 235, 240))
        stamp = f"{int(secs // 60)}:{int(secs % 60):02d}"
        tw = fd.textlength(stamp, font=cap_font)
        fd.text((fw - BEZEL - tw, cy0 + (CAPTION_H - 26) // 2), stamp, font=cap_font, fill=(140, 140, 150))
        proc.stdin.write(frame.tobytes())
        nframes += 1
        return frame

    last_still_t = {}
    for rec in records:
        kind = rec[0]
        if kind == "C":
            caption = rec[1]
        elif kind == "T":
            pending_touch.append((rec[1], rec[2]))
        elif kind in ("F", "S"):
            t = rec[1]
            if kind == "F":
                screen = draw_screen(glyphs, w, h, rec[2], rec[3])
            if screen is None:
                continue
            for (x, y) in pending_touch:
                touches.append((x, y, t))
            pending_touch.clear()
            touches = [tc for tc in touches if t - tc[2] < TOUCH_MS]
            frame = emit(t)
            # Save a still ~1.5 s after each caption starts (before the next touch lands).
            if caption not in still_captions:
                last_still_t.setdefault(caption, t)
                if t - last_still_t[caption] >= 1400 and not touches:
                    still_captions.add(caption)
                    n = len(still_captions)
                    frame.save(os.path.join(stills_dir, f"{n:02d}.png"))

    proc.stdin.close()
    proc.wait()
    print(f"wrote {dst}: {nframes} frames ({nframes / FPS:.1f} s), stills in {stills_dir}")


if __name__ == "__main__":
    main()
