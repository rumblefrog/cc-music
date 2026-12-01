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

VERSION="2.1.1"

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
JOBS=4                      # songs downloaded and converted at the same time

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
  trap 'stop_workers; rm -rf "$TMP_ROOT"' EXIT
  trap 'trap - INT TERM; stop_workers; rm -rf "$TMP_ROOT"; exit 130' INT TERM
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
TAB=$(printf '\t')
US=$(printf '\037')         # field separator in results files; unlike a tab, empty fields survive read

# ------------------------------------------------------------------ worker --
# Songs are downloaded and converted by background workers, up to --jobs at a
# time (see "tasks" below). A worker never touches the drop folders: it leaves
# each finished song in its own temp folder and writes one line per song to
# <workdir>/results. The main process then files the songs into drop folders
# one at a time, so drop sizes, numbering and duplicate checks stay exact.

# result <workdir> <status> <label> [name] [file] [bytes] [detail]
#   ok    converted to <file>, to be filed as <name>
#   skip  already in drop folder <detail>
#   long  longer than --max-minutes (<detail> is the length)
#   gone  nothing downloaded (<detail> says why)
#   fail  conversion failed (<detail> says why)
result() {
  local w="$1" st="$2" label
  label=$(printf '%s' "$3" | tr '\037\n\r' '   ')
  printf '%s\037%s\037%s\037%s\037%s\037%s\n' "$st" "$label" "${4:-}" "${5:-}" "${6:-0}" \
    "$(printf '%s' "${7:-}" | tr '\037\n\r' '   ')" >> "$w/results"
}

# convert_one <workdir> <media file> <metadata json: {title, artist, source_key}>
convert_one() {
  local w="$1" media="$2" meta="$3" key title artist label name where out bytes dur max_bytes
  key=$(printf '%s' "$meta" | jq -r '.source_key')
  title=$(printf '%s' "$meta" | jq -r '.title // ""')
  artist=$(printf '%s' "$meta" | jq -r '.artist // ""')
  if [ -n "$artist" ]; then label="$artist - $title"; else label="$title"; fi

  name=$(song_filename "$artist" "$title" "Untitled ${key#* }")
  # Saves converting a song an earlier run already made. The main process
  # checks again before filing, which also catches duplicates within this run.
  if where=$(existing_drop "$name"); then
    result "$w" skip "$label" "$name" "" 0 "$where"; return 0
  fi

  out=$(mktemp "$w/song.XXXXXX") || { result "$w" fail "$label" "" "" 0 "cannot create a temp file"; return 1; }
  if ! to_dfpwm "$media" "$out" 2> "$w/ffmpeg.err"; then
    result "$w" fail "$label" "" "" 0 "ffmpeg failed: $(tail -n 1 "$w/ffmpeg.err")"
    rm -f "$out"; return 1
  fi
  bytes=$(file_size "$out")
  max_bytes=$(max_song_bytes)
  if [ "$bytes" -le 0 ]; then
    result "$w" fail "$label" "" "" 0 "conversion produced no audio"
    rm -f "$out"; return 1
  fi
  if [ "$bytes" -gt "$max_bytes" ]; then
    dur=$((bytes / BYTES_PER_SEC))
    result "$w" long "$label" "" "" 0 "$((dur / 60)):$(printf '%02d' $((dur % 60)))"
    rm -f "$out"; return 0
  fi
  result "$w" ok "$label" "$name" "$out" "$bytes"
}

