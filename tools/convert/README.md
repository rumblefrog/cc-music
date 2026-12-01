# ccm-convert: songs to DFPWM for the jukebox

`ccm-convert.sh` downloads songs from YouTube (and anything else yt-dlp
supports), Spotify (through spotdl) or your own audio files, converts them to
DFPWM for CC:Tweaked speakers, and puts them in upload-sized folders you drag
onto the jukebox master. It keeps nothing else: no library file, no state.

It runs on your own machine, since the server has HTTP disabled.

## Install

The easiest way is Docker: the image below has everything in it, so there is
nothing else to install. To run the script directly instead, see
[Without Docker](#without-docker).

### With Docker

Run this from the folder where you want the `upload/` folder to go:

```sh
docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert "daft punk one more time"
```

Everything after the image name is passed to the script as is: options, URLs,
search terms, files and `.txt` lists, exactly as in the examples below. The
image has ffmpeg, jq, yt-dlp (with deno, which it needs for YouTube) and spotdl,
for amd64 and arm64 (Apple Silicon, Raspberry Pi).

For a longer session, leave out the inputs and you get a prompt where you can
paste links, search terms and paths one after another (see
[Interactive mode](#interactive-mode)):

```sh
docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert
```

To type less, make an alias (single quotes, so `$PWD` is read each time):

```sh
alias ccm-convert='docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert'
ccm-convert --trim "https://www.youtube.com/playlist?list=PL..."
```

On Windows, use `-v "${PWD}:/work"` in PowerShell or `-v "%cd%:/work"` in
cmd.

Things to know:

- **Only the current folder is visible.** It is mounted at `/work`, and songs
  go to `./upload` inside it. Local files and lists have to be in that folder
  and be given as relative paths (`music/album/`, not `~/Music/album/`). For a
  folder somewhere else, mount it too:
  `docker run --rm -it -v "$PWD:/work" -v ~/Music:/music:ro ghcr.io/rumblefrog/cc-music-convert /music/album/`.
- **The files are yours.** On Linux the container runs the script as the user
  and group that own the current folder, so `upload/` isn't owned by root. To
  pick the user yourself, add `--user "$(id -u):$(id -g)"`. Docker Desktop
  (macOS, Windows), rootless Docker and Podman take care of this on their own.
- **Downloader options** go in as environment variables:
  `-e YTDLP_ARGS="--cookies cookies.txt"` or
  `-e SPOTDL_ARGS="--client-id ID --client-secret SECRET"`.
  `--cookies-from-browser` can't see your browser from inside the container;
  export a `cookies.txt` into the current folder and use `--cookies` instead.
- **Keep it fresh.** YouTube changes often and old yt-dlp versions stop
  working. The image is rebuilt every week with the newest yt-dlp, so if
  downloads start failing, run `docker pull ghcr.io/rumblefrog/cc-music-convert`
  first.
- `-it` gives coloured output and lets Ctrl-C stop a run cleanly. Leave it out
  when running from a script.

Tags: `latest` follows `main`, `sha-<commit>` pins one build, and release tags
like `v1.2.3` publish `1.2.3` and `1.2`. To build the image yourself:
`docker build -t cc-music-convert tools/convert`.

### Without Docker

You need bash, `ffmpeg` 5.0 or newer (for the DFPWM encoder) and `jq`. Add
`yt-dlp` for YouTube and `spotdl` for Spotify.

| System | Command |
| --- | --- |
| macOS (Homebrew) | `brew install ffmpeg jq yt-dlp` and `pipx install spotdl` |
| Debian / Ubuntu | `sudo apt install ffmpeg jq pipx` then `pipx install yt-dlp` and `pipx install spotdl` |
| Windows | use WSL (Ubuntu) and follow the Ubuntu line |

The script works with the old bash 3.2 that ships with macOS.

## Quick start

```sh
cd tools/convert

# Mix any of these in one command.
./ccm-convert.sh "https://www.youtube.com/playlist?list=PL..."
./ccm-convert.sh "https://open.spotify.com/playlist/..."
./ccm-convert.sh "daft punk one more time"     # top YouTube result
./ccm-convert.sh ~/Music/some-album/           # local files
./ccm-convert.sh my-songs.txt                  # one input per line
```

With Docker, use the `ccm-convert` alias from above (or the full
`docker run ...` command) in place of `./ccm-convert.sh`, from any folder.

## Interactive mode

Run it without inputs (`./ccm-convert.sh`, or `docker run --rm -it ...` with
nothing after the image name) and it opens a prompt instead. Each line is one
input, the same kinds as on the command line, and it is converted straight
away:

```
ccm-convert 2.1.0: songs go to ./upload
Paste a link, type search terms or a path. "help" for more, "quit" or Ctrl-D to finish.
ccm> https://www.youtube.com/playlist?list=PL...
ccm> daft punk one more time
ccm> ~/Music/some-album/
ccm> quit
```

Songs from every line go into the same drop folders, which fill up as you go.
`status` shows the totals so far, and `quit`, Ctrl-D or Ctrl-C at the prompt
ends the session and lists the drop folders. Ctrl-C while something is
converting stops that one input (a playlist stops after the current song) and
gives you the prompt back; songs already converted are kept. Paths dragged into
the terminal work, with or without the quotes and backslashes the terminal
adds, and the arrow keys edit the line and bring back earlier lines.

Options still go on the command line, before the session starts:
`./ccm-convert.sh --trim`. Use `-i` to read inputs from a pipe instead of a
terminal.

Songs land in `./upload` (change it with `-o DIR` or `CCM_OUT=DIR`), split
into drop folders:

```
upload/
  drop-001/   Daft Punk__One More Time.dfpwm, Beyoncé__Halo.dfpwm, ...
  drop-002/   ...
```

Each folder is one drag-and-drop's worth: at most 32 files and under
15,900,000 bytes. That's all the converter makes. There is no library file and
no floppy planning on your PC: the jukebox master decides which floppy each
song goes on, and skips songs it already has.

## Uploading to the server

For each drop folder the run printed:

1. Right-click the jukebox master computer to open its screen.
2. Open the drop folder on your PC, select **all the files inside it** and drag
   them onto the master's screen. Dragging the folder itself does nothing:
   CC:Tweaked skips folders.
3. The master says how many songs it received and how many it skipped as
   already in the library, then puts the rest on the fullest floppy that has
   room. When the floppies are full it takes an empty floppy from the chest,
   labels it `jb-NNN` and carries on. Keep a few empty floppies in the chest.

Once a folder is uploaded you can delete it. You can also keep it: each run
starts new drop folders, and a song whose file is already in one of the drop
folders is not converted again.

Uploading the same song twice does no harm. The master compares artist and
title (ignoring case, spaces and punctuation) with every song it has and skips
the copy.

## File names

The file name carries the artist and the title: `Artist__Title.dfpwm`, with
two underscores in between. Hyphens are fine anywhere, so
`Simon - Garfunkel__The Boxer - Live.dfpwm` is artist "Simon - Garfunkel",
title "The Boxer - Live". A song without an artist is `Title.dfpwm` (or
`__Title.dfpwm` if the title itself contains " - ").

You can name files by hand too, as `Artist - Title.dfpwm`. The master splits
that on the first " - ", so a hyphen in the title works but one in the artist
doesn't; use the double underscore for those.

Names are kept to what CC computers can show. CC draws the Latin-1 character
set, so accents like "Beyoncé" stay, quotes and dashes are simplified, and
characters CC can't draw (Japanese, emoji and so on) are dropped. A title with
nothing left becomes "Untitled" plus the video or track ID; rename the file
before uploading if you want something better. Characters that file names
can't hold (`" * : < > ? | / \`) are removed, and underscores become spaces.

## Fixing titles

Song titles from YouTube are cleaned up automatically: "Artist - Song
(Official Music Video)" becomes artist "Artist", title "Song", and YouTube
Music and Spotify metadata are used as is. To fix one by hand, rename the file
before you upload it.

## Options

```
-o, --out DIR          where drop folders go (default ./upload)
    --no-normalize     keep the original loudness (default: normalise to -14 LUFS)
    --loudness LUFS    loudness target
    --trim             strip silence at the start and end of each song
    --af FILTER        extra ffmpeg audio filter, e.g. "highpass=f=60"
    --max-minutes N    skip songs longer than N minutes (default 44)
    --search-prefix P  how plain text is searched (default ytsearch1:)
    --drop-bytes N     upload limit per drop folder in bytes, exclusive (default 15900000)
    --drop-files N     files per drop folder (default 32)
-i, --interactive      read inputs at a prompt (the default with no inputs in a terminal)
-q, --quiet            less output
```

Options go before the inputs: `./ccm-convert.sh --trim URL`.

If the server's upload limit turns out to be larger than 16,000,000 bytes, you
can raise `--drop-bytes`.

Extra arguments can be passed through to the downloaders:

```sh
YTDLP_ARGS="--cookies-from-browser firefox" ./ccm-convert.sh URL   # age-restricted videos
SPOTDL_ARGS="--client-id ID --client-secret SECRET" ./ccm-convert.sh SPOTIFY_URL
```

## Limits and tips

- **One song per drop.** A song has to fit in one drop, so anything over
  about 44 minutes (16 MB of DFPWM) is skipped with a warning. Long mixes need
  to be cut into parts first, for example with
  `ffmpeg -i mix.mp3 -f segment -segment_time 1800 -c copy part%02d.mp3`.
- **Capacity.** A 3.5 minute song is about 1.26 MB, so a 64 MiB floppy holds
  roughly 50 songs and 2000 songs need about 40 floppies (roughly 2.5 GB).
- **Spotify.** spotdl reads the playlist from Spotify and downloads the
  matching audio from YouTube Music. If it is rate limited, create a free app at
  developer.spotify.com and pass its client ID and secret through
  `SPOTDL_ARGS`. Private playlists need `--user-auth`.
- **Loudness.** Normalising keeps songs at a similar volume, which matters
  when many speakers play together. Use `--no-normalize` to turn it off.

## Tests

`./test.sh` runs offline: it replaces yt-dlp and spotdl with small stand-ins
that generate tones, then checks downloading, metadata cleanup, file names
(including hyphens), skipping songs already converted, and the drop folder
limits. It needs only ffmpeg and jq.

