#!/usr/bin/env bash
# ccm-convert.sh: turn YouTube / Spotify / local audio into DFPWM files for
# CC:Tweaked speakers, keep a library index, and pack the songs into
# floppy-sized, upload-sized batches.
#
#   ./ccm-convert.sh add  <url|search terms|file|dir|list.txt>...
#   ./ccm-convert.sh pack
#   ./ccm-convert.sh list
#
# Run with -h for all options. Works with bash 3.2+ (macOS default bash).

set -uo pipefail

VERSION="1.0.0"

# ---------------------------------------------------------------- defaults --
OUT_DIR="${CCM_OUT:-./library}"
NORMALIZE=1                 # loudness-normalise so songs play at similar volume
LOUDNESS="-14"              # target integrated loudness (LUFS)
TRIM=0                      # trim leading/trailing silence
EXTRA_AF=""                 # extra ffmpeg audio filter, appended
MAX_MINUTES=44              # longer songs are skipped (cannot fit one upload)
BATCH_BYTES=15900000        # one drag-and-drop must stay strictly below upload_max_size
BATCH_FILES=32              # CC:Tweaked accepts at most 32 files per drop
DISK_BYTES=67108864         # floppy capacity on this server (64 MiB)
DISK_RESERVE=262144         # headroom left free on every disk (256 KiB)
MANIFEST_SLACK=512          # bytes budgeted per song for its manifest entry
CC_MIN_FILE=500             # CC charges at least 500 bytes per file
SLUG_MAX=48                 # max length of a song id / filename stem
SEARCH_PREFIX="ytsearch1:"  # how bare search terms are resolved
QUIET=0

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
  trap 'rm -rf "$TMP_ROOT"' EXIT
  trap 'rm -rf "$TMP_ROOT"; exit 130' INT TERM
}

LIB=""; SONGS_DIR=""
init_library() {
  LIB="$OUT_DIR/library.json"
  SONGS_DIR="$OUT_DIR/songs"
  mkdir -p "$SONGS_DIR" || die "cannot create $SONGS_DIR"
  [ -f "$LIB" ] || printf '[]\n' > "$LIB"
  jq -e 'type == "array"' "$LIB" >/dev/null 2>&1 || die "$LIB is not a JSON array; fix or remove it."
}

