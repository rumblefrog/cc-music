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

# ---- stub yt-dlp: knows two "videos" plus a playlist of both -------------
cat > "$WORK/bin/yt-dlp" <<'STUB'
#!/usr/bin/env bash
out=""; archive=""; target=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --download-archive) archive="$2"; shift 2 ;;
    -f|--match-filter) shift 2 ;;
    -*) shift ;;
    *) target="$1"; shift ;;
  esac
done
dir=$(dirname "$out")
n=0
emit() { # id title uploader track artist secs
  if [ -n "$archive" ] && grep -qx "youtube $1" "$archive" 2>/dev/null; then
    echo "[stub] $1 already in archive"; return; fi
  n=$((n + 1)); f=$(printf '%s/%05d' "$dir" "$n")
  ffmpeg -hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=330:duration=$6" -c:a libopus "$f.webm"
  jq -n --arg id "$1" --arg t "$2" --arg u "$3" --arg tr "$4" --arg a "$5" --argjson d "$6" \
    '{id: $id, title: $t, uploader: $u, duration: $d, extractor_key: "Youtube",
      webpage_url: ("https://www.youtube.com/watch?v=" + $id)}
     + (if $tr != "" then {track: $tr} else {} end)
     + (if $a != "" then {artist: $a} else {} end)' > "$f.info.json"
  echo "youtube $1" >> "$archive"
}
case "$target" in
  *list=PL1*)
    emit vidAAAAAAA1 "Rick Astley - Never Gonna Give You Up (Official Music Video)" "Rick Astley" "" "" 7
    emit vidBBBBBBB2 "One More Time" "Daft Punk - Topic" "One More Time" "Daft Punk" 6 ;;
  *vidAAAAAAA1*)
    emit vidAAAAAAA1 "Rick Astley - Never Gonna Give You Up (Official Music Video)" "Rick Astley" "" "" 7 ;;
  ytsearch1:*)
    emit vidCCCCCCC3 "Beyoncé – Halo [Lyrics]" "lyricsChannel" "" "" 5 ;;
  *) echo "ERROR: unsupported URL $target" >&2; exit 1 ;;
esac
STUB

# ---- stub spotdl --------------------------------------------------------
cat > "$WORK/bin/spotdl" <<'STUB'
#!/usr/bin/env bash
out=""; save=""; archive=""
while [ $# -gt 0 ]; do
  case "$1" in
    --output) out="$2"; shift 2 ;;
    --save-file) save="$2"; shift 2 ;;
    --archive) archive="$2"; shift 2 ;;
    --format|--bitrate) shift 2 ;;
    *) shift ;;
  esac
done
dir=$(dirname "$out")
recs="[]"
for sid in spTrack0001 spTrack0002; do
  url="https://open.spotify.com/track/$sid"
  grep -qx "$url" "$archive" 2>/dev/null && continue
  ffmpeg -hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=550:duration=4" -c:a libopus "$dir/$sid.opus"
  recs=$(printf '%s' "$recs" | jq --arg s "$sid" --arg u "$url" \
    '. + [{name: ("Song " + $s), artists: ["Artist A", "Artist B"], artist: "Artist A",
           album_name: "Album X", song_id: $s, url: $u, duration: 4}]')
done
printf '%s' "$recs" > "$save"
STUB
chmod +x "$WORK/bin/yt-dlp" "$WORK/bin/spotdl"
export PATH="$WORK/bin:$PATH"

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
tone "$WORK/in/long.wav" 130
printf '# comment\n\nhttps://www.youtube.com/watch?v=vidAAAAAAA1\n' > "$WORK/in/list.txt"
run "https://www.youtube.com/playlist?list=PL1" "beyonce halo" \
    "https://open.spotify.com/playlist/xyz" "$WORK/in/Some Band - Local Song.wav" "$WORK/in/tagged.mp3" \
    "$WORK/in/hyphens.mp3" "$WORK/in/notitle.mp3"
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "9 songs written" '[ "$(songs)" = 9 ]'
check "no library or manifest files" '[ -z "$(find "$OUT" -type f ! -name "*.dfpwm")" ]'
check "youtube title cleaned + artist split" 'has "Rick Astley__Never Gonna Give You Up.dfpwm"'
check "youtube music track/artist used" 'has "Daft Punk__One More Time.dfpwm"'
check "search result, en dash split, [Lyrics] removed, accent kept" 'has "Beyoncé__Halo.dfpwm"'
check "spotify metadata" 'has "Artist A, Artist B__Song spTrack0001.dfpwm"'
check "local file name split" 'has "Some Band__Local Song.dfpwm"'
check "local tags read" 'has "Tagged Artist__Tagged Title.dfpwm"'
check "hyphens in artist and title kept" 'has "Simon - Garfunkel__The Boxer - Live.dfpwm"'
check "no artist, hyphen in title: leading __" 'has "__Song - Part 2.dfpwm"'
check "bytes = 6000/sec" '[ "$(size_of "Beyoncé__Halo.dfpwm")" -gt 24000 ] && [ "$(size_of "Beyoncé__Halo.dfpwm")" -le 30000 ]'
check "songs are in drop-001" '[ "$(ls "$OUT/drop-001" | wc -l | tr -d " ")" = 9 ]'
check "temp files cleaned up" '[ -z "$(ls -A "$OUT" | grep -v "^drop-")" ]'

echo "convert: songs already in a drop folder are skipped"
run "$WORK/in/list.txt" "https://open.spotify.com/album/abc" "$WORK/in/tagged.mp3"
check "still 9 songs" '[ "$(songs)" = 9 ]'
check "no new drop folder" '[ ! -d "$OUT/drop-002" ]'

echo "convert: too-long songs are skipped"
run --max-minutes 2 "$WORK/in/long.wav"
check "long song skipped" '[ "$(songs)" = 9 ]'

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

echo "interactive: one input per line, shared drop folders"
OUT="$WORK/inter"
tone "$WORK/in/Prompt Band - First.wav" 2 600
tone "$WORK/in/second song.wav" 2 650
printf 'help\n%s\n"%s"\n--trim\nstatus\n%s\nquit\nnever read.wav\n' \
  "$WORK/in/Prompt Band - First.wav" "$WORK/in/second song.wav" "$WORK/in/Prompt Band - First.wav" \
  | run -i > "$WORK/inter.log" 2>&1
rc=$?; check "exits 0" '[ $rc -eq 0 ]'
check "2 songs, both in drop-001" '[ "$(songs)" = 2 ] && [ "$(ls "$OUT/drop-001" | wc -l | tr -d " ")" = 2 ]'
check "quoted path accepted" 'has "second song.dfpwm"'
check "options at the prompt are refused" 'grep -q "options go on the command line" "$WORK/inter.log"'
check "temp files cleaned up" '[ -z "$(ls -A "$OUT" | grep -v "^drop-")" ]'
check "inputs and -i together are refused" '! run -i "$WORK/in/second song.wav" 2>/dev/null </dev/null'

echo "options"
check "unknown options are refused" '! run --batch-bytes 5 "$WORK/in/tagged.mp3" 2>/dev/null'

echo
echo "$PASS passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
