#!/usr/bin/env bash
# ccm-convert.sh: turn YouTube / Spotify / local audio into DFPWM files for
# CC:Tweaked speakers, ready to drop onto the jukebox master.
#
#   ./ccm-convert.sh <url|search terms|file|dir|list.txt>...
#
# Songs are written as "Artist__Title.dfpwm" into drop folders
# (upload/drop-001/, drop-002/, ...), each one drag-and-drop's worth: at most
# 32 files and under 16 MB. Nothing else is kept: the master works out which
# floppy each song goes on and skips songs it already has.
#
# Run with -h for all options. Works with bash 3.2+ (macOS default bash).

set -uo pipefail

VERSION="2.1.0"

# ---------------------------------------------------------------- defaults --
OUT_DIR="${CCM_OUT:-./upload}"
NORMALIZE=1                 # loudness-normalise so songs play at similar volume
LOUDNESS="-14"              # target integrated loudness (LUFS)
TRIM=0                      # trim leading/trailing silence
EXTRA_AF=""                 # extra ffmpeg audio filter, appended
MAX_MINUTES=44              # longer songs are skipped (cannot fit one upload)
DROP_BYTES=15900000         # one drag-and-drop must stay strictly below upload_max_size
DROP_FILES=32               # CC:Tweaked accepts at most 32 files per drop
ARTIST_MAX=40               # longest artist part of a file name (characters)
NAME_MAX=120                # longest file name; CC:Tweaked rejects drops with names over 128
SEARCH_PREFIX="ytsearch1:"  # how bare search terms are resolved
QUIET=0
INTERACTIVE=0
INTERRUPTED=0               # set by Ctrl-C in interactive mode

SAMPLE_RATE=48000
BYTES_PER_SEC=6000          # DFPWM is 1 bit per sample: 48000 / 8

# --------------------------------------------------------------- utilities --
c_red=""; c_yel=""; c_grn=""; c_dim=""; c_off=""
if [ -t 2 ]; then
  c_red=$'\033[31m'; c_yel=$'\033[33m'; c_grn=$'\033[32m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
fi
log()  { [ "$QUIET" = 1 ] || printf '%s\n' "$*" >&2; }
info() { [ "$QUIET" = 1 ] || printf '%s==>%s %s\n' "$c_grn" "$c_off" "$*" >&2; }
warn() { printf '%swarning:%s %s\n' "$c_yel" "$c_off" "$*" >&2; }
err()  { printf '%serror:%s %s\n' "$c_red" "$c_off" "$*" >&2; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

need() {
  have "$1" || die "'$1' not found in PATH. $2"
}

check_ffmpeg() {
  need ffmpeg "Install ffmpeg 5.0 or newer (it ships the DFPWM encoder)."
  need ffprobe "It is installed together with ffmpeg."
  local encoders
  encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null)
  if ! printf '%s' "$encoders" | grep -i 'dfpwm' >/dev/null; then
    die "your ffmpeg has no DFPWM encoder. Upgrade to ffmpeg 5.0 or newer."
  fi
}

check_jq() {
  need jq "Install jq (brew install jq / apt install jq)."
}

file_size() { wc -c < "$1" | tr -d ' '; }

# Directory for this run's temporary files, cleaned up on exit.
TMP_ROOT=""
make_tmp_root() {
  mkdir -p "$OUT_DIR" || die "cannot create $OUT_DIR"
  TMP_ROOT=$(mktemp -d "$OUT_DIR/.tmp.XXXXXX") || die "cannot create a temp dir in $OUT_DIR"
  : > "$TMP_ROOT/yt-archive.txt"
  : > "$TMP_ROOT/spotify-archive.txt"
  trap 'rm -rf "$TMP_ROOT"' EXIT
  trap 'rm -rf "$TMP_ROOT"; exit 130' INT TERM
}

