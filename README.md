# cc-music

A synchronized, multi-room jukebox for CC:Tweaked (built for the ATM10 modpack on a server with HTTP
disabled).

- One master computer with an advanced monitor touch UI: library, search, queue, seek,
  shuffle/repeat, per-speaker volume.
- Any number of speaker computers anywhere, linked by ender modems, all playing in sync. Late
  joiners sync in.
- Signed broadcasts: only your master can make your speakers play.
- Thousands of songs: floppies are swapped automatically between chests and disk drives.
- Adding songs is drag and drop: convert with `tools/convert/ccm-convert.sh`, drop the files on the
  master, and it puts them on floppies (labelling empty ones from the chest) and skips duplicates.
- Two files to upload: `jukebox.lua` (master) and `speaker.lua` (speakers, updated over the air
  after that).

Docs:

- [docs/jukebox.md](docs/jukebox.md): build, install, use, and how it works
- [docs/upload.md](docs/upload.md): getting songs onto the server without HTTP
- [tools/convert/README.md](tools/convert/README.md): YouTube/Spotify/local files to DFPWM, ready to drop

Quick start:

```sh
lua tools/build.lua          # writes build/jukebox.lua and build/speaker.lua with your key baked in
lua5.2 tests/run.lua         # optional: run the test suite
```

No Lua? Grab the keyless builds from the
[latest release](https://github.com/rumblefrog/cc-music/releases/latest), rebuilt by GitHub Actions on
every push to `main`.
