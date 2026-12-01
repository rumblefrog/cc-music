# Monitor UI preview

Records the master's touch UI on a simulated 6x4 advanced monitor (61 x 26 at text scale 1) while a
scripted session taps through it, then renders an MP4 so the UI can be reviewed without starting
Minecraft. It runs the real `dist/jukebox.lua` inside `tests/sim.lua`, with a 32-song library on four
floppies and three speaker computers.

```sh
lua5.2 tools/preview/record.lua build/preview/frames.txt          # 6x4: 61 x 26
lua5.2 tools/preview/record.lua build/preview/frames.txt 82 40    # 8x6, or any size in characters
python3 tools/preview/render.py build/preview/frames.txt build/preview/monitor-ui.mp4
```

Needs Lua 5.2, Python 3 with Pillow, and ffmpeg. The renderer uses CC:Tweaked's terminal font
(`term_font.png`); it downloads it into `build/preview/` the first time. Yellow rings mark each tap,
and a caption under the monitor says what is being shown. Still frames go to
`build/preview/monitor-ui-stills/`.

To change what is shown, edit the scripted session at the bottom of `record.lua`.

## Screenshots for the README

`shots.py` exports clean screenshots (no captions or tap rings) of the main screens from a frame log:

```sh
lua5.2 tools/preview/record.lua build/preview/frames-6x4.txt 61 26
python3 tools/preview/shots.py build/preview/frames-6x4.txt docs/screenshots/6x4
lua5.2 tools/preview/record.lua build/preview/frames-7x5.txt 71 33
python3 tools/preview/shots.py build/preview/frames-7x5.txt docs/screenshots/7x5
lua5.2 tools/preview/record.lua build/preview/frames-8x6.txt 82 40
python3 tools/preview/shots.py build/preview/frames-8x6.txt docs/screenshots/8x6
```

Monitor sizes in characters at text scale 1: 6x4 is 61 x 26, 7x5 is 71 x 33, 8x6 is 82 x 40.

## Now-playing displays

`display.lua` records display computers with 8x1, 6x1, 4x1, 3x1 and 2x1 monitor strips while the
master starts up, plays, pauses, plays a long title and stops. `display.py` renders the monitors to
scale (a block is the same size whatever the text scale), as an MP4 and, given a folder, the README
screenshots:

```sh
lua5.2 tools/preview/display.lua build/preview/display-frames.txt
python3 tools/preview/display.py build/preview/display-frames.txt build/preview/display.mp4 docs/screenshots/display
```

Change the monitor sizes in `SIZES` at the top of `display.lua`.
