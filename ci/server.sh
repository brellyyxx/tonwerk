#!/bin/bash
# Startet Navidrome mit erzeugten Testtönen auf dem CI-Runner.
set -euo pipefail
dir="$RUNNER_TEMP/navi"; mkdir -p "$dir/music/flac" "$dir/music/ogg" "$dir/data"
which ffmpeg >/dev/null || brew install ffmpeg
for i in 1 2 3; do
  ffmpeg -v error -y -f lavfi -i "gradients=s=600x600:c0=0x1840$((i+4))0:c1=0xB0203$i:c2=0x20408$i:c3=0xE0B870:n=4:x0=0:y0=0:x1=600:y1=600:d=1" -frames:v 1 "$dir/cover$i.jpg"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$((220*i)):duration=30" -i "$dir/cover$i.jpg" -map 0:a -map 1:v -c:a flac -c:v copy -disposition:v attached_pic \
    -metadata title="Flac Titel $i" -metadata artist="Testband" -metadata album="Flac Album" -metadata track=$i -metadata date=2024 -metadata genre=Rock "$dir/music/flac/$i.flac"
  printf '[00:00.00]Zeile eins\n[00:02.00]Zeile zwei\n[00:06.00]Zeile drei\n[00:15.00]Zeile vier\n' > "$dir/music/flac/$i.lrc"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$((330*i)):duration=30" -c:a libopus \
    -metadata title="Ogg Titel $i" -metadata artist="Zweite Band" -metadata album="Ogg Album" -metadata track=$i -metadata genre=Jazz "$dir/music/ogg/$i.opus"
done
# Drei bunte Alben, damit Screenshots etwas über die Farben aussagen.
art() { ffmpeg -v error -y -f lavfi -i "$4" -frames:v 1 "$dir/art$1.jpg"; mkdir -p "$dir/music/k$1"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$((180*$1)):duration=30" -i "$dir/art$1.jpg" -map 0:a -map 1:v -c:a flac -c:v copy -disposition:v attached_pic \
    -metadata title="Klang $1" -metadata artist="$3" -metadata album="$2" -metadata track=1 -metadata date=202$1 -metadata genre=Ambient "$dir/music/k$1/1.flac"; }
art 1 "Klang der Tiefe" "Nordlicht Ensemble" "mandelbrot=s=1000x1000:start_scale=0.02,hue=h=200:s=1.6"
art 2 "Klangfarben" "Mira Sol" "gradients=s=1000x1000:type=spiral:c0=0xFF3D7F:c1=0xFFB347:c2=0x6A0DAD:n=3"
art 3 "Klares Wasser" "Lagune" "gradients=s=1000x1000:type=radial:c0=0xE8FFF4:c1=0x12B8A6:c2=0x0B3D5C:n=3"
url=$(gh api repos/navidrome/navidrome/releases/latest -q '.assets[] | select(.name|test("darwin_arm64.tar.gz$")) | .browser_download_url')
curl -fsSL "$url" | tar xz -C "$dir"
# Downtify lädt in denselben Musikordner. Nur für den Test: Standardzugang admin/downtify.
which uv >/dev/null || brew install uv
git clone -q --depth 1 -b 3.16.1 https://github.com/henriquesebastiao/downtify "$dir/downtify"
mkdir -p "$dir/music/downtify" "$dir/dtdata" "$dir/web"; echo ok > "$dir/web/index.html"
(cd "$dir/downtify" && uv sync -q --frozen --no-dev && DOWNLOAD_DIR="$dir/music/downtify" DATABASE_DIR="$dir/dtdata" WEB_GUI_LOCATION="$dir/web" \
  nohup .venv/bin/python main.py web --host 127.0.0.1 --port 8000 > "$dir/downtify.txt" 2>&1 &)
curl -sf --retry 60 --retry-delay 1 --retry-all-errors http://127.0.0.1:8000/api/server/info || { tail -50 "$dir/downtify.txt"; exit 1; }
# YouTube sperrt CI-Rechner. Damit das Vorhören trotzdem echt läuft, liegt für den ersten Suchtreffer schon ein Ton bereit.
token=$(curl -sf http://127.0.0.1:8000/api/auth/token -H 'Content-Type: application/json' -d '{"username":"admin","password":"downtify","device_name":"ci","platform":"ios"}' | jq -r .token)
vid=$(curl -sf -H "Authorization: Bearer $token" "http://127.0.0.1:8000/api/songs/search?query=Kevin%20MacLeod%20Monkeys%20Spinning%20Monkeys" | jq -r '.[0].song_id // empty')
echo "Vorhören: $vid"; mkdir -p "$dir/dtdata/stream_cache"
[ -z "$vid" ] || ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=125" -c:a aac "$dir/dtdata/stream_cache/$vid.m4a"
export ND_MUSICFOLDER="$dir/music" ND_DATAFOLDER="$dir/data" ND_ADDRESS=127.0.0.1 ND_LYRICSPRIORITY=".lrc,embedded" ND_DEVAUTOCREATEADMINPASSWORD=ci-test-only
nohup "$dir/navidrome" > "$dir/log.txt" 2>&1 &
for _ in $(seq 60); do
  n=$(curl -s "http://127.0.0.1:4533/rest/getAlbumList2?u=admin&p=ci-test-only&v=1.16.1&c=ci&f=json&type=newest" | jq '."subsonic-response".albumList2.album | length' 2>/dev/null || echo 0)
  [ "${n:-0}" = 5 ] && echo "Server bereit" && exit 0
  sleep 1
done
tail -50 "$dir/log.txt"; exit 1
