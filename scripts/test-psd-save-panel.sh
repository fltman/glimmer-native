#!/bin/zsh
# File › Export… › Photoshop File… all the way to a saved file: the sheet's Save… opens the save
# panel, and the sheet's own writing puts the file on disk, read back. (The other tests take the
# bytes from the agent API.)
#
#   scripts/test-psd-save-panel.sh
#
# Nothing is typed. The save panel is drawn by macOS's panel service, another process, which the test
# neither reads nor presses (input goes to the copy's own pid only): the copy says from inside whether
# its panel is up and closes it with the panel's own Cancel (GET and POST /debug/save-panel). For the
# file, the Debug build's export folder (POST /debug/export-folder) stands in for the panel's answer,
# and the sheet writes there with its own code. The sheet's buttons are pressed with axread --press
# (AXPress), by the copy's pid.
# Budget: 5 minutes (the supervisor ends it).
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  GLIMMER_TEST_LIMIT=300 exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1
fails=0
ok() { echo "✔ $1"; }
bad() { echo "✘ $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh   # checks axread; no keys are sent here
pressbutton() { perl -e 'alarm 20; exec @ARGV' build/axread $GLIMMER_PID --press AXButton "$1" 2>/dev/null | grep -q pressed; }
# The copy's own save panel, as it reports it: "True panel.psd" when up, "False …" when not.
panel() { curl -s --max-time 10 -H 'X-Glimmer-Agent: 1' "$B/debug/save-panel" | python3 -I -c 'import sys,json;d=json.load(sys.stdin);print(d["shown"], d["name"])' 2>/dev/null; }
# The sheet's Save… is enabled once the file is prepared (a press before that does nothing): waited for, up to 30 s.
saveready() { local st=""; for _ in {1..60}; do st=$(perl -e 'alarm 10; exec @ARGV' build/axread $GLIMMER_PID --enabled AXButton "Save…" 2>/dev/null); [[ "$st" == enabled ]] && break; sleep 0.5; done; echo "${st:-not found}"; }
windows() { perl -e 'alarm 15; exec @ARGV' build/axread $GLIMMER_PID --titles 2>/dev/null | tr '\n' '|'; }
folder() { curl -s --max-time 10 -H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json' -X POST "$B/debug/export-folder" -d "{\"on\": $1}"; }

ID=$(curl -s --max-time 60 -H 'X-Glimmer-Agent: 1' -H 'Content-Type: image/jpeg' -X POST --data-binary @site/source-images/mug.jpg "$B/documents?name=panel" | python3 -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
curl -s --max-time 60 -o /dev/null -H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json' -X POST "$B/documents/$ID/steps" -d '{"steps":[{"op":"add_text","params":{"text":"Panel","position":"top"}},{"op":"add_adjustment","params":{"type":"invert"}}]}'
check "a document with three layers is open" '[[ -n "$ID" ]]'
# 1. Save… opens the save panel: seen through accessibility, then closed with Cancel. Nothing is written.
folder false >/dev/null
curl -s --max-time 10 -o /dev/null -H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json' -X POST "$B/debug/fixture" -d '{"name":"psdExport"}'
SAVE=$(saveready)
check "the sheet's Save… is enabled, the file prepared ($SAVE)" '[[ "$SAVE" == enabled ]]'
check "the sheet's Save… is pressed" 'pressbutton "Save…"'
PANEL=""
for _ in {1..20}; do PANEL=$(panel); [[ "$PANEL" == True* ]] && break; sleep 0.5; done   # the panel's own process starts first
check "Save… opens the save panel, named for the document ($PANEL)" '[[ "$PANEL" == "True panel.psd" ]]'
[[ "$PANEL" == True* ]] || echo "   the copy's windows: $(windows)"
ROUTE=$(curl -s --max-time 10 -H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json' -X POST "$B/debug/save-panel" -d '{"cancel": true}')
CANCEL=$(echo "$ROUTE" | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["canceled"])' 2>/dev/null)
# Whether Glimmer's own window has the sheet attached, before and after the Cancel (a diagnosis, said, not checked).
echo "   the window's sheet: $(echo "$ROUTE" | python3 -I -c 'import sys,json;d=json.load(sys.stdin);print("before", d.get("sheetBefore"), "after", d.get("sheetAfter"))' 2>/dev/null)"
check "the panel's own Cancel is asked for ($CANCEL)" '[[ "$CANCEL" == True ]]'
# Not checked: the panel can't be closed from inside the app. Glimmer's window has no sheet attached (the route says
# so, before and after); the sandboxed panel is drawn by another process (three runs, 2026-11-26 and 27). Its Cancel
# is in Anders's own round (the coordinator's rule, 2026-11-28).
echo "   the panel's own Cancel: pressed by a person, in Anders's round (the window has no sheet to end)"
# 2. The sheet writes the file: the Debug export folder answers for the panel.
OUT=$(folder true | python3 -c 'import sys,json;print(json.load(sys.stdin)["folder"])')
check "the Debug export folder is on: $OUT" '[[ -d "$OUT" ]]'
rm -f "$OUT"/*.psd(N)
curl -s --max-time 10 -o /dev/null -H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json' -X POST "$B/debug/fixture" -d '{"name":"psdExport"}'
SAVE=$(saveready)
check "the sheet's Save… is enabled again ($SAVE)" '[[ "$SAVE" == enabled ]]'
check "the sheet's Save… is pressed again" 'pressbutton "Save…"'
FILE=""
# The newest .psd in the folder, by zsh's own glob: `ls` of a glob that matched nothing lists the current folder
# instead, and the file became the repository's build folder (2026-11-26).
for _ in {1..20}; do psds=("$OUT"/*.psd(N.om)); FILE=${psds[1]:-}; [[ -n "$FILE" ]] && break; sleep 0.5; done
[[ -n "$FILE" ]] || echo "   nothing in $OUT; the copy's windows: $(windows)"
for _ in {1..20}; do [[ -s "$FILE" ]] && break; sleep 0.5; done
check "the sheet wrote the file ($(stat -f %z "$FILE" 2>/dev/null) bytes)" '[[ -s "$FILE" && "$(head -c 4 "$FILE")" == 8BPS ]]'
check "macOS reads it ($(sips -g pixelWidth "$FILE" 2>/dev/null | tail -1 | awk "{print \$2}") px wide)" '[[ "$(sips -g pixelWidth "$FILE" 2>/dev/null | tail -1 | awk "{print \$2}")" == 2528 ]]'
R=$(curl -s --max-time 120 -H 'X-Glimmer-Agent: 1' -H 'Content-Type: image/vnd.adobe.photoshop' -X POST --data-binary @"$FILE" "$B/documents?name=back")
NAMES=$(echo "$R" | python3 -c 'import sys,json;print([l["name"] for l in json.load(sys.stdin)["document"]["layers"]])' 2>/dev/null)
check "Glimmer reads the saved file back with its three layers: $NAMES" '[[ "$NAMES" == *Invert*Panel*panel* ]]'
DIFF=$(echo "$R" | python3 -c 'import sys,json;x=json.load(sys.stdin)["document"]["importReport"];print(round(x["differenceFromFile"]["mean"],3), x["differenceFromFile"]["shareVisiblyDifferent"], [n["what"][:60] for n in x["notes"]])' 2>/dev/null)
check "and its flattened picture matches its layers: $DIFF" 'echo "$R" | python3 -c "import sys,json;x=json.load(sys.stdin)[\"document\"][\"importReport\"][\"differenceFromFile\"];sys.exit(0 if x[\"mean\"]<1.5 and x[\"shareVisiblyDifferent\"]<0.01 else 1)"'
check "the app is still running" 'kill -0 $GLIMMER_PID'
[[ -n "$FILE" && "$FILE" == "$OUT"/*.psd ]] && rm -f "$FILE"; folder false >/dev/null
echo
if (( fails == 0 )); then echo "The save panel path passed."; else echo "$fails check(s) failed."; exit 1; fi