# ------------------------------------------------------------- file names --
# CC terminals draw ISO-8859-1 (Latin-1), and a dropped file's name reaches the
# computer as Latin-1 with anything else turned into "?". So names are reduced
# to Latin-1 here: "Beyoncé" keeps its accent, other scripts are transliterated
# where iconv can and dropped otherwise. iconv only transliterates under a
# UTF-8 locale, and which one exists differs between Linux and macOS, so try a
# few and keep the result with the fewest unconvertible characters.
to_latin1() { # utf-8 text -> latin-1 bytes
  local best="" bestq=-1 l out q
  for l in C.UTF-8 en_US.UTF-8 "${LC_ALL:-${LANG:-C}}"; do
    out=$(printf '%s' "$1" | LC_ALL="$l" iconv -f UTF-8 -t ISO-8859-1//TRANSLIT 2>/dev/null) || continue
    q=$(printf '%s' "$out" | LC_ALL=C tr -cd '?' | wc -c | tr -d ' ')
    if [ "$bestq" -lt 0 ] || [ "$q" -lt "$bestq" ]; then best="$out"; bestq="$q"; fi
  done
  if [ "$bestq" -lt 0 ]; then printf '%s' "$1" | LC_ALL=C tr -cd '\040-\176'; else printf '%s' "$best"; fi
}

# One part of a file name, as Latin-1 bytes: no characters CC or common file
# systems refuse ("*:<>?|/\ and control characters), underscores turned into
# spaces (two underscores separate the artist from the title), spaces collapsed.
name_part() { # text max_chars
  to_latin1 "$1" \
    | LC_ALL=C tr -d '\000-\037\177"*:<>?|/\\' \
    | LC_ALL=C sed -e 's/_\{1,\}/ /g' -e 's/[[:space:]]\{1,\}/ /g' -e 's/^[ .]*//' -e 's/ *$//' \
    | LC_ALL=C cut -c1-"$2" \
    | LC_ALL=C sed -e 's/ *$//'
}

# File name for a song: "Artist__Title.dfpwm". The master splits on the double
# underscore, so hyphens anywhere in the artist or the title are kept as they
# are. Without an artist it is "Title.dfpwm", or "__Title.dfpwm" when the
# title itself contains " - " (so it is not read as "Artist - Title").
song_filename() { # artist title fallback
  local a t name
  a=$(name_part "$1" "$ARTIST_MAX")
  t=$(name_part "$2" $((NAME_MAX - 8 - ${#a})))
  [ -n "$t" ] || t=$(name_part "$3" $((NAME_MAX - 8 - ${#a})))
  [ -n "$t" ] || t="Untitled"
  if [ -n "$a" ]; then name="${a}__${t}"
  else
    case "$t" in *" - "*) name="__${t}" ;; *) name="$t" ;; esac
  fi
  printf '%s.dfpwm' "$name" | iconv -f ISO-8859-1 -t UTF-8
}

# ------------------------------------------------------------- drop folders --
DROP_DIR=""; DROP_USED=0; DROP_COUNT=0; NEW_DROPS=""

# Folder from an earlier run (or earlier in this one) that already holds this
# file name, if any.
existing_drop() { # name
  local d
  for d in "$OUT_DIR"/drop-*/; do
    [ -f "$d$1" ] && { printf '%s' "${d%/}"; return 0; }
  done
  return 1
}

# Start a new drop folder numbered after the highest existing one, so folders
# from earlier runs (maybe already uploaded) are never added to.
next_drop() {
  local d n=0 m
  for d in "$OUT_DIR"/drop-*; do
    [ -d "$d" ] || continue
    m=${d##*/drop-}
    case "$m" in ''|*[!0-9]*) continue ;; esac
    m=$((10#$m))
    [ "$m" -gt "$n" ] && n=$m
  done
  DROP_DIR="$OUT_DIR/$(printf 'drop-%03d' $((n + 1)))"
  mkdir -p "$DROP_DIR" || die "cannot create $DROP_DIR"
  DROP_USED=0; DROP_COUNT=0
  NEW_DROPS="$NEW_DROPS
$DROP_DIR"
}

place() { # file bytes name
  if [ -z "$DROP_DIR" ] || [ $((DROP_USED + $2)) -ge "$DROP_BYTES" ] || [ $((DROP_COUNT + 1)) -gt "$DROP_FILES" ]; then
    next_drop
  fi
  mv "$1" "$DROP_DIR/$3" || return 1
  DROP_USED=$((DROP_USED + $2)); DROP_COUNT=$((DROP_COUNT + 1))
}

# ------------------------------------------------------------- conversion --
# Build the ffmpeg -af chain.
audio_filters() {
  local f=""
  if [ "$TRIM" = 1 ]; then
    f="silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.1,areverse,silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.1,areverse"
  fi
  if [ "$NORMALIZE" = 1 ]; then
    f="${f:+$f,}loudnorm=I=${LOUDNESS}:TP=-1.0:LRA=11"
  fi
  if [ -n "$EXTRA_AF" ]; then
    f="${f:+$f,}$EXTRA_AF"
  fi
  printf '%s' "${f:-anull}"
}

to_dfpwm() { # in out
  ffmpeg -hide_banner -loglevel error -nostdin -y -i "$1" -vn -sn -dn \
    -af "$(audio_filters)" -ac 1 -ar "$SAMPLE_RATE" -c:a dfpwm -f dfpwm "$2"
}

max_song_bytes() {
  local by_time=$((MAX_MINUTES * 60 * BYTES_PER_SEC))
  local by_drop=$((DROP_BYTES - 1))
  if [ "$by_time" -lt "$by_drop" ]; then echo "$by_time"; else echo "$by_drop"; fi
}

ADDED=0; SKIPPED=0; FAILED=0

# register <media file> <metadata json: {title, artist, source_key}>
register() {
  local media="$1" meta="$2" key title artist label name where tmpout bytes dur max_bytes
  [ "$INTERRUPTED" = 1 ] && return 0
  key=$(printf '%s' "$meta" | jq -r '.source_key')
  title=$(printf '%s' "$meta" | jq -r '.title // ""')
  artist=$(printf '%s' "$meta" | jq -r '.artist // ""')
  if [ -n "$artist" ]; then label="$artist - $title"; else label="$title"; fi

  name=$(song_filename "$artist" "$title" "Untitled ${key#* }")
  if where=$(existing_drop "$name"); then
    log "  ${c_dim}skip (already in $where):${c_off} $label"
    SKIPPED=$((SKIPPED + 1)); return 0
  fi

  tmpout="$TMP_ROOT/convert.dfpwm"
  if ! to_dfpwm "$media" "$tmpout"; then
    if [ "$INTERRUPTED" = 1 ]; then rm -f "$tmpout"; return 0; fi
    err "ffmpeg failed on: $label"
    FAILED=$((FAILED + 1)); return 1
  fi
  bytes=$(file_size "$tmpout")
  max_bytes=$(max_song_bytes)
  if [ "$bytes" -le 0 ]; then
    err "conversion produced no audio: $label"
    FAILED=$((FAILED + 1)); return 1
  fi
  if [ "$bytes" -gt "$max_bytes" ]; then
    dur=$((bytes / BYTES_PER_SEC))
    warn "skipping '$label': $((dur / 60)):$(printf '%02d' $((dur % 60))) is longer than the ${MAX_MINUTES} min limit (one song must fit one drop)"
    rm -f "$tmpout"
    SKIPPED=$((SKIPPED + 1)); return 0
  fi
  dur=$(( (bytes + BYTES_PER_SEC - 1) / BYTES_PER_SEC ))

  place "$tmpout" "$bytes" "$name" || { FAILED=$((FAILED + 1)); return 1; }
  log "  ${c_grn}+${c_off} $label  ${c_dim}(${DROP_DIR##*/}/$name, $((dur / 60)):$(printf '%02d' $((dur % 60))))${c_off}"
  ADDED=$((ADDED + 1))
}

# -------------------------------------------------------- metadata (jq) --
# yt-dlp info.json -> {title, artist, source_key}
JQ_YTDLP='
def clean:
  gsub("\\s*[\\(\\[](official\\s*)?((music|lyrics?|hd|4k|audio)\\s*)?(video|audio|visuali[sz]er|lyrics?|mv|m/v|hd|hq|4k)(\\s*(video|version))?[\\)\\]]"; ""; "i")
  | gsub("\\s*[\\(\\[](official|lyrics|audio)[\\)\\]]"; ""; "i")
  | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
def nonempty: select(. != null and . != "");
. as $i
| ([ ($i.artists // [] | if type == "array" then join(", ") else . end),
     $i.artist, $i.creator ] | map(nonempty) | first) as $artist
| (($i.uploader // $i.channel // "") | sub(" - Topic$"; "") | sub("VEVO$"; "")) as $up
| (if (($i.track // "") != "") then {title: $i.track, artist: ($artist // $up)}
   elif $artist then {title: ($i.title | clean), artist: $artist}
   elif ($i.title | test(" [-–—] ")) then
     ($i.title | capture("^(?<a>.+?) [-–—] (?<t>.+)$") | {title: (.t | clean), artist: .a})
   else {title: ($i.title | clean), artist: $up} end) as $m
| ($m.artist // "") as $a
| $m
| .title = (if ($a != "") and ($m.title | ascii_downcase | startswith(($a | ascii_downcase) + " - "))
            then $m.title[($a | length) + 3:] else $m.title end)
| . + {
    source_key: ((($i.extractor_key // $i.extractor // "generic") | ascii_downcase) + " " + ($i.id | tostring))
  }'

# ffprobe -show_format json -> {title, artist}
JQ_PROBE='
(.format.tags // {} | with_entries(.key |= ascii_downcase)) as $t
| {title: ($t.title // ""), artist: ($t.artist // $t.album_artist // "")}'

# --------------------------------------------------------------- sources --
add_ytdlp() { # target (url or ytsearch query)
  need yt-dlp "Install it: https://github.com/yt-dlp/yt-dlp#installation"
  local target="$1" dir n info media meta id
  n=$(ls -1 "$TMP_ROOT" | wc -l | tr -d ' ')
  dir="$TMP_ROOT/yt$n"; mkdir -p "$dir"

  info "yt-dlp: $target"
  # shellcheck disable=SC2086
  yt-dlp --ignore-errors --no-overwrites --no-progress --yes-playlist \
    -f "bestaudio/best" \
    --download-archive "$TMP_ROOT/yt-archive.txt" \
    --match-filter "!is_live & duration <=? $((MAX_MINUTES * 60))" \
    --write-info-json --no-write-playlist-metafiles \
    -o "$dir/%(autonumber)s.%(ext)s" \
    ${YTDLP_ARGS:-} \
    "$target" >&2
  [ $? -eq 0 ] || warn "yt-dlp reported errors for '$target' (unavailable items are skipped)"

  for info in "$dir"/*.info.json; do
    [ -e "$info" ] || continue
    id="${info%.info.json}"
    media=""
    for f in "$id".*; do
      case "$f" in *.info.json|*.part|*.ytdl|*.temp.*) continue ;; esac
      [ -f "$f" ] && media="$f" && break
    done
    if [ -z "$media" ]; then
      FAILED=$((FAILED + 1)); warn "no audio downloaded for $(jq -r '.title' "$info")"; continue
    fi
    meta=$(jq -c "$JQ_YTDLP" "$info") || { FAILED=$((FAILED + 1)); continue; }
    register "$media" "$meta"
    rm -f "$media"
  done
}

add_spotify() { # url
  need spotdl "Install it: pipx install spotdl (or pip install spotdl)."
  local target="$1" dir n rec sid media meta
  n=$(ls -1 "$TMP_ROOT" | wc -l | tr -d ' ')
  dir="$TMP_ROOT/sp$n"; mkdir -p "$dir"

  info "spotdl: $target"
  # shellcheck disable=SC2086
  spotdl download "$target" \
    --output "$dir/{track-id}.{output-ext}" \
    --format opus --bitrate disable --skip-album-art \
    --archive "$TMP_ROOT/spotify-archive.txt" \
    --save-file "$dir/songs.spotdl" \
    --print-errors \
    ${SPOTDL_ARGS:-} >&2
  [ $? -eq 0 ] || warn "spotdl reported errors for '$target'"
  [ -f "$dir/songs.spotdl" ] || { warn "spotdl returned no songs for '$target'"; return 0; }

  while IFS= read -r rec; do
    sid=$(printf '%s' "$rec" | jq -r '.song_id')
    media=""
    for f in "$dir/$sid".*; do [ -f "$f" ] && media="$f" && break; done
    if [ -z "$media" ]; then
      FAILED=$((FAILED + 1)); warn "spotdl could not find audio for $(printf '%s' "$rec" | jq -r '.artist + " - " + .name')"; continue
    fi
    meta=$(printf '%s' "$rec" | jq -c '{
      title: .name,
      artist: ((.artists // [.artist]) | join(", ")),
      source_key: ("spotify " + .song_id)
    }')
    register "$media" "$meta"
    rm -f "$media"
  done < <(jq -c '.[]' "$dir/songs.spotdl")
}

add_local() { # audio file
  local file="$1" base meta key sum
  base=$(basename "$file"); base="${base%.*}"
  sum=$(cksum < "$file" | awk '{print $1 "-" $2}')
  key="local $sum"
  meta=$(ffprobe -v quiet -print_format json -show_format "$file" | jq -c "$JQ_PROBE") || meta='{}'
  meta=$(printf '%s' "$meta" | jq -c --arg base "$base" --arg key "$key" '
    (if .title == null or .title == "" then
       (if ($base | test(" - ")) then ($base | capture("^(?<a>.+?) - (?<t>.+)$") | {title: .t, artist: .a})
        else {title: $base, artist: ""} end)
     else {title: .title, artist: (.artist // "")} end) as $tt
    | {title: $tt.title, artist: $tt.artist, source_key: $key}')
  register "$file" "$meta"
}

is_audio_file() {
  case "$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" in
    *.mp3|*.m4a|*.aac|*.ogg|*.oga|*.opus|*.flac|*.wav|*.wma|*.webm|*.mka|*.mp4|*.aiff|*.aif|*.alac) return 0 ;;
  esac
  return 1
}

add_one() { # input
  local in="$1" line
  case "$in" in
    ""|\#*) return 0 ;;
    *open.spotify.com/*|spotify:*)
      add_spotify "$in" ;;
    http://*|https://*|ytsearch*:*|ytmsearch*:*|scsearch*:*)
      add_ytdlp "$in" ;;
    *)
      if [ -d "$in" ]; then
        info "folder: $in"
        while IFS= read -r line; do
          is_audio_file "$line" && add_local "$line"
        done < <(find "$in" -type f | LC_ALL=C sort)
      elif [ -f "$in" ] && is_audio_file "$in"; then
        add_local "$in"
      elif [ -f "$in" ]; then
        info "list: $in"
        while IFS= read -r line || [ -n "$line" ]; do
          line=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d '\r')
          add_one "$line"
        done < "$in"
      else
        add_ytdlp "${SEARCH_PREFIX}${in}"
      fi ;;
  esac
}

prepare() {
  check_jq; check_ffmpeg
  make_tmp_root
}

summary() {
  local d n mb
  info "converted $ADDED, skipped $SKIPPED, failed $FAILED"
  if [ -n "$NEW_DROPS" ]; then
    log "New drop folders:"
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      n=$(ls -1 "$d" | wc -l | tr -d ' ')
      mb=$(cat "$d"/* | wc -c | awk '{printf "%.1f", $1 / 1000000}')
      log "  $d  ($n songs, $mb MB)"
    done <<DROPS
$NEW_DROPS
DROPS
    log "For each folder: right-click the jukebox master, select all the FILES inside the"
    log "folder (not the folder itself) and drag them onto its screen. The master puts them on"
    log "floppies and skips songs it already has. Delete the folders once they are uploaded."
  fi
}

convert_all() {
  [ $# -gt 0 ] || die "nothing to convert. Give a URL, search terms, a file, a folder or a .txt list."
  local in
  for in in "$@"; do
    case "$in" in -*) die "'$in' looks like an option; put options before the inputs (see -h)" ;; esac
  done
  prepare
  for in in "$@"; do add_one "$in"; done
  summary
  [ "$FAILED" -eq 0 ]
}

# ------------------------------------------------------------ interactive --
# A prompt that takes one input per line, for longer sessions. Songs from all
# lines share the drop folders, so they fill up as you go.
interactive_help() {
  cat >&2 <<HELP
Enter one thing per line, the same inputs as on the command line:
  a YouTube or Spotify link (video, playlist, album, track)
  search terms, like: daft punk one more time
  an audio file, a folder of them, or a .txt list (paths can be dragged in)
Commands:
  status    what has been converted so far
  help      this text
  quit      finish and list the drop folders (or Ctrl-D, or Ctrl-C at the prompt)
Ctrl-C while a song or playlist is being converted stops it and returns to the prompt.
HELP
}

# Undo what a terminal adds to a dragged-in path: surrounding quotes, or
# backslashes before spaces and other characters. Also expand a leading ~/.
unquote_input() {
  local s="$1"
  case "$s" in
    \"*\") s="${s#\"}"; s="${s%\"}" ;;
    \'*\') s="${s#\'}"; s="${s%\'}" ;;
    *\\*) [ -e "$(printf '%s' "$s" | sed 's/\\\(.\)/\1/g')" ] && s=$(printf '%s' "$s" | sed 's/\\\(.\)/\1/g') ;;
  esac
  case "$s" in \~/*) s="$HOME/${s#\~/}" ;; esac
  printf '%s' "$s"
}

interactive_finish() {
  summary
  [ "$FAILED" -eq 0 ]
  exit
}

interactive() {
  local line before_a before_s before_f
  prepare
  printf '%sccm-convert %s%s: songs go to %s\n' "$c_grn" "$VERSION" "$c_off" "$OUT_DIR" >&2
  printf 'Paste a link, type search terms or a path. "help" for more, "quit" or Ctrl-D to finish.\n' >&2
  while :; do
    # Ctrl-C at the prompt finishes, like quit.
    trap 'printf "\n" >&2; interactive_finish' INT
    INTERRUPTED=0
    if ! IFS= read -r -e -p "ccm> " line; then
      printf '\n' >&2; break
    fi
    line=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [ -n "$line" ] || continue
    history -s -- "$line" 2>/dev/null
    case "$line" in
      quit|exit|q|:q) break ;;
      help|\?|:h) interactive_help; continue ;;
      status) info "converted $ADDED, skipped $SKIPPED, failed $FAILED so far"; continue ;;
      -*) err "options go on the command line, before starting: ccm-convert $line"; continue ;;
    esac
    # Ctrl-C while working: the download or ffmpeg gets the signal too and
    # stops, the rest of this input is skipped, and the prompt comes back.
    trap 'INTERRUPTED=1' INT
    before_a=$ADDED; before_s=$SKIPPED; before_f=$FAILED
    add_one "$(unquote_input "$line")"
    if [ "$INTERRUPTED" = 1 ]; then
      warn "interrupted; anything already converted is kept"
    fi
    info "$((ADDED - before_a)) converted, $((SKIPPED - before_s)) skipped, $((FAILED - before_f)) failed"
  done
  interactive_finish
}

# ------------------------------------------------------------------ main --
usage() {
  cat <<USAGE
ccm-convert $VERSION: YouTube / Spotify / local audio -> DFPWM for CC:Tweaked

Usage:
  $0 [options] <input>...
  $0 [options]                 with no inputs in a terminal: interactive prompt

Inputs (mix freely):
  https://www.youtube.com/watch?v=...     video, or a playlist / channel URL
  https://music.youtube.com/playlist?...  (any site yt-dlp supports works)
  https://open.spotify.com/track|album|playlist/...   via spotdl
  "artist - song name"                    searches YouTube, takes the top hit
  song.mp3 / some-folder/                 local audio files
  songs.txt                               one input per line, # for comments

Options:
  -o, --out DIR          where drop folders go (default: ./upload, or \$CCM_OUT)
      --no-normalize     keep original loudness (default: normalise to ${LOUDNESS} LUFS)
      --loudness LUFS    loudness target (default: ${LOUDNESS})
      --trim             strip silence at the start and end of each song
      --af FILTER        extra ffmpeg audio filter, e.g. "highpass=f=60"
      --max-minutes N    skip songs longer than N minutes (default: ${MAX_MINUTES})
      --search-prefix P  yt-dlp search used for plain-text inputs (default: ${SEARCH_PREFIX})
      --drop-bytes N     max bytes per drop folder, exclusive (default: ${DROP_BYTES})
      --drop-files N     max files per drop folder (default: ${DROP_FILES})
  -i, --interactive      read inputs at a prompt, one per line (the default
                         when there are no inputs and stdin is a terminal)
  -q, --quiet            less output
  -h, --help             this help

Environment:
  YTDLP_ARGS    extra arguments for yt-dlp   (e.g. "--cookies-from-browser firefox")
  SPOTDL_ARGS   extra arguments for spotdl   (e.g. "--client-id X --client-secret Y")

Output:
  upload/drop-NNN/Artist__Title.dfpwm   48 kHz mono DFPWM, 6000 bytes per second.
      Each run starts new drop folders. A song whose file is already in one of
      the drop folders is skipped; delete uploaded folders whenever you like.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--out)          OUT_DIR="${2:?}"; shift 2 ;;
    --out=*)           OUT_DIR="${1#*=}"; shift ;;
    --no-normalize)    NORMALIZE=0; shift ;;
    --loudness)        LOUDNESS="${2:?}"; shift 2 ;;
    --trim)            TRIM=1; shift ;;
    --af)              EXTRA_AF="${2:?}"; shift 2 ;;
    --max-minutes)     MAX_MINUTES="${2:?}"; shift 2 ;;
    --search-prefix)   SEARCH_PREFIX="${2:?}"; shift 2 ;;
    --drop-bytes)      DROP_BYTES="${2:?}"; shift 2 ;;
    --drop-files)      DROP_FILES="${2:?}"; shift 2 ;;
    -i|--interactive)  INTERACTIVE=1; shift ;;
    -q|--quiet)        QUIET=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    --version)         echo "$VERSION"; exit 0 ;;
    --)                shift; break ;;
    -*)                die "unknown option: $1 (see -h)" ;;
    *)                 break ;;
  esac
done

for n in "$MAX_MINUTES" "$DROP_BYTES" "$DROP_FILES"; do
  case "$n" in ''|*[!0-9]*) die "expected a whole number, got '$n'" ;; esac
done

if [ "$INTERACTIVE" = 1 ] || { [ $# -eq 0 ] && [ -t 0 ]; }; then
  [ $# -eq 0 ] || die "give inputs on the command line or at the prompt, not both"
  interactive
fi
if [ $# -eq 0 ]; then usage; exit 1; fi
convert_all "$@"
