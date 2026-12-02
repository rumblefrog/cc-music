# Distributed jukebox

One **master** computer with a touch monitor streams music to any number of **speaker** computers
over ender modems. Every speaker plays the same sample at the same moment, speakers that load late
join in sync, and only your master can make them play anything. **Display** computers show the song
that's playing on a strip of monitors, for signs around the base.

```
                    ender modem (signed broadcast, 1 s chunks, each with a play time)
  ┌──────────────┐  ──────────────────────────────────────────────►  ┌────────────┐
  │ MASTER       │                                                   │ speaker #1 │ ender modem + speaker(s)
  │ advanced     │ ◄── presence / build reports every 5 s ────────── │ speaker #2 │
  │ computer     │                                                   │    ...     │
  └──────┬───────┘                                                   └────────────┘
         │ wired modem network
   ┌─────┴──────┬───────────┬──────────────┐
   │ 6x4 adv.   │ drive_0   │ drive_1      │ chest(s) full of song floppies (jb-001, jb-002, ...)
   │ monitor    │ (playing) │ (next song)  │ floppies are swapped in and out automatically
```

Only CC:Tweaked is needed (it ships in ATM10). The disk changer uses plain chests: any inventory on a
wired modem network can push a floppy into a disk drive on the same network and pull it back out.

## What to build in-game

**Master**

| Block | Notes |
| --- | --- |
| Advanced computer | Runs `jukebox.lua` as `startup.lua`. |
| Ender modem | On any side. Broadcasts to speakers anywhere, any dimension. |
| Advanced monitor, 6 wide x 4 tall | Touch UI, designed for 6x4 (61x26 characters at text scale 1). Bigger works too: 8x6 (82x40) gets roomier rows. Below about 5x3 a cramped one-line layout is used. |
| Wired modems + networking cable | Connect the computer, the disk drives and the storage chest(s) into one network. Right-click each wired modem so it turns red ("connected"). |
| 2 or 3 disk drives | On the wired network (not directly touching the computer). One plays, one preloads the next song's floppy, a third helps with imports/scans. 1 works but songs on another floppy then take a moment to load. |
| Chest(s) | On the wired network. Holds the song floppies (a double chest holds 54, enough for ~2,800 songs). Add a few empty floppies: the master labels them as it needs new ones for uploads. |

Keep other inventories off this wired network, or list the chests to use in the config (below):
the master treats every inventory it sees as floppy storage.

**Each speaker**

| Block | Notes |
| --- | --- |
| Computer (basic is fine) | Runs `speaker.lua` as `startup.lua`. |
| Ender modem | Any side. |
| One or more speakers | Touching the computer. Every attached speaker plays. |

**Each now-playing display**

| Block | Notes |
| --- | --- |
| Computer (basic is fine) | Runs the same `speaker.lua` as `startup.lua`. With a monitor and no speaker, it's a display. |
| Ender modem | Any side. |
| Advanced monitor strip | Touching the computer (or on a wired modem network with it). Any width, 1 block tall: 3 wide or more gets the big title; 2 wide uses plain text. Taller monitors work too. Several monitors on one computer all show it. |