# Lowercase ASCII slug: "Daft Punk - One More Time" -> "daft-punk-one-more-time".
# iconv only transliterates (é -> e) under a UTF-8 locale, and which UTF-8
# locale exists differs between Linux and macOS, so try a few and keep the
# result with the fewest unconvertible characters.
to_ascii() {
  local best="" bestq=-1 l out q
  for l in C.UTF-8 en_US.UTF-8 "${LC_ALL:-${LANG:-C}}"; do
    out=$(printf '%s' "$1" | LC_ALL="$l" iconv -f UTF-8 -t ASCII//TRANSLIT 2>/dev/null) || continue
    q=$(printf '%s' "$out" | tr -cd '?' | wc -c | tr -d ' ')
    if [ "$bestq" -lt 0 ] || [ "$q" -lt "$bestq" ]; then best="$out"; bestq="$q"; fi
  done
  if [ "$bestq" -lt 0 ]; then printf '%s' "$1"; else printf '%s' "$best"; fi
}

slugify() {
  local s
  s=$(to_ascii "$1")
  s=$(printf '%s' "$s" | LC_ALL=C tr '[:upper:]' '[:lower:]' \
        | LC_ALL=C sed -e 's/&/ and /g' -e "s/['\`\"^~]//g" -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-*//' -e 's/-*$//')
  s=$(printf '%s' "$s" | cut -c1-"$SLUG_MAX" | sed -e 's/-*$//')
  printf '%s' "$s"
}

# Pick an id that is not used by any library entry or file on disk.
unique_id() {
  local base="$1" cand n=2 suffix
  [ -n "$base" ] || base="song"
  cand="$base"
  while [ -e "$SONGS_DIR/$cand.dfpwm" ] || jq -e --arg id "$cand" 'any(.[]; .id == $id)' "$LIB" >/dev/null; do
    suffix="-$n"
    cand="$(printf '%s' "$base" | cut -c1-$((SLUG_MAX - ${#suffix})) | sed -e 's/-*$//')$suffix"
    n=$((n + 1))
  done
  printf '%s' "$cand"
}

already_have() { # source_key
  jq -e --arg k "$1" 'any(.[]; .source_key == $k)' "$LIB" >/dev/null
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

ADDED=0; SKIPPED=0; FAILED=0

# register <media file> <metadata json: {title, artist, album, source, source_key}>
register() {
  local media="$1" meta="$2" key title artist label tmpout bytes dur id max_bytes
  key=$(printf '%s' "$meta" | jq -r '.source_key')
  title=$(printf '%s' "$meta" | jq -r '.title // ""')
  artist=$(printf '%s' "$meta" | jq -r '.artist // ""')
  if [ -n "$artist" ]; then label="$artist - $title"; else label="$title"; fi

  if already_have "$key"; then
    log "  ${c_dim}skip (already in library):${c_off} $label"
    SKIPPED=$((SKIPPED + 1)); return 0
  fi

  tmpout="$TMP_ROOT/convert.dfpwm"
  if ! to_dfpwm "$media" "$tmpout"; then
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
    warn "skipping '$label': $((dur / 60)):$(printf '%02d' $((dur % 60))) is longer than the ${MAX_MINUTES} min limit (one song must fit one upload)"
    SKIPPED=$((SKIPPED + 1)); return 0
  fi
  dur=$(( (bytes + BYTES_PER_SEC - 1) / BYTES_PER_SEC ))

  if [ -n "$artist" ]; then id=$(slugify "$artist-$title"); else id=$(slugify "$title"); fi
  [ -n "$id" ] || id=$(slugify "$(printf '%s' "$key" | sed 's/^[^ ]* //')")
  id=$(unique_id "$id")

  mv "$tmpout" "$SONGS_DIR/$id.dfpwm" || { FAILED=$((FAILED + 1)); return 1; }

  jq --argjson m "$meta" --arg id "$id" --argjson bytes "$bytes" --argjson dur "$dur" \
     --arg added "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    . + [{
      id: $id,
      file: ($id + ".dfpwm"),
      title: ($m.title // $id),
      artist: ($m.artist // ""),
      album: ($m.album // ""),
      duration: $dur,
      bytes: $bytes,
      source: ($m.source // ""),
      source_key: $m.source_key,
      added: $added,
      disk: null,
      batch: null
    }]' "$LIB" > "$LIB.new" && mv "$LIB.new" "$LIB" || die "failed to update $LIB"

  log "  ${c_grn}+${c_off} $label  ${c_dim}($id.dfpwm, $((dur / 60)):$(printf '%02d' $((dur % 60))))${c_off}"
  ADDED=$((ADDED + 1))
}

max_song_bytes() {
  local by_time=$((MAX_MINUTES * 60 * BYTES_PER_SEC))
  local by_batch=$((BATCH_BYTES - MANIFEST_SLACK - 1))
  if [ "$by_time" -lt "$by_batch" ]; then echo "$by_time"; else echo "$by_batch"; fi
}

# -------------------------------------------------------- metadata (jq) --
# yt-dlp info.json -> {title, artist, album, source, source_key}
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
    album: ($i.album // ""),
    source: ($i.webpage_url // $i.original_url // ""),
    source_key: ((($i.extractor_key // $i.extractor // "generic") | ascii_downcase) + " " + ($i.id | tostring))
  }'

# ffprobe -show_format json -> {title, artist, album}
JQ_PROBE='
(.format.tags // {} | with_entries(.key |= ascii_downcase)) as $t
| {title: ($t.title // ""), artist: ($t.artist // $t.album_artist // ""), album: ($t.album // "")}'

# --------------------------------------------------------------- sources --
library_archive() { # prefix -> archive lines of matching source keys
  jq -r --arg p "$1" '.[] | .source_key | select(startswith($p))' "$LIB"
}

add_ytdlp() { # target (url or ytsearch query)
  need yt-dlp "Install it: https://github.com/yt-dlp/yt-dlp#installation"
  local target="$1" dir n info media meta id
  n=$(ls -1 "$TMP_ROOT" | wc -l | tr -d ' ')
  dir="$TMP_ROOT/yt$n"; mkdir -p "$dir"
  # yt-dlp archive lines are "<extractor> <id>", the same shape as our source_key.
  jq -r '.[] | .source_key | select(startswith("spotify ") or startswith("local ") | not)' "$LIB" > "$dir/archive.txt"

  info "yt-dlp: $target"
  # shellcheck disable=SC2086
  yt-dlp --ignore-errors --no-overwrites --no-progress --yes-playlist \
    -f "bestaudio/best" \
    --download-archive "$dir/archive.txt" \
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
  # spotdl's archive is a list of track URLs.
  library_archive "spotify " | sed 's|^spotify |https://open.spotify.com/track/|' > "$dir/archive.txt"

  info "spotdl: $target"
  # shellcheck disable=SC2086
  spotdl download "$target" \
    --output "$dir/{track-id}.{output-ext}" \
    --format opus --bitrate disable --skip-album-art \
    --archive "$dir/archive.txt" \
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
      album: (.album_name // ""),
      source: (.url // ""),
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
    | {title: $tt.title, artist: $tt.artist, album: (.album // ""), source: $base, source_key: $key}')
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

cmd_add() {
  [ $# -gt 0 ] || die "nothing to add. Give a URL, search terms, a file, a folder or a .txt list."
  local in
  for in in "$@"; do
    case "$in" in -*) die "'$in' looks like an option; put options before the inputs (see -h)" ;; esac
  done
  check_jq; check_ffmpeg
  init_library; make_tmp_root
  for in in "$@"; do add_one "$in"; done
  info "added $ADDED, skipped $SKIPPED, failed $FAILED. Library: $(jq 'length' "$LIB") songs in $OUT_DIR"
  [ "$ADDED" -gt 0 ] && log "Next: run '$0 pack' to lay the songs out into upload batches."
  [ "$FAILED" -eq 0 ]
}

# ------------------------------------------------------------------ pack --
# Assigns every song without a disk to a floppy and an upload batch. Existing
# assignments never move, so batches you already uploaded stay valid. New songs
# fill the last disk first, then open new disks.
JQ_PACK='
def cost: ([.bytes, $minfile] | max);
. as $lib
| ([ $lib[] | select(.disk != null) ]) as $done
| (if ($done | length) == 0 then {d: 0, used: 0, b: 0, bb: 0, bf: 0}
   else ($done | map(.disk) | max) as $d
   | ([ $done[] | select(.disk == $d) ]) as $on
   | ($on | map(.batch) | max) as $b
   | ([ $on[] | select(.batch == $b) ]) as $inb
   | {d: $d,
      used: (([ $on[] | cost + $slack ] | add) + ([ $on[] | .batch ] | unique | length) * ($minfile + $slack)),
      b: $b,
      bb: (([ $inb[] | .bytes + $slack ] | add) + $slack),
      bf: (($inb | length) + 1)}
   end) as $start
| reduce range(0; $lib | length) as $i ({lib: $lib, s: $start};
    if .lib[$i].disk != null then .
    else
      .lib[$i] as $song
      | ($song | cost) as $c
      # a new batch costs one more manifest file on the disk
      | if .s.d == 0 or (.s.used + $c + $minfile + $slack > $diskcap) then
          .s = {d: (.s.d + 1), used: 0, b: 0, bb: 0, bf: 0}
        else . end
      | if .s.b == 0 or (.s.bb + $song.bytes + $slack >= $batchcap) or (.s.bf + 1 > $batchfiles) then
          .s.b += 1 | .s.bb = $slack | .s.bf = 1 | .s.used += $minfile + $slack
        else . end
      | .lib[$i].disk = .s.d
      | .lib[$i].batch = .s.b
      | .s.used += $c + $slack
      | .s.bb += $song.bytes + $slack
      | .s.bf += 1
    end)
| .lib'

# Strings for the in-game manifest: CC terminals render ISO-8859-1, and
# CC:Tweaked reads files as raw bytes, so the manifest is written in Latin-1
# with anything outside it replaced by "?".
JQ_LATIN1='def latin1: explode | map(if . < 32 or (. >= 127 and . < 160) or . > 255 then 63 else . end) | implode;'

cmd_pack() {
  check_jq; init_library
  local diskcap=$((DISK_BYTES - DISK_RESERVE)) d b file dir n_new
  [ "$(max_song_bytes)" -lt "$diskcap" ] || die "disk capacity is smaller than one batch"
  make_tmp_root

  jq -c '[.[] | select(.disk == null) | .id]' "$LIB" > "$TMP_ROOT/unpacked.json"
  jq --argjson diskcap "$diskcap" --argjson batchcap "$BATCH_BYTES" \
     --argjson batchfiles "$BATCH_FILES" --argjson minfile "$CC_MIN_FILE" \
     --argjson slack "$MANIFEST_SLACK" "$JQ_PACK" "$LIB" > "$LIB.new" \
    && mv "$LIB.new" "$LIB" || die "packing failed"

  # Rebuild upload/ from scratch with hard links (no extra disk space).
  rm -rf "$OUT_DIR/upload"
  mkdir -p "$OUT_DIR/upload"
  while IFS="$(printf '\t')" read -r d b file; do
    dir="$OUT_DIR/upload/$(printf 'disk-%03d/batch-%02d' "$d" "$b")"
    mkdir -p "$dir"
    if [ ! -f "$SONGS_DIR/$file" ]; then warn "missing $SONGS_DIR/$file (listed in library.json)"; continue; fi
    ln "$SONGS_DIR/$file" "$dir/$file" 2>/dev/null || cp "$SONGS_DIR/$file" "$dir/$file" || die "cannot copy $file"
  done < <(jq -r '.[] | [.disk, .batch, .file] | @tsv' "$LIB")

  # One manifest per batch, named so batches never overwrite each other's.
  while IFS="$(printf '\t')" read -r d b; do
    dir="$OUT_DIR/upload/$(printf 'disk-%03d/batch-%02d' "$d" "$b")"
    mkdir -p "$dir"
    jq -c --argjson d "$d" --argjson b "$b" "$JQ_LATIN1"'
      [ .[] | select(.disk == $d and .batch == $b)
        | {id, file, title: (.title | latin1), artist: (.artist | latin1), album: (.album | latin1),
           duration, bytes, disk, batch} ]' "$LIB" \
      | iconv -f UTF-8 -t ISO-8859-1 > "$dir/$(printf 'manifest-%02d.json' "$b")" \
      || die "failed to write the manifest for $dir"
  done < <(jq -r '[.[] | [.disk, .batch]] | unique | .[] | @tsv' "$LIB")

  # Check every batch against the upload limits.
  local bad=0 total count
  for dir in "$OUT_DIR"/upload/disk-*/batch-*; do
    [ -d "$dir" ] || continue
    total=$(cat "$dir"/* | wc -c | tr -d ' ')
    count=$(ls -1 "$dir" | wc -l | tr -d ' ')
    if [ "$total" -ge "$BATCH_BYTES" ] || [ "$count" -gt "$BATCH_FILES" ]; then
      err "$dir is over the upload limit ($total bytes, $count files)"; bad=1
    fi
  done
  for dir in "$OUT_DIR"/upload/disk-*; do
    [ -d "$dir" ] || continue
    total=$(cat "$dir"/*/* | wc -c | tr -d ' ')
    if [ "$total" -gt "$diskcap" ]; then
      err "$dir holds $total bytes, more than fits on a floppy"; bad=1
    fi
  done

  [ "$QUIET" = 1 ] || jq -r --argjson cap "$DISK_BYTES" '
    def mib: . / 1048576 * 10 | round / 10;
    group_by(.disk)[]
    | "  disk \(.[0].disk | tostring | ("00" + .)[-3:]): \(length) songs, \(map(.bytes) | add | mib) of \($cap | mib) MiB, \(map(.batch) | unique | length) batch(es)"' "$LIB" >&2
  n_new=$(jq 'length' "$TMP_ROOT/unpacked.json")
  info "packed $n_new new song(s); library is $(jq 'length' "$LIB") songs on $(jq '[.[].disk] | unique | length' "$LIB") floppy disk(s)."
  if [ "$n_new" -gt 0 ] && [ "$QUIET" = 0 ]; then
    log "Batches with new songs (upload these):"
    jq -r --slurpfile new "$TMP_ROOT/unpacked.json" '
      [ .[] | select(.id as $id | $new[0] | index($id))
        | "disk-\(.disk | tostring | ("00" + .)[-3:])/batch-\(.batch | tostring | ("0" + .)[-2:])" ]
      | unique | .[] | "  " + $out + "/upload/" + .' --arg out "$OUT_DIR" "$LIB" >&2
  fi
  log "To upload a batch: put the matching floppy in a disk drive, run 'cd disk' then 'import',"
  log "and drag all FILES inside the batch folder (not the folder itself) onto the computer window."
  [ "$bad" -eq 0 ]
}

# ------------------------------------------------------------------ list --
cmd_list() {
  check_jq; init_library
  jq -r '
    def mmss: "\(. / 60 | floor):\(. % 60 | tostring | ("0" + .)[-2:])";
    (.[] | "\(if .disk then "d" + (.disk | tostring | ("00" + .)[-3:]) + "/b" + (.batch | tostring | ("0" + .)[-2:]) else "unpacked" end)\t\(.duration | mmss)\t\(.id)\t\(.artist) - \(.title)"),
    "",
    (map(.duration) | add // 0) as $t
    | "\(length) songs, \($t / 3600 | floor)h \($t % 3600 / 60 | floor)m, \((map(.bytes) | add // 0) / 1048576 * 10 | round / 10) MiB, \([.[] | .disk | select(. != null)] | unique | length) floppy disk(s)"' "$LIB"
}

# ------------------------------------------------------------------ main --
usage() {
  cat <<EOF
ccm-convert $VERSION: YouTube / Spotify / local audio -> DFPWM for CC:Tweaked

Usage:
  $0 [options] add <input>...    download + convert into the library
  $0 [options] pack              assign songs to floppies and upload batches
  $0 [options] list              show the library

Inputs for 'add' (mix freely):
  https://www.youtube.com/watch?v=...     video, or a playlist / channel URL
  https://music.youtube.com/playlist?...  (any site yt-dlp supports works)
  https://open.spotify.com/track|album|playlist/...   via spotdl
  "artist - song name"                    searches YouTube, takes the top hit
  song.mp3 / some-folder/                 local audio files
  songs.txt                               one input per line, # for comments

Options:
  -o, --out DIR          library folder (default: ./library, or \$CCM_OUT)
      --no-normalize     keep original loudness (default: normalise to ${LOUDNESS} LUFS)
      --loudness LUFS    loudness target (default: ${LOUDNESS})
      --trim             strip silence at the start and end of each song
      --af FILTER        extra ffmpeg audio filter, e.g. "highpass=f=60"
      --max-minutes N    skip songs longer than N minutes (default: ${MAX_MINUTES})
      --search-prefix P  yt-dlp search used for plain-text inputs (default: ${SEARCH_PREFIX})
      --batch-bytes N    max bytes per upload batch, exclusive (default: ${BATCH_BYTES})
      --batch-files N    max files per upload batch (default: ${BATCH_FILES})
      --disk-bytes N     floppy capacity (default: ${DISK_BYTES})
      --disk-reserve N   bytes kept free per floppy (default: ${DISK_RESERVE})
  -q, --quiet            less output
  -h, --help             this help

Environment:
  YTDLP_ARGS    extra arguments for yt-dlp   (e.g. "--cookies-from-browser firefox")
  SPOTDL_ARGS   extra arguments for spotdl   (e.g. "--client-id X --client-secret Y")

Output (in the library folder):
  songs/<id>.dfpwm           48 kHz mono DFPWM, 6000 bytes per second
  library.json               every song: id, file, title, artist, album, duration,
                             bytes, source, source_key, added, disk, batch
  upload/disk-NNN/batch-NN/  after 'pack': the .dfpwm files plus manifest-NN.json,
                             each batch below the upload limit
EOF
}

CMD=""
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
    --batch-bytes)     BATCH_BYTES="${2:?}"; shift 2 ;;
    --batch-files)     BATCH_FILES="${2:?}"; shift 2 ;;
    --disk-bytes)      DISK_BYTES="${2:?}"; shift 2 ;;
    --disk-reserve)    DISK_RESERVE="${2:?}"; shift 2 ;;
    -q|--quiet)        QUIET=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    --version)         echo "$VERSION"; exit 0 ;;
    --)                shift; break ;;
    -*)                die "unknown option: $1 (see -h)" ;;
    *)
      if [ -z "$CMD" ]; then CMD="$1"; shift
      else break; fi ;;
  esac
done

for n in "$MAX_MINUTES" "$BATCH_BYTES" "$BATCH_FILES" "$DISK_BYTES" "$DISK_RESERVE"; do
  case "$n" in ''|*[!0-9]*) die "expected a whole number, got '$n'" ;; esac
done

case "$CMD" in
  add)  cmd_add "$@" ;;
  pack) cmd_pack ;;
  list) cmd_list ;;
  "")   usage; exit 1 ;;
  *)    die "unknown command '$CMD' (expected add, pack or list)" ;;
esac
