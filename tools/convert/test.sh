#!/usr/bin/env bash
# Offline tests for ccm-convert.sh. yt-dlp and spotdl are replaced by stubs
# that synthesise audio with ffmpeg, so no network is needed.
#   ./test.sh
# Variables set here are read inside check's eval strings.
# shellcheck disable=SC2034
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/ccm-convert.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/in"
PASS=0; FAILS=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAILS=$((FAILS + 1)); printf '  FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

tone() { # out seconds [freq]
  ffmpeg -hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=${3:-440}:duration=$2" -ac 2 -ar 44100 "${@:4}" "$1"
}

# ---- stub yt-dlp: a few "videos" and playlists of them --------------------
# Each download takes a moment and records how many ran at once in
# $WORK/peak, so the tests can tell whether --jobs runs them in parallel.
cat > "$WORK/bin/yt-dlp" <<'STUB'
#!/usr/bin/env bash
out=""; archive=""; target=""; list=0; items=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --download-archive) archive="$2"; shift 2 ;;
    --playlist-items) items="$2"; shift 2 ;;
    -f|--match-filter) shift 2 ;;
    -J|--flat-playlist) list=1; shift ;;
    -*) shift ;;
    *) target="$1"; shift ;;
  esac
done
W="${STUB_STATE:?}"
url() { printf 'https://www.youtube.com/watch?v=%s' "$1"; }
if [ "$list" = 1 ]; then
  case "$target" in
    *list=PL1*) jq -n --arg a "$(url vidAAAAAAA1)" --arg b "$(url vidBBBBBBB2)" \
                  '{_type: "playlist", entries: [{url: $a}, {url: $b}]}' ;;
    *list=PL8*) jq -n '{_type: "playlist", entries: [range(1; 9) | {url: ("https://www.youtube.com/watch?v=vidPAR0000" + tostring)}]}' ;;
    *list=PLX*) jq -n '{_type: "playlist", entries: [{id: "x1"}, null, {id: "x2"}]}' ;;
    *) echo "ERROR: [stub] cannot list $target" >&2; exit 1 ;;
  esac
  exit 0
fi
dir=$(dirname "${out:?}")
n=0
emit() { # id title uploader track artist secs
  if [ -n "$archive" ] && grep -qx "youtube $1" "$archive" 2>/dev/null; then
    echo "[download] $1: has already been recorded in the archive"; return; fi
  mkdir "$W/run.$$" 2>/dev/null
  c=$(ls -d "$W"/run.* | wc -l | tr -d ' ')
  { [ -f "$W/peak" ] && [ "$(cat "$W/peak")" -ge "$c" ]; } || echo "$c" > "$W/peak"
  sleep 1
  n=$((n + 1)); f=$(printf '%s/%05d' "$dir" "$n")
  ffmpeg -hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=330:duration=$6" -c:a libopus "$f.webm"
  jq -n --arg id "$1" --arg t "$2" --arg u "$3" --arg tr "$4" --arg a "$5" --argjson d "$6" \
    '{id: $id, title: $t, uploader: $u, duration: $d, extractor_key: "Youtube",
      webpage_url: ("https://www.youtube.com/watch?v=" + $id)}
     + (if $tr != "" then {track: $tr} else {} end)
     + (if $a != "" then {artist: $a} else {} end)' > "$f.info.json"
  echo "youtube $1" >> "$archive"
  rmdir "$W/run.$$"
}
case "$target" in
  *list=PL1*)
    emit vidAAAAAAA1 "Rick Astley - Never Gonna Give You Up (Official Music Video)" "Rick Astley" "" "" 7
    emit vidBBBBBBB2 "One More Time" "Daft Punk - Topic" "One More Time" "Daft Punk" 6 ;;
  *list=PL8*)
    for i in 1 2 3 4 5 6 7 8; do emit "vidPAR0000$i" "Parallel Band - Song $i" "u" "" "" 2; done ;;
  *list=PLX*)
    case "$items" in
      1) emit x1 "Idx Band - First Item" "u" "" "" 2 ;;
      3) emit x2 "Idx Band - Third Item" "u" "" "" 2 ;;
      *) echo "ERROR: [stub] no item '$items'" >&2; exit 1 ;;
    esac ;;
  *vidAAAAAAA1*)
    emit vidAAAAAAA1 "Rick Astley - Never Gonna Give You Up (Official Music Video)" "Rick Astley" "" "" 7 ;;
  *vidBBBBBBB2*)
    emit vidBBBBBBB2 "One More Time" "Daft Punk - Topic" "One More Time" "Daft Punk" 6 ;;
  *vidPAR0000*)
    i=${target##*vidPAR0000}; emit "vidPAR0000$i" "Parallel Band - Song $i" "u" "" "" 2 ;;
  *vidGONE*)
    echo "ERROR: [youtube] vidGONE: Video unavailable" >&2; exit 1 ;;
  ytsearch1:*)
    emit vidCCCCCCC3 "Beyoncé – Halo [Lyrics]" "lyricsChannel" "" "" 5 ;;
  *) echo "ERROR: unsupported URL $target" >&2; exit 1 ;;