A display shows the title in large letters (scrolling when it doesn't fit), the artist, and the
elapsed time with a progress bar. On a strip one block tall the artist line sits above the title. When nothing plays it shows the jukebox's name (`title` in the
master's config) and "Nothing playing"; when it can't hear the master it says it's waiting. It picks
the text scale itself, has no controls, and ignores touches, so it can go anywhere. A speaker
computer with a monitor attached shows the same display while it plays.

## Build the files (once, on your PC)

You need any Lua 5.1 to 5.4 (`brew install lua`, `sudo apt install lua5.4`, or LuaJIT).

```sh
lua tools/build.lua
```

This writes:

- `build/jukebox.lua` and `build/speaker.lua`: **upload these.** Your key is baked into both, so
  speakers need no setup. The key is in `secret.txt` (created on the first build). Both are
  git-ignored. Keep them private and reuse the same `secret.txt` for future builds, or your
  speakers will stop listening to the new master.
- `dist/jukebox.lua` and `dist/speaker.lua`: generic builds without a key (checked in). With these,
  the master makes its own key, and speakers ask for it on first boot or get it from the installer
  floppy.

No Lua? Download the keyless files that CI builds from every push to `main`:
[jukebox.lua](https://github.com/rumblefrog/cc-music/releases/latest/download/jukebox.lua) and
[speaker.lua](https://github.com/rumblefrog/cc-music/releases/latest/download/speaker.lua) (or the
[latest release](https://github.com/rumblefrog/cc-music/releases/latest) page). They are the same as
`dist/`. Everything works the same, you just hand new speakers the key via the installer floppy or by
typing it once. A keyless `jukebox.lua` keeps the key the master already has, so you can use it to
update a master that was first installed from `build/`.

CI never builds keyed files: the repository is public, so anything a workflow produces is public too.
Keyed builds only ever come from `lua tools/build.lua` on your own PC.

## Install

1. **Master:** right-click the master computer, drag `build/jukebox.lua` onto its screen, then run
   `mv jukebox.lua startup.lua` and `reboot`.
2. **Speakers**, any of:
   - Drag `build/speaker.lua` onto each speaker computer, `mv speaker.lua startup.lua`, `reboot`.
     With the keyless `speaker.lua` it asks for the key once (type `key` on the master to see it).
     It only saves the key after hearing the master sign a message with it, so a typo just asks
     again. To give a speaker a different key later, run `rm /.jukebox/key` on it and reboot.
   - Or make an **installer floppy**: on the monitor open *Speakers* and tap *Installer disk*
     (or type `installer` on the master's screen). It uses an empty floppy from a drive or the chest. Put
     that floppy in a disk drive next to a new speaker computer and turn the computer on; it installs
     itself and starts playing. Carry a disk drive with you and you never type anything. The floppy
     holds the key, so don't leave it lying around.
3. Speakers show up on the *Speakers* tab within 5 seconds. Nothing is configured per speaker.
4. **Displays** install exactly like speakers: the same `speaker.lua`, or the same installer floppy
   (which labels them `display-<id>`). They show up on the *Speakers* tab too, marked *display*, so
   you can rename, update or forget them there.

**Updating later:** drag a new `jukebox.lua` onto the master's screen while it runs; it replaces
itself and reboots. Speakers whose version differs from the one built into the master are updated
over the air automatically (signed, and sent without the key; each speaker keeps its own). You only
ever touch the speakers once.

## Adding songs

Use `tools/convert/ccm-convert.sh` to turn YouTube/Spotify/local audio into DFPWM (see
`tools/convert/README.md`), or the `ghcr.io/rumblefrog/cc-music-convert` Docker image, which needs
nothing else installed: `docker run --rm -it -v "$PWD:/work" ghcr.io/rumblefrog/cc-music-convert <inputs>`.
Either way it writes `Artist__Title.dfpwm` files into drop folders, each one drag-and-drop's worth (up to 32 files, under 16 MB). [docs/upload.md](upload.md) has the upload limits.

- **Drop them on the master.** Right-click the master computer and drop all the files of one drop
  folder onto its screen. That's it. The master:
  1. keeps them in `/upload` on its own drive, skipping songs it already has (same artist and title,
     ignoring case, spaces and punctuation) and saying how many it skipped;
  2. writes them onto the fullest floppy that still has room, biggest songs first, loading floppies
     from the chest as needed;
  3. when no floppy has room, takes an empty floppy from the chest and labels it as the next
     `jb-NNN`. Keep a few empty floppies in the chest. If it runs out, the songs wait in `/upload`
     and the screen says so; add floppies and type `upload` (or wait, it retries every minute).

  You can drop the next folder straight away; `/upload` empties as songs are filed.
- **By hand:** write songs onto floppies anywhere, put the floppies in the storage chest, then tap
  *Scan new* on the monitor. New floppies get loaded, read, and labelled.

A floppy holds `.dfpwm` files at its root, and each file's name gives the artist and title:
`Artist__Title.dfpwm` (hyphens anywhere are fine), `Artist - Title.dfpwm` (split on the first " - ";
handy when naming files yourself), or just `Title.dfpwm`. The file name is the only metadata, so
rename a file to fix its title.

*Scan new* only reads floppies it hasn't seen. *Full scan* re-reads every floppy (about 15 seconds
for 40 floppies) and forgets floppies that were taken out. Playback keeps going during scans and
uploads.

## Using the monitor

- **Sidebar:** *Library*, *Search*, *Up Next* and *Speakers*, plus *Scan new* / *Full scan* for
  floppies. Status messages (scans, imports, errors) show at the bottom of the sidebar.
- **Library:** every song, sorted by title or artist. The letters down the right edge jump to that
  letter and the arrows page through. Tap a song for *Play Now*, *Play Next*, *Add to Up Next* or
  *Delete Song*.
- **Deleting a song:** *Delete Song* asks first, naming the floppy the song is on, and only
  *Delete* on that screen erases the file from the floppy (loading it from the chest if needed).
  There is no undo. If the song is playing, the music moves on to the next song (if it is paused,
  playback stops); if it is in Up Next it comes out. If its floppy can't be found, the song stays and
  the reason shows as a notice.
- **Search:** on-screen keyboard; matches title and artist.
- **Up Next:** upcoming songs; tap one to play it, move it to the top or remove it. *Shuffle* and
  *Clear* act on the queue; *Autoplay* keeps playing when the queue runs out (see below).
- **Speakers:** every speaker and display that has checked in, online or not, with volume and mute, plus
  *Resync*, *Update* (all), *Installer* (floppy) and *GPS disk*. Tap a speaker for its own screen:
  location, distance to the master, last check-in and software build, with *Rename*, *Mute*,
  *Update* and *Forget*. Tap *Location* to type a position by hand.
- **Now-playing bar:** title, previous, play/pause, next, the progress bar (tap it to seek), Shuffle,
  Repeat (off / all / one) and a volume bar (tap it, or use - and +).

Taps light up the control you touched before it acts, so you can see the touch registered.

### Speaker names and locations

A speaker's name is its computer label. The installer floppy labels new speakers `speaker-<id>`;
*Rename* on the speaker's screen changes the label on the speaker computer itself, remotely.

CC computers can't read their own coordinates, so speakers find theirs with **GPS**, once at boot.
GPS needs four or more "GPS host" computers with ender modems at known spots, not all in one flat
plane (for example three on the ground in an L shape and one higher up). To set them up:

1. On the monitor open *Speakers* and tap *GPS disk*. It writes a floppy (from a drive or the chest).
2. Put a computer with an ender modem down, with a disk drive next to it holding that floppy, and
   turn it on. It asks for its x y z once (press F3 and look at the computer: *Targeted Block*),
   then runs `gps host` on every boot. The floppy holds no key, so reuse it for each host.
3. Reboot the speakers (or wait for their next reboot) so they locate themselves.

Without GPS hosts, speakers show *Unknown*; tap *Location* on a speaker's screen to type its
position. The distance to the master is shown either way (every wireless message carries it).

Volume starts at 100%, which is the speaker maximum (CC volume 3.0). Volume changes reach the
speakers within about 3 seconds, because audio is sent a little ahead.

### Shuffle and autoplay

Shuffle works like Spotify's: songs by the same artist are spread out instead of landing back to back.
When Up Next runs out, *Autoplay* deals songs from a shuffled deck of the whole library, so every song
plays once before any song repeats; then a fresh deck is shuffled. Songs added to the library are
slotted into the part of the deck not yet played. The deck is saved, so a restart carries on through
it. Songs you pick yourself don't use up the deck, except that autoplay skips the one playing now.

### Typed commands on the master

When a monitor is attached, the master's own screen shows status, the log and a command line. Right-click
the master computer and type; the jukebox keeps running while you do. `help` lists everything, and
`help <command>` explains one.

| Command | What it does |
| --- | --- |
| `play [song]`, `pause`, `skip` (or `next`), `prev`, `stop`, `seek 1:30` | Playback. `play` alone resumes. |
| `vol 60`, `vol +10` | Master volume in percent (100 is the speakers' maximum). |
| `find <words>` | Search title and artist; results are numbered. |
| `play 3`, `add 3`, `next 3` | Play now, add to the end of Up Next, or play after this song. Instead of a number you can give search words, e.g. `add daft one more`. |
| `queue`, `remove 2`, `clear` | List Up Next (numbered), remove one, or empty it. `play 2` after `queue` plays that entry. |
| `delete <song>` | Delete a song from its floppy for good. It asks first: type `yes` to go ahead, anything else keeps it. |
| `shuffle [on/off]`, `repeat [off/all/one]`, `autoplay [on/off]` | Modes. |
| `speakers` | Every speaker: ID, name, online, volume, position. |
| `rename <spk> <new name>` | Rename a speaker. `rename 12 Kitchen left` |
| `mute <spk/all>`, `unmute <spk/all>`, `vol <spk> 50` | Per-speaker volume (0 to 200%). |
| `pos <spk> <x> <y> <z>`, `pos <spk> clear` | Type a position for a speaker without GPS. |
| `forget <spk>`, `update [spk]`, `resync` | Speaker upkeep. |
| `upload` | Songs waiting in `/upload` (and why), and try filing them onto floppies now. |
| `status`, `scan [full]`, `installer`, `gpsdisk` | Everything else that used to be a key. |
| `key`, `key set <key>` | Show the network key for 20 seconds, or replace it, for example so a new master computer takes over the old speakers. The master restarts to use it. A master installed from `build/jukebox.lua` has its key built in and refuses: change `secret.txt` and rebuild. |

`<spk>` is a speaker's ID (`12` or `#12`), its name, or a unique part of its name. Put a name with
spaces in quotes when more words follow it: `rename "back porch" Porch`. Up and Down recall earlier
commands, Tab completes command and speaker names, and Page Up / Page Down (or the mouse wheel)
scroll the log. Without a monitor the touch UI takes the master's screen instead, and there is no
command line.

The queue, volume and position are saved, so after a server restart the master carries on where it
left off.

## Config

`/jukebox/config.lua` on the master is created on first boot with everything commented out:

```lua
{
  monitor = "monitor_0",                      -- default: biggest advanced monitor
  text_scale = 1,
  inventories = { "minecraft:chest_0" },      -- default: every inventory on the network
  drives = { "drive_0", "drive_1" },          -- default: every disk drive
  autoplay = true,
  title = "Jukebox",
  start_delay_ms = 700,                       -- head start given to speakers for a new song
  lead_ms = 2500,                             -- how far ahead audio is sent
  auto_update_speakers = true,
}
```

Peripheral names are printed when you right-click a wired modem.

## How it works

**Sync.** The master reads the song in 1-second chunks (6,000 bytes of DFPWM) and broadcasts each
chunk about 2.5 seconds early, tagged with the exact `os.epoch("utc")` millisecond it must start
playing. All computers on a server share that clock. A speaker waits for that moment, then trims off
whatever it is late by, so all speakers start the same sample on the same server tick. After that,
CC:Tweaked's speaker buffering keeps them locked together. The next song is scheduled for the exact
millisecond the previous one ends, so playback is gapless. A speaker that boots mid-song (new install,
or a player walking into its chunk) receives the next chunk, waits for its slot and comes in aligned.
Each chunk also carries the DFPWM decoder's state at its first sample, so that late speaker decodes
exactly the same samples as the speakers that heard the song from the start.

Speakers also keep themselves on that schedule. Each one watches when the server actually sends its
audio to players (the `speaker_audio_empty` event), the same way CC:Tweaked tracks it. Audio can go
out later than planned when a speaker block ticks before its computer has queued the first chunk (a
tick late), or when the server stalls for longer than the half second of audio players hold (a gap).
When that happens the speaker drops what it is behind by from its next chunk. Speakers that were
playing through a lag spike line back up within a couple of seconds, and a speaker that joins later
plays in step with them without a pause and resume.

Two more things can leave a speaker that just loaded behind, and the server can't see either. The
player's client may still be loading the chunk when the speaker's first audio reaches it, so the
sound starts late and stays that far behind. Or the server may be busy loading the chunk, so the
speaker computer handles its first chunk late and starts with only a sliver of it. The client plays
the sliver, runs out before the next audio arrives, and Minecraft holds that audio back until the
audio after it, about half a second late. So a speaker never starts with less than 300 ms of audio
(it waits for the next chunk instead), and a speaker that joined mid-song restarts its sound once,
5 seconds after it starts. You may hear that speaker drop out for about a tenth of a second when it
does; it is the same fix as a pause and resume, applied to that speaker alone.

**Security.** Every message is signed with HMAC-SHA256 using a key only your master and speakers
know. Speakers drop anything with a bad signature, an old sequence number, or a timestamp more than
15 seconds off, so other players can't inject audio, replay recorded traffic, or push code. The
modem channel is also derived from the key. Audio isn't encrypted: someone listening on the channel
could record the music, which doesn't matter for a jukebox.

**Floppy swapping.** The master keeps an index of every song on every floppy (`/jukebox/library.db`)
and where each floppy sits. To play a song it pushes that floppy from the chest into a free drive
(returning the previous one to its slot), locks the drive while reading, and preloads the next song's
floppy into another drive.

**Speakers are simple.** One file, no config. They decode DFPWM themselves (a 6 KB/s stream instead
of 48,000 numbers a second) using a decoder that produces output identical to `cc.audio.dfpwm`.

**Displays.** The master broadcasts a signed status message (title, artist, play state, position and
length) every 5 seconds and within a moment of any change (new song, pause, seek). A display counts
the time forward from the position in the last message, so the clock and bar move smoothly between
messages. It skips the audio stream entirely (no signature checks on 6 KB/s it won't play), so a
display costs the server very little. Long titles scroll on a timer that starts when the song
started, which keeps every display on the server scrolling in step.

## Server-specific things to know

- **Chunk loading.** A computer only runs while its chunk is loaded. Force-load the master, its
  drives and chests (FTB Chunks: claim, then force-load). Speakers don't need it: when a player walks
  in, the chunk loads, the speaker boots and joins the current song in sync.
- **Claim your chunks.** On a public server anyone can right-click an unprotected computer,
  terminate the program and read the key, or take the floppies. Claim the area with FTB Chunks so
  only you (and your team) can interact.
- **CPU.** All CC computers share the server's Lua thread (`computer_threads` defaults to 1). In
  testing a speaker used about 9 ms of CPU per second of audio on desktop Lua (decode plus signature
  check); in-game it is probably a few times that. Dozens of speakers are fine; hundreds aren't.
  If the server lags, audio may stutter briefly but re-aligns on its own (or tap *Resync*).
- **Hearing range.** Speaker sound carries roughly 16 blocks per volume unit, so about 48 blocks at
  max volume. Space speakers accordingly.
- **Storage math.** DFPWM is 6,000 bytes per second. A 64 MiB floppy holds about 3 hours (roughly
  50 songs), so 2,000 songs is about 40 floppies. Floppies don't stack, one per slot.
- **Uploads.** Up to 32 files and under 16 MB per drop. A single song over about 44 minutes can't be
  uploaded in one piece. See [docs/upload.md](upload.md).
- **The master never boots from a floppy.** It turns off `shell.allow_disk_startup` so a floppy in
  one of its networked drives (like the installer floppy) can't take over at boot.
- **Ender modems** work across dimensions. Plain wireless modems also work within their range.

## Development

```
src/shared/   sha256 + HMAC, wire protocol, DFPWM, big font   (used by both)
src/speaker/  speaker program, and the now-playing display it draws on attached monitors
src/master/   util, config, keys, library, changer, net, shuffle, player, ingest, installer, commands, console, ui/
tools/build.lua   bundler: src/ -> dist/ (+ build/ with your key)
tests/sim.lua     a small CC:Tweaked world simulator (computers, timers, modems, speakers,
                  drives, chests, monitors, filesystem)
tests/run.lua     unit + integration tests
```

Run `lua5.2 tests/run.lua` (or 5.3/5.4). The integration test boots a master and five speakers in
the simulator, plays four songs spread over three floppies with two drives, and checks that playback
is bit-exact and gapless, that speakers on different computers start every chunk on the same tick,
that a speaker booting mid-song is sample-aligned, that forged, tampered and replayed packets are
ignored, that dropped songs go onto the fullest floppy with room and then a blank one, that
duplicates are skipped, that songs wait in `/upload` until a blank floppy is added, that an outdated speaker updates itself over
the air without the key being sent, and that pause/resume works.

The simulator doesn't run the real game, so a real-server check is still worth doing.
