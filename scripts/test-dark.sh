#!/bin/zsh
# Glimmer is always dark (Anders, 2026-12-02, for all four apps): every window, sheet, alert and panel, whatever the Mac
# is set to. The offline copy is started with the system's light appearance forced on it (-NSRequiresAquaSystemAppearance
# YES, the argument domain; the Mac's own setting is never touched), and each window is opened in turn: the document,
# a sheet, an alert, the Heal question, the link bar (linked and broken), a plan's offer, Settings, New, Welcome and
# Agent Access. Every window must say darkAqua (debug/appearance) and be
# dark as drawn (its picture's mean brightness under a third). Every text in the front window (or its sheet) is then
# measured as drawn (build/axcontrast, from Drömmer: WCAG 2.1, 4.5 : 1, or 3 : 1 for large text; disabled controls
# exempt). The pictures go to build/dark/.
#
#   scripts/test-dark.sh        (GUI lock, offline copy, no key); exit 0 = every window dark
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_ARGS="-NSRequiresAquaSystemAppearance YES" GLIMMER_TEST_LIMIT=300 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
OUT=build/dark; rm -rf $OUT; mkdir -p $OUT
B=http://127.0.0.1:$GLIMMER_PORT/api/v1; H=(-H 'X-Glimmer-Agent: 1')
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh
fails=0
post() { curl -s --max-time 30 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/$1" -d "$2"; }
# check <state>: every window on screen says darkAqua, and each picture of them is dark.
check() {
  sleep 1.2
  curl -s --max-time 10 $H "$B/debug/appearance" > $OUT/appearance.json
  local says; says=$(python3 -I - $OUT/appearance.json <<'PY'
import sys, json
d = json.load(open(sys.argv[1]))
light = ["%s “%s” (%s)" % (w["kind"], w["title"], w["appearance"]) for w in d["windowsOnScreen"] if "Dark" not in w["appearance"]]
print(len(d["windowsOnScreen"]), "; ".join(light) or "-")
PY
)
  local count=${says%% *} light=${says#* }
  if [[ "$light" == "-" ]]; then echo "✔ $1: all $count window(s) darkAqua"; else echo "✘ $1: drawn light: $light"; fails=$((fails + 1)); fi
  rm -f $OUT/$1-*.png(N); build/window-shot $GLIMMER_PID $OUT "$1" >/dev/null 2>&1
  local shots=($OUT/$1-[0-9].png(N))
  local said; said=$(build/axcontrast --pid $GLIMMER_PID --out $OUT --prefix "$1-contrast" 2>&1); local rc=$?
  if (( rc == 0 )); then echo "  ✔ $1: every text meets its contrast ($(print -r -- "$said" | tail -1))"
  else echo "  ✘ $1: texts below their contrast:"; print -r -- "$said" | grep -v "^✔" | head -12 | sed 's/^/      /'; fails=$((fails + 1)); fi
  for pic in $shots; do
    # Over black, so the window's transparent corners don't count; its luminance alone (not its alpha).
    local mean; mean=$(magick "$pic" -background black -alpha remove -alpha off -colorspace Gray -format "%[fx:mean]" info: 2>/dev/null)
    if python3 -I -c "import sys; sys.exit(0 if float(sys.argv[1]) < 0.34 else 1)" "${mean:-1}"; then :; else
      echo "✘ $1: ${pic:t} is light as drawn (mean brightness $mean)"; fails=$((fails + 1)); fi
  done
}
DOC=$(curl -s --max-time 30 $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 800, "height": 500, "background": "black", "name": "Dark"}' | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
echo "▸ the system's light appearance forced on the copy (pid $GLIMMER_PID)"
post debug/fixture '{"name":"panel:layers"}'; check document
post debug/fixture '{"name":"imageSize"}'; check sheet; post debug/fixture '{"name":"clear"}'
post debug/fixture '{"name":"firstUse"}'; check alert; post debug/fixture '{"name":"clear"}'
# The states TESTING-NOTES named as never looked at as pictures (2026-11-16): the Heal question, the link bar's states
# and the offer under a plan.
post debug/fixture '{"name":"healWarning"}'; check heal-question; post debug/fixture '{"name":"clear"}'
post debug/fixture '{"name":"linked"}'; check link-bar; post debug/fixture '{"name":"clear"}'
post debug/fixture '{"name":"brokenLink"}'; check link-broken; post debug/fixture '{"name":"clear"}'
post debug/fixture '{"name":"waiting"}'; check plan-offer; post debug/fixture '{"name":"clear"}'
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "Glimmer" "Settings…" >/dev/null 2>&1; check settings
press 13 --cmd   # ⌘W closes Settings
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "File" "New…" >/dev/null 2>&1; check new-document; press 53
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "Help" "Welcome to Glimmer" >/dev/null 2>&1; check welcome; press 53
post debug/fixture '{"name":"splash"}'; check agent-access; press 53
(( fails == 0 )) && echo "Every window is dark, with the system's light appearance forced on." || echo "$fails window(s) not dark."
exit $(( fails > 0 ))