# fetch_ytdlp <workdir> <url> [extra yt-dlp args]: download and convert every
# song yt-dlp finds there (one, or a whole playlist that wasn't split up).
fetch_ytdlp() {
  local w="$1" target="$2" info id media meta got=0 rc reason f
  shift 2
  mkdir -p "$w/dl"
  # shellcheck disable=SC2086
  yt-dlp --ignore-errors --no-overwrites --no-progress --yes-playlist \
    -f "bestaudio/best" \
    --download-archive "$TMP_ROOT/yt-archive.txt" \
    --match-filter "!is_live & duration <=? $((MAX_MINUTES * 60))" \
    --write-info-json --no-write-playlist-metafiles \
    -o "$w/dl/%(autonumber)s.%(ext)s" \
    "$@" ${YTDLP_ARGS:-} \
    "$target" > "$w/yt-dlp.log" 2>&1
  rc=$?

  for info in "$w/dl"/*.info.json; do
    [ -e "$info" ] || continue
    got=1
    id="${info%.info.json}"
    media=""
    for f in "$id".*; do
      case "$f" in *.info.json|*.part|*.ytdl|*.temp.*) continue ;; esac
      [ -f "$f" ] && media="$f" && break
    done
    if [ -z "$media" ]; then
      result "$w" gone "$(jq -r '.title' "$info")" "" "" 0 "no audio downloaded"; continue
    fi
    if meta=$(jq -c "$JQ_YTDLP" "$info"); then
      convert_one "$w" "$media" "$meta"
    else
      result "$w" fail "$(jq -r '.title // "?"' "$info")" "" "" 0 "unreadable metadata"
    fi
    rm -f "$media"
  done

  if [ "$got" = 0 ] || [ "$rc" -ne 0 ]; then
    reason=$(grep '^ERROR:' "$w/yt-dlp.log" | tail -n 1 | sed 's/^ERROR: *//')
    if [ -z "$reason" ] && [ "$got" = 0 ]; then
      if grep -q 'has already been recorded in the archive\|already in archive' "$w/yt-dlp.log"; then
        result "$w" dup "$target"; return 0
      fi
      reason=$(grep -o 'does not pass filter.*' "$w/yt-dlp.log" | tail -n 1)
    fi
    if [ "$got" = 0 ]; then
      result "$w" gone "$target" "" "" 0 "${reason:-yt-dlp found nothing to download}"
    elif [ -n "$reason" ]; then
      result "$w" gone "some of $target" "" "" 0 "$reason"
    fi
  fi
}

