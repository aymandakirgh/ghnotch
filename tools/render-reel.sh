#!/bin/bash
# Renders the demo reel with no Screen Recording: the app plays `--demo-reel` and writes every frame
# of its own panel (over a drawn MacBook-top backdrop) with `--record`, then ffmpeg cuts
# docs/media/demo.mp4, demo.gif and the stills. Usage: tools/render-reel.sh [framesdir]
# The capture is slow (about 16 real fps), so the app runs at 0.15 of real speed
# (--time-scale 0.15, one clock for every animation and timer) and each frame is presented at
# (capture time x 0.15): a 60 fps master with a distinct frame nearly every tick.
# (default build/reel). Needs a real display (the app has to render) and ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."

FRAMES="${1:-build/reel}"
MEDIA="docs/media"
MP4_MAX=$((10 * 1000 * 1000))
GIF_MAX=$((6 * 1000 * 1000))
command -v ffmpeg >/dev/null || { echo "FAIL: ffmpeg not found" >&2; exit 1; }

tools/build-local.sh
rm -rf "$FRAMES"
mkdir -p "$MEDIA"

SCALE=0.15
MOTION_LOG="$FRAMES.motion.jsonl"
rm -f "$MOTION_LOG"
GHNOTCH_MOTION_LOG="$MOTION_LOG" build/gh-notch.app/Contents/MacOS/gh-notch \
  --demo-reel --record "$FRAMES" --fps 60 --time-scale "$SCALE" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 600); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null || true
  echo "FAIL: reel did not finish within 600 s" >&2
  exit 1
fi
[ -s "$FRAMES/frames.txt" ] && [ -s "$FRAMES/reel.json" ] || { echo "FAIL: no frames in $FRAMES" >&2; exit 1; }

# frames.txt carries each frame's presentation duration (already scaled). ffmpeg's concat demuxer
# snaps those timestamps to 25 fps, which would throw most frames away, so the 60 fps master is
# sampled here: tick k shows the last frame captured at or before k/60 s. It is a numbered
# sequence of symlinks that ffmpeg reads at exactly 60 fps.
MASTER="$FRAMES/master"
python3 -I - "$FRAMES" "$MASTER" <<'PY'
import os, re, sys
frames, master = sys.argv[1], sys.argv[2]
text = open(os.path.join(frames, "frames.txt"), encoding="utf-8").read()
names = re.findall(r"^file '(.+)'$", text, re.M)
durations = [float(x) for x in re.findall(r"^duration ([\d.]+)$", text, re.M)]
starts, clock = [], 0.0
for length in durations:
    starts.append(clock)
    clock += length
os.makedirs(master, exist_ok=True)
index = 0
for tick in range(int(clock * 60)):
    while index + 1 < len(durations) and starts[index + 1] <= tick / 60:
        index += 1
    os.symlink(os.path.abspath(os.path.join(frames, names[index])), os.path.join(master, f"m_{tick + 1:05d}.png"))
print(f"master: {int(clock * 60)} ticks at 60 fps from {len(durations)} captures")
PY
SRC=(-framerate 60 -i "$MASTER/m_%05d.png")
# CRF is raised until the file fits the cap.
CRF=20
while :; do
  ffmpeg -v error -y "${SRC[@]}" \
    -vf "scale=1280:-2:flags=lanczos,format=yuv420p" -r 60 \
    -c:v libx264 -preset slow -crf "$CRF" -movflags +faststart -an "$MEDIA/demo.mp4"
  [ "$(stat -f%z "$MEDIA/demo.mp4")" -le "$MP4_MAX" ] && break
  CRF=$((CRF + 2))
  [ "$CRF" -le 36 ] || { echo "FAIL: demo.mp4 over 10 MB at CRF 36" >&2; exit 1; }
done

GIF_FPS=24
GIF_W=720
while :; do
  ffmpeg -v error -y "${SRC[@]}" \
    -vf "fps=$GIF_FPS,scale=$GIF_W:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
    -loop 0 "$MEDIA/demo.gif"
  [ "$(stat -f%z "$MEDIA/demo.gif")" -le "$GIF_MAX" ] && break
  # Over the cap: a narrower picture (the frame rate stays at 24).
  GIF_W=$((GIF_W - 40))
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

python3 -I tools/check-reel-smooth.py "$MEDIA/demo.mp4" "$FRAMES/reel.json" "$MOTION_LOG"
