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

For a longer session, leave out the arguments and you get a shell inside the
container instead. Run `ccm-convert` in it as many times as you like, then type
`exit`:

```console
$ docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert
ccm:/work$ ccm-convert "https://www.youtube.com/playlist?list=PL..."
ccm:/work$ ccm-convert "daft punk one more time"
ccm:/work$ ccm-convert --trim music/some-album/
ccm:/work$ exit
```

`ccm-convert` in the shell is the same script, with the same options. Each run
starts new drop folders, and songs already in a drop folder are skipped. Ctrl-C
stops a run and gives you the shell back.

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
- `-it` gives coloured output, lets Ctrl-C stop a run cleanly and is needed
  for the shell. Leave it out when running from a script.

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
-j, --jobs N           songs downloaded and converted at the same time (default 4)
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

## Speed

Songs are downloaded and converted 4 at a time by default, so a 100-song
playlist finishes several times faster than one song at a time. The script
first lists the playlist (`==> yt-dlp: listing ...`), then works through the
songs, printing each one as it is filed: `[12/104] + Artist - Title`. They
finish in whatever order they're done, not in playlist order. Spotify
playlists go the same way: spotdl downloads 4 at a time and the conversions
run in parallel.

Use `-j N` to change it: `-j 8` on a fast connection and a machine with cores
to spare, or `-j 1` to do one song at a time like before. Much more than 8
mostly makes YouTube slow you down. However many run at once, the drop
folders come out the same: no more than 32 files and 15,900,000 bytes each,
numbered without gaps, and a song only goes in once.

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
  `SPOTDL_ARGS`. Private playlists need `--user-auth`. Songs spotdl can't find
  or download are listed as `not downloaded` and skipped; the rest of the
  playlist is still converted.
- **Loudness.** Normalising keeps songs at a similar volume, which matters
  when many speakers play together. Use `--no-normalize` to turn it off.

## Tests

`./test.sh` runs offline: it replaces yt-dlp and spotdl with small stand-ins
that generate tones, then checks downloading, metadata cleanup, file names
(including hyphens), skipping songs already converted, the drop folder
limits, and that `--jobs` really runs downloads in parallel without breaking
those limits. It needs only ffmpeg and jq.