esac
STUB

# ---- stub spotdl --------------------------------------------------------
# Like the real one, it strips leading dots from every folder in --output
# ("upload/.tmp.X/a.opus" becomes "upload/tmp.X/a.opus"), lists every song in
# the --save-file (including ones it couldn't download) and fills --archive.
cat > "$WORK/bin/spotdl" <<'STUB'
#!/usr/bin/env bash
out=""; save=""; archive=""
while [ $# -gt 0 ]; do
  case "$1" in
    --output) out="$2"; shift 2 ;;
    --save-file) save="$2"; shift 2 ;;
    --archive) archive="$2"; shift 2 ;;
    --format|--bitrate|--threads) shift 2 ;;
    *) shift ;;
  esac
done
spotdl_path() { # template id -> path the way spotdl cleans it
  local p="${1//\{track-id\}/$2}" part res=""
  p="${p//\{output-ext\}/opus}"
  local IFS=/
  for part in $p; do
    case "$part" in ''|.|..) ;; *) part=$(printf '%s' "$part" | sed -E 's/^[.*]+//; s/[.*$]+$//') ;; esac
    res="${res:+$res/}$part"
  done
  case "$p" in /*) res="/$res" ;; esac
  printf '%s' "$res"
}
recs="[]"
for sid in spTrack0001 spTrack0002 spTrack0003; do
  url="https://open.spotify.com/track/$sid"
  grep -qx "$url" "$archive" 2>/dev/null && continue
  recs=$(printf '%s' "$recs" | jq --arg s "$sid" --arg u "$url" \
    '. + [{name: ("Song " + $s), artists: ["Artist A", "Artist B"], artist: "Artist A",
           album_name: "Album X", song_id: $s, url: $u, duration: 4}]')
  if [ "$sid" = spTrack0003 ]; then
    echo "LookupError: No results found for song: Artist A - Song $sid" >&2; continue
  fi
  f=$(spotdl_path "$out" "$sid"); mkdir -p "$(dirname "$f")"
  ffmpeg -hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=550:duration=4" -c:a libopus "$f"
  echo "$url" >> "$archive"
done
printf '%s' "$recs" > "$save"
STUB
chmod +x "$WORK/bin/yt-dlp" "$WORK/bin/spotdl"
export PATH="$WORK/bin:$PATH"
export STUB_STATE="$WORK/state"; mkdir -p "$STUB_STATE"
peak() { cat "$STUB_STATE/peak" 2>/dev/null || echo 0; }
reset_peak() { rm -f "$STUB_STATE/peak"; }

OUT="$WORK/upload"
# TEST_VERBOSE=1 ./test.sh shows the converter's own output.
run() { if [ -n "${TEST_VERBOSE:-}" ]; then "$SCRIPT" -o "$OUT" "$@"; else "$SCRIPT" -q -o "$OUT" "$@"; fi; }
songs() { find "$OUT" -name '*.dfpwm' | wc -l | tr -d ' '; }
has() { [ -n "$(find "$OUT" -name "$1")" ]; }
size_of() { wc -c < "$(find "$OUT" -name "$1" | head -1)" | tr -d ' '; }

echo "convert: youtube playlist, search, spotify, local files"
tone "$WORK/in/Some Band - Local Song.wav" 3
tone "$WORK/in/tagged.mp3" 3 440 -metadata title="Tagged Title" -metadata artist="Tagged Artist" -metadata album="LP"
tone "$WORK/in/hyphens.mp3" 2 440 -metadata title="The Boxer - Live" -metadata artist="Simon - Garfunkel"
tone "$WORK/in/notitle.mp3" 2 500 -metadata title="Song - Part 2"
tone "$WORK/in/4so0Wek9Ig1p6.opus" 2 450 -ar 48000 -c:a libopus -metadata title="Opus Song" -metadata artist="Opus A;Opus B"
tone "$WORK/in/long.wav" 130
printf '# comment\n\nhttps://www.youtube.com/watch?v=vidAAAAAAA1\n' > "$WORK/in/list.txt"
run "https://www.youtube.com/playlist?list=PL1" "beyonce halo" \
    "https://open.spotify.com/playlist/xyz" "$WORK/in/Some Band - Local Song.wav" "$WORK/in/tagged.mp3" \
    "$WORK/in/hyphens.mp3" "$WORK/in/notitle.mp3" "$WORK/in/4so0Wek9Ig1p6.opus"
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "10 songs written" '[ "$(songs)" = 10 ]'
check "no library or manifest files" '[ -z "$(find "$OUT" -type f ! -name "*.dfpwm")" ]'
check "youtube title cleaned + artist split" 'has "Rick Astley__Never Gonna Give You Up.dfpwm"'
check "youtube music track/artist used" 'has "Daft Punk__One More Time.dfpwm"'
check "search result, en dash split, [Lyrics] removed, accent kept" 'has "Beyoncé__Halo.dfpwm"'
check "spotify metadata" 'has "Artist A, Artist B__Song spTrack0001.dfpwm"'
check "local file name split" 'has "Some Band__Local Song.dfpwm"'
check "local tags read" 'has "Tagged Artist__Tagged Title.dfpwm"'
check "hyphens in artist and title kept" 'has "Simon - Garfunkel__The Boxer - Live.dfpwm"'
check "no artist, hyphen in title: leading __" 'has "__Song - Part 2.dfpwm"'
check "opus tags (on the stream) read, several artists joined" 'has "Opus A, Opus B__Opus Song.dfpwm"'
check "bytes = 6000/sec" '[ "$(size_of "Beyoncé__Halo.dfpwm")" -gt 24000 ] && [ "$(size_of "Beyoncé__Halo.dfpwm")" -le 30000 ]'
check "songs are in drop-001" '[ "$(ls "$OUT/drop-001" | wc -l | tr -d " ")" = 10 ]'
check "temp files cleaned up" '[ -z "$(ls -A "$OUT" | grep -v "^drop-")" ]'
check "spotify song spotdl couldn't download: skipped, not a failure" \
  '! has "*spTrack0003*" && [ $rc -eq 0 ]'

echo "convert: songs already in a drop folder are skipped"
run "$WORK/in/list.txt" "https://open.spotify.com/album/abc" "$WORK/in/tagged.mp3"
check "still 10 songs" '[ "$(songs)" = 10 ]'
check "no new drop folder" '[ ! -d "$OUT/drop-002" ]'

echo "convert: too-long songs are skipped"
run --max-minutes 2 "$WORK/in/long.wav"
check "long song skipped" '[ "$(songs)" = 10 ]'

echo "convert: drop folders stay under the limits"
OUT="$WORK/small"
for i in 1 2 3 4 5; do tone "$WORK/in/Band $i - Tune $i.wav" 4 $((300 + i * 50)); done
run --drop-bytes 70000 --drop-files 2 "$WORK/in"/Band*.wav
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "5 songs" '[ "$(songs)" = 5 ]'
check "split into several drops" '[ "$(ls -d "$OUT"/drop-* | wc -l | tr -d " ")" -ge 3 ]'
ok_limits=1
for b in "$OUT"/drop-*; do
  t=$(cat "$b"/* | wc -c); n=$(ls "$b" | wc -l)
  [ "$t" -lt 70000 ] && [ "$n" -le 2 ] || ok_limits=0
done
check "every drop below --drop-bytes and --drop-files" '[ $ok_limits = 1 ]'
before=$(ls -d "$OUT"/drop-* | wc -l | tr -d ' ')
tone "$WORK/in/New Artist - New Song.wav" 3 880
run "$WORK/in/New Artist - New Song.wav"
check "a later run starts a new drop folder" \
  '[ "$(ls -d "$OUT"/drop-* | wc -l | tr -d " ")" = $((before + 1)) ] && [ -f "$OUT/$(printf "drop-%03d" $((before + 1)))/New Artist__New Song.dfpwm" ]'

echo "jobs: playlist songs download at the same time"
OUT="$WORK/par"
reset_peak
start=$(date +%s)
run -j 4 "https://www.youtube.com/playlist?list=PL8"
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "8 songs" '[ "$(songs)" = 8 ]'
check "several downloads ran at once" '[ "$(peak)" -ge 2 ] && [ "$(peak)" -le 4 ]'
check "faster than one at a time (8 x 1 s)" '[ $(( $(date +%s) - start )) -lt 7 ]'
check "one drop folder, numbered drop-001" '[ "$(ls "$OUT")" = drop-001 ]'
check "temp files cleaned up" '[ -z "$(ls -A "$OUT" | grep -v "^drop-")" ]'
check "nothing left in the current folder" '[ -z "$(ls -A . | grep -E "^0000[0-9]")" ]'

echo "jobs: -j 1 is one at a time"
OUT="$WORK/seq"
reset_peak
run -j 1 "https://www.youtube.com/playlist?list=PL8"
check "8 songs" '[ "$(songs)" = 8 ]'
check "never more than one download" '[ "$(peak)" = 1 ]'

echo "jobs: drop folders stay exact with many workers"
OUT="$WORK/parsmall"
for i in 1 2 3 4 5 6 7; do tone "$WORK/in/Many $i - Tune $i.wav" 4 $((300 + i * 40)); done
run -j 6 --drop-bytes 70000 --drop-files 2 "$WORK/in"/Many*.wav "$WORK/in"/Many*.wav
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "7 songs, the repeats skipped" '[ "$(songs)" = 7 ]'
ok_limits=1
for b in "$OUT"/drop-*; do
  t=$(cat "$b"/* | wc -c); n=$(ls "$b" | wc -l)
  [ "$t" -lt 70000 ] && [ "$n" -le 2 ] || ok_limits=0
done
check "every drop below --drop-bytes and --drop-files" '[ $ok_limits = 1 ]'
check "drop folders numbered without gaps" \
  '[ "$(ls "$OUT" | tr "\n" " ")" = "$(for i in $(seq 1 "$(ls "$OUT" | wc -l)"); do printf "drop-%03d " "$i"; done)" ]'

echo "jobs: playlists without links, and unavailable videos"
OUT="$WORK/idx"
run "https://www.youtube.com/playlist?list=PLX" "https://www.youtube.com/watch?v=vidGONE" 2> "$WORK/idx.log"
rc=$?; check "exits 0 (unavailable videos are skipped, not failures)" '[ $rc -eq 0 ]'
check "songs picked by playlist position" 'has "Idx Band__First Item.dfpwm" && has "Idx Band__Third Item.dfpwm"'
check "unavailable video reported" 'grep -q "not downloaded:.*Video unavailable" "$WORK/idx.log"'

echo "options"
check "unknown options are refused" '! run --batch-bytes 5 "$WORK/in/tagged.mp3" 2>/dev/null'
check "--jobs 0 is refused" '! run -j 0 "$WORK/in/tagged.mp3" 2>/dev/null'

echo
echo "$PASS passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