# local_meta <file> <known metadata json or empty> -> {title, artist, source_key}
local_meta() {
  local file="$1" base meta key sum
  if [ -n "$2" ]; then printf '%s' "$2"; return 0; fi
  base=$(basename "$file"); base="${base%.*}"
  sum=$(cksum < "$file" | awk '{print $1 "-" $2}')
  key="local $sum"
  meta=$(ffprobe -v quiet -print_format json -show_format -show_streams -select_streams a:0 "$file" \
    | jq -c "$JQ_PROBE") || meta='{}'
  printf '%s' "$meta" | jq -c --arg base "$base" --arg key "$key" '
    (if .title == null or .title == "" then
       (if ($base | test(" - ")) then ($base | capture("^(?<a>.+?) - (?<t>.+)$") | {title: .t, artist: .a})
        else {title: $base, artist: ""} end)
     else {title: .title, artist: (.artist // "")} end) as $tt
    | {title: $tt.title, artist: $tt.artist, source_key: $key}'
}

# work <n> <kind> <a> <b>: run task n (see add_task) in $TMP_ROOT/w<n>.
work() {
  local w="$TMP_ROOT/w$1" kind="$2" a="$3" b="$4"
  case "$kind" in
    yt)      fetch_ytdlp "$w" "$a" ;;
    ytitem)  fetch_ytdlp "$w" "$b" --playlist-items "$a" ;;
    file)    convert_one "$w" "$a" "$(local_meta "$a" "$b")" ;;
    tmpfile) convert_one "$w" "$a" "$(local_meta "$a" "$b")"; rm -f "$a" ;;
  esac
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
# Ogg and Opus files (what spotdl writes) keep their tags on the audio stream,
# other formats on the container, so both are read. Several artists come as
# "A;B".
JQ_PROBE='
((.streams[0].tags // {}) + (.format.tags // {}) | with_entries(.key |= ascii_downcase)) as $t
| {title: ($t.title // ""),
   artist: (($t.artist // $t.artists // $t.album_artist // "") | gsub("\\s*;\\s*"; ", "))}'

# ------------------------------------------------------------------- tasks --
# Every input is first turned into tasks, one line each in $TMP_ROOT/tasks:
#   yt      <url>              yt-dlp download: one song, or a whole playlist
#   ytitem  <index> <url>      song number <index> of the playlist at <url>
#   file    <path> [meta]      a local audio file
#   tmpfile <path> [meta]      a file spotdl downloaded, deleted once converted
# Playlists are split into one task per song so that --jobs of them can be
# downloaded and converted at the same time.
TASKS=0
add_task() { # kind a [b]
  TASKS=$((TASKS + 1))
  printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$TMP_ROOT/tasks"
}

# URLs that are one video for sure, so there is no playlist to list first.
single_video() {
  case "$1" in *list=*) return 1 ;; esac
  case "$1" in
    *youtube.com/watch\?*|*youtu.be/*|*youtube.com/shorts/*) return 0 ;;
    ytsearch1:*|ytmsearch1:*|scsearch1:*) return 0 ;;
  esac
  return 1
}

expand_ytdlp() { # target
  need yt-dlp "Install it: https://github.com/yt-dlp/yt-dlp#installation"
  local target="$1" list kind arg n=0
  if [ "$JOBS" -le 1 ] || single_video "$target"; then add_task yt "$target"; return 0; fi

  info "yt-dlp: listing $target"
  # One line per song: "url <url>" when the playlist gives a link to it,
  # otherwise "idx <n>" to have yt-dlp pick song n from the playlist itself.
  # shellcheck disable=SC2086
  list=$(yt-dlp --flat-playlist --yes-playlist -J ${YTDLP_ARGS:-} "$target" 2> "$TMP_ROOT/list.err" | jq -r '
    if ._type == "playlist" then
      (.entries // []) | to_entries[] | select(.value != null)
      | if ((.value.url // "") | test("^https?://")) then "url\t" + .value.url
        else "idx\t" + ((.key + 1) | tostring) end
    else "single" end' 2>/dev/null)
  if [ -z "$list" ] || [ "$list" = single ]; then
    [ -n "$list" ] || grep '^ERROR:' "$TMP_ROOT/list.err" | tail -n 1 >&2
    add_task yt "$target"; return 0
  fi
  while IFS="$TAB" read -r kind arg; do
    case "$kind" in
      url) add_task yt "$arg"; n=$((n + 1)) ;;
      idx) add_task ytitem "$arg" "$target"; n=$((n + 1)) ;;
    esac
  done <<LIST
$list
LIST
  log "  $n songs"
}

# spotdl downloads the songs itself (--jobs at a time); converting them is
# left to the workers.
expand_spotify() { # url
  need spotdl "Install it: pipx install spotdl (or pip install spotdl)."
  local target="$1" dir n rec sid media meta
  n=$(ls -1 "$TMP_ROOT" | wc -l | tr -d ' ')
  dir="$TMP_ROOT/sp$n"; mkdir -p "$dir"
  dir=$(cd "$dir" && pwd) || die "cannot use $dir"

  info "spotdl: $target"
  # spotdl "cleans" every folder name in --output by stripping leading dots,
  # so "upload/.tmp.X/sp1/..." would land in "upload/tmp.X/sp1/". Run it from
  # inside the folder and give it a bare file name instead.
  # shellcheck disable=SC2086
  (cd "$dir" && spotdl download "$target" \
    --output "{track-id}.{output-ext}" \
    --format opus --bitrate disable --skip-album-art \
    --threads "$JOBS" \
    --archive "$dir/../spotify-archive.txt" \
    --save-file "$dir/songs.spotdl" \
    --print-errors \
    ${SPOTDL_ARGS:-} >&2)
  [ -f "$dir/songs.spotdl" ] || { warn "spotdl returned no songs for '$target'"; return 0; }

  while IFS= read -r rec; do
    sid=$(printf '%s' "$rec" | jq -r '.song_id')
    media=""
    for f in "$dir/$sid".*; do [ -f "$f" ] && media="$f" && break; done
    if [ -z "$media" ]; then
      # spotdl already printed why (no match on YouTube Music, download error).
      SKIPPED=$((SKIPPED + 1))
      warn "not downloaded: $(printf '%s' "$rec" | jq -r '.artist + " - " + .name') (spotdl found no audio)"
      continue
    fi
    meta=$(printf '%s' "$rec" | jq -c '{
      title: .name,
      artist: ((.artists // [.artist]) | join(", ")),
      source_key: ("spotify " + .song_id)
    }')
    add_task tmpfile "$media" "$meta"
  done < <(jq -c '.[]' "$dir/songs.spotdl")
}

is_audio_file() {
  case "$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" in
    *.mp3|*.m4a|*.aac|*.ogg|*.oga|*.opus|*.flac|*.wav|*.wma|*.webm|*.mka|*.mp4|*.aiff|*.aif|*.alac) return 0 ;;
  esac
  return 1
}

expand_one() { # input
  local in="$1" line
  case "$in" in
    ""|\#*) return 0 ;;
    *open.spotify.com/*|spotify:*)
      expand_spotify "$in" ;;
    http://*|https://*|ytsearch*:*|ytmsearch*:*|scsearch*:*)
      expand_ytdlp "$in" ;;
    *)
      if [ -d "$in" ]; then
        info "folder: $in"
        while IFS= read -r line; do
          is_audio_file "$line" && add_task file "$line"
        done < <(find "$in" -type f | LC_ALL=C sort)
      elif [ -f "$in" ] && is_audio_file "$in"; then
        add_task file "$in"
      elif [ -f "$in" ]; then
        info "list: $in"
        while IFS= read -r line || [ -n "$line" ]; do
          line=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d '\r')
          expand_one "$line"
        done < "$in"
      else
        expand_ytdlp "${SEARCH_PREFIX}${in}"
      fi ;;
  esac
}

# -------------------------------------------------------------------- pool --
RUNNING=""     # "task:pid" for each worker still running
DONE=0

# File the songs task <n> made into drop folders and report them.
collect() { # n
  local w="$TMP_ROOT/w$1" st label name file bytes detail where dur pre=""
  DONE=$((DONE + 1))
  [ "$TASKS" -gt 1 ] && pre="[$(printf "%${#TASKS}d" "$DONE")/$TASKS] "
  if [ ! -f "$w/results" ]; then
    err "${pre}a worker stopped without a result"; FAILED=$((FAILED + 1))
  else
    while IFS="$US" read -r st label name file bytes detail; do
      case "$st" in
        ok)
          if where=$(existing_drop "$name"); then
            log "  ${pre}${c_dim}skip (already in $where):${c_off} $label"
            SKIPPED=$((SKIPPED + 1))
          elif place "$file" "$bytes" "$name"; then
            dur=$(( (bytes + BYTES_PER_SEC - 1) / BYTES_PER_SEC ))
            log "  ${pre}${c_grn}+${c_off} $label  ${c_dim}(${DROP_DIR##*/}/$name, $((dur / 60)):$(printf '%02d' $((dur % 60))))${c_off}"
            ADDED=$((ADDED + 1))
          else
            err "${pre}could not move '$label' into a drop folder"; FAILED=$((FAILED + 1))
          fi ;;
        skip) log "  ${pre}${c_dim}skip (already in $detail):${c_off} $label"; SKIPPED=$((SKIPPED + 1)) ;;
        dup)  log "  ${pre}${c_dim}skip (already downloaded in this run):${c_off} $label"; SKIPPED=$((SKIPPED + 1)) ;;
        long) warn "${pre}skipping '$label': $detail is longer than the ${MAX_MINUTES} min limit (one song must fit one drop)"
              SKIPPED=$((SKIPPED + 1)) ;;
        gone) warn "${pre}not downloaded: $label ($detail)"; SKIPPED=$((SKIPPED + 1)) ;;
        *)    err "${pre}$detail: $label"; FAILED=$((FAILED + 1)) ;;
      esac
    done < "$w/results"
  fi
  rm -rf "$w"
}

