# ccm-convert: songs to DFPWM for the jukebox

`ccm-convert.sh` downloads songs from YouTube (and anything else yt-dlp
supports), Spotify (through spotdl) or your own audio files, converts them to
DFPWM for CC:Tweaked speakers, keeps a library index, and lays the songs out
into floppy-disk-sized, upload-sized batches you can drag onto a computer.

It runs on your own machine, since the server has HTTP disabled.

## Install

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

# 1. Add songs. Mix any of these in one command.
./ccm-convert.sh add "https://www.youtube.com/playlist?list=PL..."
./ccm-convert.sh add "https://open.spotify.com/playlist/..."
./ccm-convert.sh add "daft punk one more time"     # top YouTube result
./ccm-convert.sh add ~/Music/some-album/           # local files
./ccm-convert.sh add my-songs.txt                  # one input per line

# 2. Assign songs to floppies and split them into upload batches.
./ccm-convert.sh pack

# 3. See what you have.
./ccm-convert.sh list
```

Everything goes into `./library` (change it with `-o DIR` or `CCM_OUT=DIR`).
Running `add` again with the same playlist only downloads songs you do not
have yet, so you can re-run it whenever a playlist grows.

## Uploading to the server

`pack` prints which batches contain new songs, for example
`library/upload/disk-003/batch-02`. For each one:

1. Put floppy number 3 (label it `jb-003`) in a disk drive next to any computer.
2. On that computer run `cd disk` and then `import`.
3. Open `library/upload/disk-003/batch-02/` on your machine, select **all the
   files inside it** and drag them onto the computer window. Dragging the
   folder itself does nothing: CC:Tweaked skips folders.

Each batch stays under the server limits: below 15,900,000 bytes in total and
at most 32 files per drop. Batches of the same disk never share a file name,
so uploading batch 2 never asks to overwrite anything from batch 1.

Songs already packed never move, so batches you uploaded stay valid. New songs
fill the last disk first, then start new disks. If you only added songs, just
upload the batches `pack` lists.

## What it produces

```
library/
  library.json                   index of every song (UTF-8)
  songs/<id>.dfpwm               48 kHz mono DFPWM, 6000 bytes per second
  upload/disk-NNN/batch-NN/      after pack: <id>.dfpwm files + manifest-NN.json
```

`library.json` holds one record per song:

```json
{
  "id": "daft-punk-one-more-time",
  "file": "daft-punk-one-more-time.dfpwm",
  "title": "One More Time",
  "artist": "Daft Punk",
  "album": "Discovery",
  "duration": 321,
  "bytes": 1925142,
  "source": "https://www.youtube.com/watch?v=...",
  "source_key": "youtube FGBhQbmPwH8",
  "added": "2026-11-30T09:41:00Z",
  "disk": 3,
  "batch": 2
}
```

- `id` is unique across the whole library and never changes. It is also the
  file name without `.dfpwm`.
- `duration` is whole seconds (`bytes / 6000`, rounded up).
- `source_key` is how duplicates are detected (`youtube <id>`,
  `spotify <track id>` or `local <checksum>`).
- `disk` and `batch` stay `null` until `pack` runs.

Each `manifest-NN.json` is a JSON array of the songs in that batch with the
fields `id, file, title, artist, album, duration, bytes, disk, batch`. It sits
at the root of the floppy next to the songs, and the master computer merges
every manifest it finds on a disk. Manifests are written in ISO-8859-1
(Latin-1) because that is the character set CC terminals and monitors draw, so
"Beyoncé" shows up correctly in game. Characters outside Latin-1 (Japanese,
emoji and so on) become `?` in the manifest but stay intact in `library.json`.

## Fixing titles

Song titles from YouTube are cleaned up automatically: "Artist - Song
(Official Music Video)" becomes artist "Artist", title "Song", and YouTube
Music and Spotify metadata are used as is. To fix one by hand, edit `title` or
`artist` in `library.json`, run `pack` again, and re-upload only that batch's
`manifest-NN.json`.

To remove a song, delete its record from `library.json` and its file from
`songs/`, run `pack`, and delete the file from the floppy in game. Its space on
the disk is not reused automatically.

## Options

```
-o, --out DIR          library folder (default ./library)
    --no-normalize     keep the original loudness (default: normalise to -14 LUFS)
    --loudness LUFS    loudness target
    --trim             strip silence at the start and end of each song
    --af FILTER        extra ffmpeg audio filter, e.g. "highpass=f=60"
    --max-minutes N    skip songs longer than N minutes (default 44)
    --search-prefix P  how plain text is searched (default ytsearch1:)
    --batch-bytes N    upload batch limit in bytes, exclusive (default 15900000)
    --batch-files N    files per batch (default 32)
    --disk-bytes N     floppy capacity (default 67108864)
    --disk-reserve N   bytes left free on every floppy (default 262144)
-q, --quiet            less output
```

Options go before the inputs: `./ccm-convert.sh --trim add URL` or `./ccm-convert.sh add --trim URL`.

If the server's upload limit turns out to be larger than 16,000,000 bytes, you
can raise `--batch-bytes`; existing batches keep their layout.

Extra arguments can be passed through to the downloaders:

```sh
YTDLP_ARGS="--cookies-from-browser firefox" ./ccm-convert.sh add URL   # age-restricted videos
SPOTDL_ARGS="--client-id ID --client-secret SECRET" ./ccm-convert.sh add SPOTIFY_URL
```

## Limits and tips

- **One song per upload.** A song has to fit in one upload, so anything over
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
that generate tones, then checks downloading, metadata cleanup, duplicate
detection, packing limits, manifests and incremental packing. It needs only
ffmpeg and jq.
