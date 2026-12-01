# cc-music

A synchronized, multi-room jukebox for CC:Tweaked (built for the ATM10 modpack on a server with HTTP
disabled).

![The jukebox on an 8x6 advanced monitor, playing a song](docs/screenshots/8x6/now-playing.png)

- One master computer with an advanced monitor touch UI: library, search, queue, seek,
  shuffle/repeat, per-speaker volume, and deleting songs (it asks first).
- Any number of speaker computers anywhere, linked by ender modems, all playing in sync. Late
  joiners sync in.
- Now-playing displays: a computer with a strip of advanced monitors (say 4 wide, 1 tall) and no
  speaker shows the song title and a progress bar, for signs over doorways, shops and spawn. Same
  `speaker.lua`, same installer floppy.
- Signed broadcasts: only your master can make your speakers play.
- Thousands of songs: floppies are swapped automatically between chests and disk drives.
- Adding songs is drag and drop: convert with `tools/convert/ccm-convert.sh`, drop the files on the
  master, and it puts them on floppies (labelling empty ones from the chest) and skips duplicates.
- Two files to upload: `jukebox.lua` (master) and `speaker.lua` (speakers and displays, updated
  over the air after that).

Docs:

- [docs/jukebox.md](docs/jukebox.md): build, install, use, and how it works
- [docs/upload.md](docs/upload.md): getting songs onto the server without HTTP
- [tools/convert/README.md](tools/convert/README.md): YouTube/Spotify/local files to DFPWM, ready to drop

Converting songs needs nothing but Docker. This puts DFPWM files in `./upload/drop-NNN/`, ready to
drag onto the master:

```sh
docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert "daft punk one more time"
```

It takes the same inputs as the script: YouTube or Spotify links, search terms, and audio files or
folders inside the current folder. Leave the inputs out to get a shell in the container where you
can run `ccm-convert` as many times as you like. See [tools/convert/README.md](tools/convert/README.md#with-docker).

Quick start:

```sh
lua tools/build.lua          # writes build/jukebox.lua and build/speaker.lua with your key baked in
lua5.2 tests/run.lua         # optional: run the test suite
```

No Lua? Grab the keyless builds from the
[latest release](https://github.com/rumblefrog/cc-music/releases/latest), rebuilt by GitHub Actions on
every push to `main`.

## Screenshots

The monitor UI at text scale 1. The touch UI is designed for a **6x4** advanced monitor and scales up
from there. Monitors smaller than about 6x4 fall back to a cramped one-line layout, so 6x4 or larger
is recommended.

### 6x4 advanced monitor (61 x 26 characters)

| | |
| --- | --- |
| **Library**<br>![Library, 6x4](docs/screenshots/6x4/library.png) | **Now playing**<br>![Now playing, 6x4](docs/screenshots/6x4/now-playing.png) |
| **Tap a song**<br>![Tap a song, 6x4](docs/screenshots/6x4/action-sheet.png) | **Up Next**<br>![Up Next, 6x4](docs/screenshots/6x4/up-next.png) |
| **Search**<br>![Search, 6x4](docs/screenshots/6x4/search.png) | **Speakers**<br>![Speakers, 6x4](docs/screenshots/6x4/speakers.png) |
| **Speaker detail**<br>![Speaker detail, 6x4](docs/screenshots/6x4/speaker-detail.png) | **Rename a speaker**<br>![Rename a speaker, 6x4](docs/screenshots/6x4/rename.png) |
| **Delete a song**<br>![Delete a song, 6x4](docs/screenshots/6x4/delete.png) | |

### 7x5 advanced monitor (71 x 33 characters)

| | |
| --- | --- |
| **Library**<br>![Library, 7x5](docs/screenshots/7x5/library.png) | **Now playing**<br>![Now playing, 7x5](docs/screenshots/7x5/now-playing.png) |
| **Tap a song**<br>![Tap a song, 7x5](docs/screenshots/7x5/action-sheet.png) | **Up Next**<br>![Up Next, 7x5](docs/screenshots/7x5/up-next.png) |
| **Search**<br>![Search, 7x5](docs/screenshots/7x5/search.png) | **Speakers**<br>![Speakers, 7x5](docs/screenshots/7x5/speakers.png) |
| **Speaker detail**<br>![Speaker detail, 7x5](docs/screenshots/7x5/speaker-detail.png) | **Rename a speaker**<br>![Rename a speaker, 7x5](docs/screenshots/7x5/rename.png) |
| **Delete a song**<br>![Delete a song, 7x5](docs/screenshots/7x5/delete.png) | |

### 8x6 advanced monitor (82 x 40 characters)

Bigger monitors get roomier three-line rows, a wider sidebar and a full A-Z index.

| | |
| --- | --- |
| **Library**<br>![Library, 8x6](docs/screenshots/8x6/library.png) | **Now playing**<br>![Now playing, 8x6](docs/screenshots/8x6/now-playing.png) |
| **Tap a song**<br>![Tap a song, 8x6](docs/screenshots/8x6/action-sheet.png) | **Up Next**<br>![Up Next, 8x6](docs/screenshots/8x6/up-next.png) |
| **Search**<br>![Search, 8x6](docs/screenshots/8x6/search.png) | **Speakers**<br>![Speakers, 8x6](docs/screenshots/8x6/speakers.png) |
| **Speaker detail**<br>![Speaker detail, 8x6](docs/screenshots/8x6/speaker-detail.png) | **Rename a speaker**<br>![Rename a speaker, 8x6](docs/screenshots/8x6/rename.png) |
| **Delete a song**<br>![Delete a song, 8x6](docs/screenshots/8x6/delete.png) | |

### Now-playing displays

A display computer shows what's playing on a strip of advanced monitors, one block tall, with no
controls. Long titles scroll, every display on the server in step. Drawn to scale below: 8, 6, 4, 3
and 2 blocks wide.

![Now-playing displays, 8x1 down to 2x1](docs/screenshots/display/playing.png)

| | |
| --- | --- |
| **A long title scrolls**<br>![A long title scrolling](docs/screenshots/display/scrolling.png) | **Paused**<br>![Paused](docs/screenshots/display/paused.png) |
| **Nothing playing**<br>![Idle](docs/screenshots/display/idle.png) | **Master not heard yet**<br>![Waiting for the jukebox](docs/screenshots/display/waiting.png) |

These are rendered from the real master and speaker programs running in the test simulator, with
CC:Tweaked's own font. To regenerate them, or to see the UI at another size, see
[tools/preview/README.md](tools/preview/README.md).