# Wait until at least one worker has finished, and collect it.
reap() {
  local t still found=0
  while [ -n "$RUNNING" ]; do
    still=""
    for t in $RUNNING; do
      if [ -f "$TMP_ROOT/w${t%%:*}.done" ]; then
        wait "${t#*:}" 2>/dev/null
        rm -f "$TMP_ROOT/w${t%%:*}.done"
        collect "${t%%:*}"; found=1
      else
        still="$still $t"
      fi
    done
    RUNNING="${still# }"
    [ "$found" = 1 ] && return 0
    sleep 0.2
  done
}

running_count() {
  # shellcheck disable=SC2086
  set -- $RUNNING; echo $#
}

# Stop every worker, including the yt-dlp or ffmpeg it is running. Each worker
# is in its own process group (set -m below), so killing the group gets them all.
stop_workers() {
  local t
  for t in $RUNNING; do kill -TERM -- "-${t#*:}" 2>/dev/null; done
  for t in $RUNNING; do wait "${t#*:}" 2>/dev/null; done
  RUNNING=""
}

run_tasks() {
  local n=0 kind a b
  [ -s "$TMP_ROOT/tasks" ] || return 0
  set -m    # workers get their own process groups (for stop_workers)
  while IFS="$TAB" read -r kind a b <&3; do
    n=$((n + 1))
    while [ "$(running_count)" -ge "$JOBS" ]; do reap; done
    mkdir -p "$TMP_ROOT/w$n"
    # set +m: inside the worker, yt-dlp and ffmpeg stay in the worker's group.
    ( set +m; (work "$n" "$kind" "$a" "$b"); : > "$TMP_ROOT/w$n.done" ) < /dev/null &
    RUNNING="${RUNNING:+$RUNNING }$n:$!"
  done 3< "$TMP_ROOT/tasks"
  while [ -n "$RUNNING" ]; do reap; done
  set +m
}

