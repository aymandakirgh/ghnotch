#!/bin/bash
# Renders the demo reel with no Screen Recording: the app plays `--demo-reel` and writes every frame
# of its own panel (over a drawn MacBook-top backdrop) with `--record`, then ffmpeg cuts
# docs/media/demo.mp4, demo.gif and the stills. Usage: tools/render-reel.sh [framesdir]
# (default build/reel). Needs a real display (the app has to render) and ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."

FRAMES="${1:-build/reel}"
MEDIA="docs/media"
MP4_MAX=$((8 * 1000 * 1000))
GIF_MAX=$((6 * 1000 * 1000))
command -v ffmpeg >/dev/null || { echo "FAIL: ffmpeg not found" >&2; exit 1; }

tools/build-local.sh
rm -rf "$FRAMES"
mkdir -p "$MEDIA"

build/gh-notch.app/Contents/MacOS/gh-notch --demo-reel --record "$FRAMES" --fps 30 >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 120); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null || true
  echo "FAIL: reel did not finish within 120 s" >&2
  exit 1
fi
[ -s "$FRAMES/frames.txt" ] && [ -s "$FRAMES/reel.json" ] || { echo "FAIL: no frames in $FRAMES" >&2; exit 1; }

# frames.txt carries each frame's real duration; -r resamples it to a constant rate.
# CRF is raised until the file fits the cap.
CRF=20
while :; do
  ffmpeg -v error -y -f concat -safe 0 -i "$FRAMES/frames.txt" \
    -vf "fps=30,scale=1280:-2:flags=lanczos,format=yuv420p" \
    -c:v libx264 -preset slow -crf "$CRF" -movflags +faststart -an "$MEDIA/demo.mp4"
  [ "$(stat -f%z "$MEDIA/demo.mp4")" -le "$MP4_MAX" ] && break
  CRF=$((CRF + 2))
  [ "$CRF" -le 36 ] || { echo "FAIL: demo.mp4 over 8 MB at CRF 36" >&2; exit 1; }
done

GIF_FPS=22
GIF_W=720
while :; do
  ffmpeg -v error -y -f concat -safe 0 -i "$FRAMES/frames.txt" \
    -vf "fps=$GIF_FPS,scale=$GIF_W:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
    -loop 0 "$MEDIA/demo.gif"
  [ "$(stat -f%z "$MEDIA/demo.gif")" -le "$GIF_MAX" ] && break
  # Over the cap: fewer colours of motion first (20 fps floor), then a narrower picture.
  if [ "$GIF_FPS" -gt 20 ]; then GIF_FPS=20; else GIF_W=$((GIF_W - 40)); fi
  [ "$GIF_W" -ge 480 ] || { echo "FAIL: demo.gif over 6 MB" >&2; exit 1; }
done

# Stills: the frame the reel marked at each settled moment (frames are already 2x).
mark() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["marks"][sys.argv[2]])' "$FRAMES/reel.json" "$1"; }
# Each still keeps the top of the frame down to its own island, so none is mostly backdrop.
still() {
  local src
  src="$FRAMES/$(printf 'frame_%05d.png' "$(mark "$1")")"
  ffmpeg -v error -y -i "$src" -vf "crop=iw:$3:0:0" -frames:v 1 "$MEDIA/$2"
}
still hero hero.png 1200
still peek now-playing.png 300
still ai_bar ai-bar.png 900

ls -l "$MEDIA"/demo.mp4 "$MEDIA"/demo.gif "$MEDIA"/hero.png "$MEDIA"/now-playing.png "$MEDIA"/ai-bar.png
