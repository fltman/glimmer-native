#!/bin/zsh
# The pictures on glimmer.brattoo.com and in the manual, taken again from the app as it is (site/screens/*.webp,
# 1600 wide): the guest copy, dark appearance, the AI-made example photos in site/source-images (no paid call, no key),
# Glimmer's own windows only. Input goes to the copy's own pid alone (scripts/gui-input.sh).
#
#   scripts/site-shots.sh              every picture below, under the GUI lock; exit 0 = all taken
#   GLIMMER_SHOTS="hero ai-panel" scripts/site-shots.sh     some of them
#
# Not taken here, and kept as they are: curves (an agent can't set a curve's points), batch-rating (needs a folder of
# rated photos in the sheet), waveform-cover (needs Jämmer running for its waveform) and agent-splash (its window
# opens on whichever display it likes, at that display's scale, and it already shows the purple it has always had).
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  GLIMMER_TEST_LIMIT=900 GLIMMER_ARGS="-debugAppearance dark" exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1; H=(-H 'X-Glimmer-Agent: 1')
RAW=build/site-shots; mkdir -p $RAW
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh
py() { python3 -I -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
steps() { curl -s --max-time 180 $H -H 'Content-Type: application/json' -X POST "$B/documents/$1/steps" -d "{\"steps\":[$2]}" >/dev/null; }
fx() { curl -s -o /dev/null $H -H 'Content-Type: application/json' -X POST $B/debug/fixture -d "{\"name\":\"$1\"}"; sleep ${2:-1.2}; }
perform() { curl -s -o /dev/null $H -H 'Content-Type: application/json' -X POST $B/debug/perform -d "{\"document\":\"$1\",\"command\":\"$2\"}"; sleep ${3:-1.2}; }
# The on-device models (sky, subject) as the real app has them, so the guest copy needn't download them.
from="$HOME/Library/Containers/com.brattoo.glimmer/Data/Library/Application Support/Glimmer/Models"
to="$HOME/Library/Containers/com.brattoo.glimmer.debug.guest/Data/Library/Application Support/Glimmer/Models"
[[ -d "$from" ]] && mkdir -p "$to" && ditto "$from" "$to"

# open <photo> <name>: a new document from an example photo, in a 1440 × 926 window (the one before it is made small
# first, so the new one is the largest of the copy's windows and the picture is of it).
open_photo() {
  build/axread $GLIMMER_PID --window-frame 40 40 420 300 >/dev/null 2>&1
  DOC=$(curl -s --max-time 90 $H -H "Content-Type: image/jpeg" -X POST --data-binary @site/source-images/$1.jpg "$B/documents?name=${2// /%20}" | py 'd["document"]["id"]')
  [[ -n "$DOC" ]] || { echo "✘ $1: no document"; return 1; }
  sleep 2.5; build/axread $GLIMMER_PID --window-frame 40 40 1440 926 >/dev/null 2>&1; sleep 0.8
  fx clear 0.5
  steps $DOC '{"op":"run_command","params":{"id":"view.fit"}}'; sleep 0.5   # fitted to the window as it is now
}
# take <name> [keep-focus]: the copy's largest window as build/site-shots/<name>.png. The canvas takes the keyboard
# first (Esc), unless a sheet or the omnibar is being pictured.
take() {
  isfront || { sleep 1; isfront; } || { echo "✘ $1: the copy isn't in front; not taken"; return 1; }
  [[ "${2:-}" == keep-focus ]] || press 53
  sleep 1
  rm -f $RAW/$1-*.png(N); build/window-shot $GLIMMER_PID $RAW $1 >/dev/null 2>&1
  [[ -f $RAW/$1-1.png ]] && echo "✔ $1" || echo "✘ $1: no picture"
}
want() { [[ -z "${GLIMMER_SHOTS:-}" || " $GLIMMER_SHOTS " == *" $1 "* ]]; }

if want hero; then open_photo coast-sunset "Coast"; fx panel:layers; steps $DOC '{"op":"auto_enhance"},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 2; take hero; fi
if want main-window; then open_photo coast-sunset "Coast"; fx panel:layers; steps $DOC '{"op":"run_command","params":{"id":"view.fit"}}'; take main-window; fi
if want layers-panel; then open_photo portrait "Portrait"; fx panel:layers
  steps $DOC '{"op":"auto_enhance"},{"op":"add_adjustment","params":{"type":"vibrance","params":{"vibrance":0.25}}},{"op":"add_text","params":{"text":"Autumn light","position":"bottom","size":120,"color":"#ffffff"}},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 2; take layers-panel; fi
if want auto-enhance; then open_photo portrait "Portrait"; fx panel:layers; steps $DOC '{"op":"auto_enhance"},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 2; take auto-enhance; fi
if want ai-panel; then open_photo portrait "Portrait"; fx panel:ai 1.5; take ai-panel; fi
if want adjustment-masked-to-sky; then open_photo mountain-lake "Alpine Lake"; fx panel:layers
  steps $DOC '{"op":"select_sky"},{"op":"add_adjustment","params":{"type":"exposure","params":{"exposure":-0.7}}},{"op":"deselect"},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 2; take adjustment-masked-to-sky; fi
if want select-sky; then open_photo mountain-lake "Alpine Lake"; steps $DOC '{"op":"select_sky"},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 2; take select-sky keep-focus; fi   # Esc would deselect
if want canvas-size; then open_photo bakery-sign "Bakery"; fx canvasSize 1.5; take canvas-size keep-focus; fx clear 0.5; fi
if want image-size; then open_photo bakery-sign "Bakery"; fx imageSize 1.5; take image-size keep-focus; fx clear 0.5; fi
if want export-for-web; then open_photo portrait "Portrait"; perform $DOC file.exportForWeb 2; take export-for-web keep-focus; press 53; fi
if want linked-editing; then open_photo coast-sunset "frame-0412.png"; fx linked 1.5; take linked-editing; fx clear 0.5; fi
if want omnibar-suggestions; then open_photo bakery-sign "Bakery"; press 53; typetext "/"; sleep 2.5; take omnibar-suggestions keep-focus; press 53; fi   # "/" typed: its key differs by keyboard
if want text-to-layers; then open_photo bakery-sign "Bakery"; fx panel:layers; steps $DOC '{"op":"run_command","params":{"id":"layer.textToLayers"}},{"op":"run_command","params":{"id":"view.fit"}}'; sleep 3; take text-to-layers; fi
if want rotated-text || want word-styling; then open_photo mountain-lake "Lake poster"
  steps $DOC '{"op":"add_text","params":{"text":"Summer at the lake","size":110,"color":"#ffffff"}},{"op":"style_text","params":{"from":14,"length":4,"bold":true,"color":"#ffd166"}},{"op":"run_command","params":{"id":"view.fit"}}'
  press 16; sleep 1   # Y: the Type tool, with its options for the active text layer
  want word-styling && take word-styling
  steps $DOC '{"op":"transform_layer","params":{"degrees":-8}}'; sleep 1
  want rotated-text && take rotated-text; fi
if want crop-straighten; then open_photo coast-sunset "Coast"; press 53; press 8; sleep 1.5; take crop-straighten keep-focus; press 53; fi   # C: the Crop tool
if want magic-select; then open_photo mug "Mug"; press 0; sleep 1; take magic-select; fi   # A: Magic Select, with its bar
# The new commands of 0.5.0.
if want stroke-sheet; then open_photo mug "Mug"; steps $DOC '{"op":"new_layer","params":{"name":"Frame"}},{"op":"select_all"}'
  perform $DOC edit.strokeSelection 1.5; take stroke-sheet keep-focus; press 53; fi
if want lock-transparent; then open_photo bakery-sign "Bakery"; fx panel:layers
  steps $DOC '{"op":"new_layer","params":{"name":"Sign colour"}},{"op":"select_rect","params":{"x":420,"y":200,"width":1600,"height":260}},{"op":"fill","params":{"color":"#2f6b4f"}},{"op":"deselect"},{"op":"lock_transparency","params":{}},{"op":"set_layer","params":{"opacity":0.55}},{"op":"run_command","params":{"id":"view.fit"}}'
  sleep 1.5; take lock-transparent; fi

echo "done: $(print -l $RAW/*-1.png(N) | wc -l | tr -d ' ') pictures in $RAW"