convert_all() {
  [ $# -gt 0 ] || die "nothing to convert. Give a URL, search terms, a file, a folder or a .txt list."
  local in d n mb
  for in in "$@"; do
    case "$in" in -*) die "'$in' looks like an option; put options before the inputs (see -h)" ;; esac
  done
  check_jq; check_ffmpeg
  make_tmp_root
  for in in "$@"; do expand_one "$in"; done
  if [ "$TASKS" -gt 1 ] && [ "$JOBS" -gt 1 ]; then
    info "converting $TASKS songs, $JOBS at a time"
  fi
  run_tasks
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
  [ "$FAILED" -eq 0 ]
}

# ------------------------------------------------------------------ main --
usage() {
  cat <<USAGE
ccm-convert $VERSION: YouTube / Spotify / local audio -> DFPWM for CC:Tweaked

Usage:
  $0 [options] <input>...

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
  -j, --jobs N           songs to download and convert at the same time
                         (default: ${JOBS}; 1 does one song at a time)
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
    -j|--jobs)         JOBS="${2:?}"; shift 2 ;;
    --jobs=*)          JOBS="${1#*=}"; shift ;;
    -j[0-9]*)          JOBS="${1#-j}"; shift ;;
    -q|--quiet)        QUIET=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    --version)         echo "$VERSION"; exit 0 ;;
    --)                shift; break ;;
    -*)                die "unknown option: $1 (see -h)" ;;
    *)                 break ;;
  esac
done

for n in "$MAX_MINUTES" "$DROP_BYTES" "$DROP_FILES" "$JOBS"; do
  case "$n" in ''|*[!0-9]*) die "expected a whole number, got '$n'" ;; esac
done
[ "$JOBS" -ge 1 ] || die "--jobs must be at least 1"

if [ $# -eq 0 ]; then usage; exit 1; fi
convert_all "$@"
