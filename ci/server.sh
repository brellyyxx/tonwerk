#!/bin/bash
# Startet Navidrome mit erzeugten Testtönen auf dem CI-Runner.
set -euo pipefail
dir="$RUNNER_TEMP/navi"; mkdir -p "$dir/music/flac" "$dir/music/ogg" "$dir/data"
which ffmpeg >/dev/null || brew install ffmpeg
for i in 1 2 3; do
  ffmpeg -v error -y -f lavfi -i "gradients=s=600x600:c0=0x1840$((i+4))0:c1=0xE09$((i+3))50:x0=300:y0=0:x1=300:y1=600:d=1" -frames:v 1 "$dir/cover$i.jpg"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$((220*i)):duration=30" -i "$dir/cover$i.jpg" -map 0:a -map 1:v -c:a flac -c:v copy -disposition:v attached_pic \
    -metadata title="Flac Titel $i" -metadata artist="Testband" -metadata album="Flac Album" -metadata track=$i -metadata date=2024 -metadata genre=Rock "$dir/music/flac/$i.flac"
  printf '[00:00.00]Zeile eins\n[00:02.00]Zeile zwei\n[00:06.00]Zeile drei\n[00:15.00]Zeile vier\n' > "$dir/music/flac/$i.lrc"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$((330*i)):duration=30" -c:a libopus \
    -metadata title="Ogg Titel $i" -metadata artist="Zweite Band" -metadata album="Ogg Album" -metadata track=$i -metadata genre=Jazz "$dir/music/ogg/$i.opus"
done
url=$(gh api repos/navidrome/navidrome/releases/latest -q '.assets[] | select(.name|test("darwin_arm64.tar.gz$")) | .browser_download_url')
curl -fsSL "$url" | tar xz -C "$dir"
export ND_MUSICFOLDER="$dir/music" ND_DATAFOLDER="$dir/data" ND_ADDRESS=127.0.0.1 ND_LYRICSPRIORITY=".lrc,embedded" ND_DEVAUTOCREATEADMINPASSWORD=ci-test-only
nohup "$dir/navidrome" > "$dir/log.txt" 2>&1 &
for _ in $(seq 60); do
  n=$(curl -s "http://127.0.0.1:4533/rest/getAlbumList2?u=admin&p=ci-test-only&v=1.16.1&c=ci&f=json&type=newest" | jq '."subsonic-response".albumList2.album | length' 2>/dev/null || echo 0)
  [ "${n:-0}" = 2 ] && echo "Server bereit" && exit 0
  sleep 1
done
tail -50 "$dir/log.txt"; exit 1
