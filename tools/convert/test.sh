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

OUT="$WORK/lib"
# TEST_VERBOSE=1 ./test.sh shows the converter's own output.
run() { if [ -n "${TEST_VERBOSE:-}" ]; then "$SCRIPT" -o "$OUT" "$@"; else "$SCRIPT" -q -o "$OUT" "$@"; fi; }

echo "add: youtube playlist, search, spotify, local files"
tone "$WORK/in/Some Band - Local Song.wav" 3
tone "$WORK/in/tagged.mp3" 3 440 -metadata title="Tagged Title" -metadata artist="Tagged Artist" -metadata album="LP"
tone "$WORK/in/long.wav" 130
printf '# comment\n\nhttps://www.youtube.com/watch?v=vidAAAAAAA1\n' > "$WORK/in/list.txt"
run add "https://www.youtube.com/playlist?list=PL1" "beyonce halo" \
    "https://open.spotify.com/playlist/xyz" "$WORK/in/Some Band - Local Song.wav" "$WORK/in/tagged.mp3"
rc=$?; check "add exits 0" '[ $rc -eq 0 ]'
L="$OUT/library.json"
check "7 songs in library" '[ "$(jq length "$L")" = 7 ]'
check "youtube title cleaned + artist split" \
  'jq -e "any(.[]; .title == \"Never Gonna Give You Up\" and .artist == \"Rick Astley\")" "$L" >/dev/null'
check "youtube music track/artist used" \
  'jq -e "any(.[]; .title == \"One More Time\" and .artist == \"Daft Punk\" and .id == \"daft-punk-one-more-time\")" "$L" >/dev/null'
check "search result, en dash split, [Lyrics] removed" \
  'jq -e "any(.[]; .title == \"Halo\" and .artist == \"Beyoncé\" and .id == \"beyonce-halo\")" "$L" >/dev/null'
check "spotify metadata" \
  'jq -e "any(.[]; .title == \"Song spTrack0001\" and .artist == \"Artist A, Artist B\" and .album == \"Album X\" and .source_key == \"spotify spTrack0001\")" "$L" >/dev/null'
check "local file name split" 'jq -e "any(.[]; .title == \"Local Song\" and .artist == \"Some Band\")" "$L" >/dev/null'
check "local tags read" 'jq -e "any(.[]; .title == \"Tagged Title\" and .artist == \"Tagged Artist\" and .album == \"LP\")" "$L" >/dev/null'
check "all .dfpwm files exist" '[ "$(ls "$OUT/songs" | grep -c "\.dfpwm$")" = 7 ]'
check "bytes = 6000/sec" 'jq -e "all(.[]; .bytes == (.duration * 6000) or (.bytes > (.duration - 1) * 6000 and .bytes <= .duration * 6000))" "$L" >/dev/null'
check "file sizes match library" \
  '[ "$(jq -r ".[] | select(.id == \"beyonce-halo\") | .bytes" "$L")" = "$(wc -c < "$OUT/songs/beyonce-halo.dfpwm" | tr -d " ")" ]'
check "dfpwm duration ~5s" '[ "$(jq -r ".[] | select(.id == \"beyonce-halo\") | .duration" "$L")" = 5 ]'

echo "add: duplicates are skipped"
run add "$WORK/in/list.txt" "https://open.spotify.com/album/abc" "$WORK/in/tagged.mp3"
check "still 7 songs" '[ "$(jq length "$L")" = 7 ]'

echo "add: too-long songs are skipped"
run --max-minutes 2 add "$WORK/in/long.wav"
check "long song skipped" '[ "$(jq length "$L")" = 7 ]'

echo "pack"
# Tiny limits so the test exercises several batches and disks.
PK="--batch-bytes 70000 --disk-bytes 150000 --disk-reserve 10000"
# shellcheck disable=SC2086
run $PK pack
rc=$?; check "pack exits 0" '[ $rc -eq 0 ]'
check "every song has disk + batch" 'jq -e "all(.[]; .disk != null and .batch != null)" "$L" >/dev/null'
check "more than one disk" '[ "$(jq "[.[].disk] | unique | length" "$L")" -gt 1 ]'
check "every batch dir has a manifest" \
  '[ "$(ls -d "$OUT"/upload/disk-*/batch-* | wc -l)" = "$(ls "$OUT"/upload/disk-*/batch-*/manifest-*.json | wc -l)" ]'
ok_limits=1
for b in "$OUT"/upload/disk-*/batch-*; do
  t=$(cat "$b"/* | wc -c); [ "$t" -lt 70000 ] || ok_limits=0
done
check "every batch below --batch-bytes" '[ $ok_limits = 1 ]'
check "manifest lists only its batch" \
  'f=$(ls "$OUT"/upload/disk-001/batch-01/manifest-01.json); [ "$(jq length "$f")" = "$(ls "$OUT"/upload/disk-001/batch-01/*.dfpwm | wc -l | tr -d " ")" ]'
check "manifest is Latin-1 (é is one byte)" \
  'grep -l "Beyonc" "$OUT"/upload/*/*/manifest-*.json | xargs cat | LC_ALL=C grep -q "$(printf "Beyonc\351")"'
check "manifest has the agreed fields" \
  'iconv -f ISO-8859-1 -t UTF-8 "$OUT/upload/disk-001/batch-01/manifest-01.json" | jq -e "all(.[]; has(\"id\") and has(\"file\") and has(\"title\") and has(\"artist\") and has(\"album\") and has(\"duration\") and has(\"bytes\") and has(\"disk\"))" >/dev/null'

echo "pack: incremental, existing assignments stay put"
before=$(jq -c '[.[] | [.id, .disk, .batch]]' "$L")
tone "$WORK/in/New Artist - New Song.wav" 3 880
run add "$WORK/in/New Artist - New Song.wav"
# shellcheck disable=SC2086
run $PK pack
after=$(jq -c '[.[] | [.id, .disk, .batch]] | .[0:7]' "$L")
check "old songs did not move" '[ "$before" = "$after" ]'
check "new song packed" 'jq -e ".[-1].id == \"new-artist-new-song\" and .[-1].disk != null" "$L" >/dev/null'

echo "list"
check "list runs" 'run list | tail -1 | grep -q "^8 songs"'

echo
echo "$PASS passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
