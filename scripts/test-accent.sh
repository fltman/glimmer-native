#!/bin/zsh
# Glimmer is purple whatever accent the person chose (Anders, 2026-12-01; the series' way, after Drömmer): the offline
# test copy is pictured twice, once with a green and once with an orange system accent of its own (-AppleAccentColor 3
# and 1, the argument domain; the Mac's own setting is never touched), and the check fails where the two pictures
# differ: that is the system accent showing. Glimmer's own greens (a finished job's tick) are the same in both, so they
# don't count. Focus rings and text selection keep the system's colour (accessibility): the canvas has the keyboard
# when each picture is taken, so none is drawn. The pictures go onto a contact sheet, build/accent-<look>-3/contact-sheet.png.
#
#   scripts/test-accent.sh                    light and dark in turn (GUI lock, offline copy, no key); exit 0 = held
#   GLIMMER_LOOK=dark scripts/test-accent.sh  one appearance
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  looks=(${=GLIMMER_LOOK:-light dark}); worst=0
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  for look in $looks; do
    for accent in 3 1; do
      args="-AppleAccentColor $accent"; [[ $look == dark ]] && args="$args -AppleInterfaceStyle Dark"
      GLIMMER_LOOK=$look GLIMMER_ACCENT=$accent GLIMMER_ARGS="$args" GLIMMER_TEST_LIMIT=240 GLIMMER_TEST_APP="$COPY" scripts/test-app.sh "$0"
      rc=$?; (( rc )) && { echo "the $look run with accent $accent didn't finish ($rc)"; exit $rc; }
    done
    python3 -I scripts/accent-diff.py build/accent-$look-3 build/accent-$look-1 || worst=1
    montage build/accent-$look-3/*.png -tile 3x -geometry 640x400+10+10 -background '#202024' build/accent-$look-3/contact-sheet.png 2>/dev/null \
      && echo "contact sheet: build/accent-$look-3/contact-sheet.png"
  done
  exit $worst
fi
OUT=build/accent-$GLIMMER_LOOK-$GLIMMER_ACCENT; rm -rf $OUT; mkdir -p $OUT
B=http://127.0.0.1:$GLIMMER_PORT/api/v1; H=(-H 'X-Glimmer-Agent: 1')
echo "▸ $GLIMMER_LOOK, system accent $GLIMMER_ACCENT, test copy pid $GLIMMER_PID"
post() { curl -s --max-time 30 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/$1" -d "$2"; }
DOC=$(curl -s --max-time 30 $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 1200, "height": 800, "background": "white", "name": "Accent"}' | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
post "documents/$DOC/steps" '{"steps":[{"op":"new_layer","params":{"name":"Grey"}},{"op":"select_rect","params":{"x":200,"y":200,"width":600,"height":300}},{"op":"fill","params":{"color":"#808080"}},{"op":"add_text","params":{"text":"Glimmer"}},{"op":"add_adjustment","params":{"type":"exposure"}}]}'
shot() {   # a state: the canvas takes the keyboard (no focus ring), then the copy's own windows are pictured;
  # with "sheet" no Esc is pressed, since it would close the sheet or alert being pictured
  build/safekey --pid $GLIMMER_PID front >/dev/null 2>&1
  [[ "${2:-}" == sheet ]] || build/safekey --pid $GLIMMER_PID key 53 >/dev/null 2>&1
  sleep 0.8
  build/window-shot $GLIMMER_PID $OUT "$1" >/dev/null 2>&1
}
post debug/fixture '{"name":"panel:layers"}'; shot layers
post debug/fixture '{"name":"panel:ai"}'; shot ai
post debug/fixture '{"name":"jobs"}'; shot jobs
post debug/fixture '{"name":"clear"}'; post debug/fixture '{"name":"assistant"}'; shot assistant
post debug/fixture '{"name":"clear"}'; post debug/fixture '{"name":"paidQuestion"}'; shot paid-question sheet
post debug/fixture '{"name":"clear"}'; post debug/fixture '{"name":"imageSize"}'; shot image-size sheet
post debug/fixture '{"name":"clear"}'; post debug/fixture '{"name":"firstUse"}'; shot first-use sheet
post debug/fixture '{"name":"clear"}'
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "Glimmer" "Settings…" >/dev/null 2>&1; sleep 1.5; shot settings
pics=($OUT/*.png(N)); echo "pictured: ${#pics} windows"
