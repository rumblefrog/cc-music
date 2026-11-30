# Monitor UI preview

Records the master's touch UI on a simulated 8x6 advanced monitor (82 x 40 at text scale 1) while a
scripted session taps through it, then renders an MP4 so the UI can be reviewed without starting
Minecraft. It runs the real `dist/jukebox.lua` inside `tests/sim.lua`, with a 32-song library on four
floppies and three speaker computers.

```sh
lua5.2 tools/preview/record.lua build/preview/frames.txt
python3 tools/preview/render.py build/preview/frames.txt build/preview/monitor-ui.mp4
```

Needs Lua 5.2, Python 3 with Pillow, and ffmpeg. The renderer uses CC:Tweaked's terminal font
(`term_font.png`); it downloads it into `build/preview/` the first time. Yellow rings mark each tap,
and a caption under the monitor says what is being shown. Still frames go to
`build/preview/monitor-ui-stills/`.

To change what is shown, edit the scripted session at the bottom of `record.lua`.
