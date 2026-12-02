#!/bin/zsh
# Lock Transparent Pixels with the pointer (the brush and the eraser are only reached by hand): on a locked layer the
# brush paints only where the layer has pixels, and the eraser paints the background colour there, as in Photoshop,
# while the stroke is drawn as well as when it is committed. A red box on a locked layer of a white document; a stroke
# runs across the whole canvas through it. Pointer events go only to the copy's own pid (the-apps safepointer).
#
#   scripts/test-lock-brush.sh        (GUI lock, offline copy, no key); exit 0 = held
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_TEST_LIMIT=240 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1; H=(-H 'X-Glimmer-Agent: 1')
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh
POINTER=~/Projekt/the-apps/tools/safepointer/safepointer
OUT=build/lock-brush; rm -rf $OUT; mkdir -p $OUT; fails=0
steps() { curl -s --max-time 60 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/steps" -d "{\"steps\":[$1]}"; }
look() { curl -s --max-time 30 $H "$B/documents/$DOC/image?maxSide=600&format=png" -o $OUT/look.png; cp $OUT/look.png $OUT/look-$1.png; build/window-shot $GLIMMER_PID $OUT "window-$1" >/dev/null 2>&1; }
# share <x> <y> <w> <h> <rrggbb>: the part of that rect (document pixels) within 60 of the colour on every channel
share() { python3 -I - $OUT/look.png "$@" <<'PY'
import subprocess, sys
d = subprocess.run(["magick", sys.argv[1], "-depth", "8", "ppm:-"], capture_output=True).stdout
p = d.split(maxsplit=4); w = int(p[1]); px = p[4]
x0, y0, rw, rh = (int(v) for v in sys.argv[2:6]); want = bytes.fromhex(sys.argv[6])
hit = sum(1 for y in range(y0, y0 + rh) for x in range(x0, x0 + rw)
          if all(abs(px[(y * w + x) * 3 + i] - want[i]) <= 60 for i in range(3)))
print(round(hit / (rw * rh), 2))
PY
}
check() { if eval "$2"; then echo "✔ $1"; else echo "✘ $1"; fails=$((fails + 1)); fi; }
DOC=$(curl -s --max-time 30 $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 600, "height": 400, "background": "white", "name": "Lock brush"}' | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
steps '{"op":"new_layer","params":{"name":"Box"}},{"op":"select_rect","params":{"x":200,"y":100,"width":200,"height":200}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"},{"op":"lock_transparency","params":{}},{"op":"set_foreground","params":{"color":"#0000ff"}},{"op":"set_background","params":{"color":"#000000"}},{"op":"run_command","params":{"id":"view.fit"}}'
sleep 1.5
F=($(perl -e 'alarm 20; exec @ARGV' build/axread $GLIMMER_PID --frame AXImage "Canvas" 2>/dev/null))
(( ${#F} == 4 )) || { echo "✘ the canvas wasn't found"; exit 1; }
# Across the middle of the canvas, clear of the tool palette on its left (the document is centred in the canvas).
y=$((F[2] + F[4] / 2)); x0=$((F[1] + F[3] / 5)); x1=$((F[1] + F[3] * 4 / 5))
press 53; press 11; sleep 0.5   # B: the brush
$POINTER --pid $GLIMMER_PID --within canvas drag $x0 $y $x1 $y >/dev/null 2>&1 || { echo "✘ the brush stroke wasn't posted"; exit 1; }
sleep 1; look brush
LEFT=$(share 20 110 160 180 ffffff); IN=$(share 210 110 180 180 0000ff)
check "the brush on a locked layer paints inside the box only (blue in the box $IN, white left of it $LEFT)" '[[ "$LEFT" == 1.0 ]] && python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) > 0.1 else 1)" "$IN"'
press 14; sleep 0.5   # E: the eraser
$POINTER --pid $GLIMMER_PID --within canvas drag $x0 $y $x1 $y >/dev/null 2>&1 || { echo "✘ the eraser stroke wasn't posted"; exit 1; }
sleep 1; look eraser
LEFT=$(share 20 110 160 180 ffffff); IN=$(share 210 110 180 180 000000)
check "the eraser on a locked layer paints the background colour in the box and nothing outside (black in the box $IN, white left of it $LEFT)" '[[ "$LEFT" == 1.0 ]] && python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) > 0.1 else 1)" "$IN"'
echo "canvas ${F[*]}, stroke at y $y from $x0 to $x1; pictures in $OUT"
(( fails == 0 )) && echo "passed" || echo "$fails failed"
exit $(( fails > 0 ))
