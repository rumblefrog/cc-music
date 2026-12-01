# Uploading songs without HTTP

The server has the CC:Tweaked `http` API turned off, so `wget`, `pastebin` and
websockets are all unavailable (websockets require `http.enabled`). The only
way for a normal player to get files onto a computer is to **drag and drop files
from your desktop onto a computer's terminal screen**. This page covers the
limits of that, and the fastest way to load a large library.

Everything below was checked against the CC:Tweaked source
(`AbstractComputerScreen.onFilesDrop`, `UploadFileMessage`, `ServerInputState`,
`rom/programs/shell.lua`, `cc/internal/import.lua`).

## Limits of one drop

You can drop **many files at once**. Each drop is checked as a whole:

| Limit | Value | What happens if you exceed it |
| --- | --- | --- |
| Files per drop | 32 | Whole drop rejected ("too many files") |
| Total bytes per drop | strictly **less than** `upload_max_size` (this server: 16 MB, the CC:Tweaked maximum is 16 MiB = 16,777,216) | Whole drop rejected |
| File name length | 128 characters | Whole drop rejected |
| Folders | not supported | Silently skipped. Select the files *inside* the folder, not the folder |
| Floppy / computer capacity | 64 MiB (67,108,864 bytes) on this server | Write fails part way ("Failed to write file") |

Because the server's exact `upload_max_size` isn't known (16,000,000 vs
16,777,216), the converter script caps each drop folder at **15,900,000 bytes**.

The drop works on any computer, turtle or pocket computer GUI (right-click it to
open it). It does **not** work on monitors.

## What a drop does

The dropped files are sent to the server, checksummed, and queued on the
computer as one `file_transfer` event. Then:

- **At the normal shell prompt**, the shell writes every file into the current
  directory. If a file already exists it lists them and asks `Overwrite? (yes/no)`.
- **While a program is running** (e.g. the jukebox master), that program gets the
  event instead and decides where the files go. The shell does nothing.
- **If nothing handles it**, the files are thrown away and you get a reminder
  message after a few seconds.

## How much dropping 2000 songs takes

DFPWM is fixed at 6,000 bytes per second of audio (48 kHz, 1 bit per sample).

| | Typical 3.5 min song |
| --- | --- |
| Size | ~1.26 MB |
| Songs per drop (15.9 MB) | ~12 |
| Songs per floppy (64 MiB) | ~53 |
| Drops for 2000 songs | ~160 |
| Floppies for 2000 songs | ~38 |

So the file-count limit (32) almost never matters; the byte limit does. That is
why there is **no archive/bundle format**: packing files together doesn't let
more bytes through per drop. Compressing doesn't help much either. DFPWM is
already 1 bit per sample, and in testing on real music it only shrank by 3–23%
with gzip and 4–29% with xz (only a sparse drum loop reached ~50%), which isn't
worth a decompressor running on the master.

## Recommended flow

The converter script writes songs as `Artist__Title.dfpwm` into drop folders,
each under the limits above:

```
upload/
  drop-001/   <= 32 files, < 15.9 MB
  drop-002/
  ...
```

### Option A: drop onto the jukebox master

1. Right-click the master computer to open its terminal.
2. Open `upload/drop-NNN/` on your desktop, select **all files inside it**
   (Ctrl+A / Cmd+A), and drag them onto the terminal.
3. The master stores the songs in `/upload` on its own drive, skipping any it
   already has (same artist and title), then moves them onto the fullest floppy
   with room, labelling an empty floppy from the chest as `jb-NNN` when it needs
   a new one. Repeat for the next folder; you don't have to wait.

Songs that don't fit anywhere (no empty floppies left) wait in `/upload` and the
master's screen says so. Put empty floppies in the chest and type `upload`, or
just wait: it retries every minute. Anything you put in `/upload` some other
way, for example by dropping files at the shell after `cd /upload`, is filed
the same way the next time the jukebox runs.

### Option B: plain shell, no jukebox software needed

1. Put a floppy in a disk drive next to any computer.
2. Run `cd disk` (with more than one drive, the mounts are `disk`, `disk2`, …;
   `ls /` shows them).
3. Select all files inside `upload/drop-001/` and drag them onto the terminal.
   You'll see `Transferring <name>` for each file.
4. Put the floppy in the jukebox's chest and tap *Scan new*. It gets labelled
   and indexed. This way nothing checks for duplicates.

If you see "Failed to write file … may be corrupted", the floppy is full:
delete the partial file and put the rest on another floppy.

## Things that don't work

- `wget`, `pastebin`, `gist`, websockets: need HTTP.
- Pasting (Ctrl+V): only text, capped at 512 bytes per paste.
- Dropping a folder or a zip: folders are skipped, and there's no unzip on the
  computer.

## If you have server file access

If you (or an admin) can reach the server's files over FTP or a host panel, you
can skip every limit above: a floppy's contents live in
`<world>/computercraft/disk/<id>/`, where `<id>` is the floppy's disk ID (shown
by `disk.getID("<side>")` or in the item tooltip with advanced tooltips on).
Copy the `.dfpwm` files straight in. The game picks them up the
next time the floppy is mounted.
