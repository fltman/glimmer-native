#!/bin/zsh
# A text set through accessibility reaches the field's binding (COMFORT 83, found in Flimmer): Voice Control and dictation
# set a text field's AXValue, and a SwiftUI TextField on macOS then shows the text while its binding keeps the old one, so
# the button after it uses the old value. A field that isn't focused is set only through AXValue (axread --set-value), and
# the button is pressed at once: New Document's Height, then Create; Image Size's Height (a sheet), then Resize.
#
#   scripts/test-ax-value.sh        (GUI lock, offline copy, no key); exit 0 = held
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_TEST_LIMIT=240 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1; H=(-H 'X-Glimmer-Agent: 1')
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh
fails=0
ax() { perl -e 'alarm 20; exec @ARGV' build/axread $GLIMMER_PID "$@" 2>/dev/null; }
post() { curl -s --max-time 30 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/$1" -d "$2"; }
check() { if eval "$2"; then echo "✔ $1"; else echo "✘ $1"; fails=$((fails + 1)); fi; }
# sizes: every open document as "name width×height"
sizes() { curl -s --max-time 30 $H "$B/documents" | python3 -I -c '
import sys, json
d = json.load(sys.stdin); d = d.get("documents", d) if isinstance(d, dict) else d
for x in d: print(x.get("name"), "%s×%s" % (x.get("width"), x.get("height")))'; }

# 1. New Document: Height (not focused, so set only through its cell) through AXValue, then Create at once. Without the
# follower this made 1920×1080. (Setting the focused Width first, through its field editor, hid the fault: Height came
# along then. So Height is set alone.)
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "File" "New…" >/dev/null 2>&1; sleep 1.5
SET=$(ax --set-value AXTextField Height 777)
sleep 0.3; ax --press AXButton Create >/dev/null; sleep 2
NEW=$(sizes)
check "New Document: Height set through accessibility ($SET) makes a document 777 high (open: $(echo $NEW | tr '\n' ';'))" 'echo "$NEW" | grep -q "×777$"'
# 1b. Width, the field with the focus, through AXValue (its field editor), then Create: a focused field read inside its
# own change recursed without end in Flimmer.
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "File" "New…" >/dev/null 2>&1; sleep 1.5
SETW=$(ax --set-value AXTextField Width 512)
sleep 0.3; ax --press AXButton Create >/dev/null; sleep 2
NEW=$(sizes)
check "New Document: Width, focused, set through accessibility ($SETW) makes a document 512 wide, and the copy is still running" 'echo "$NEW" | grep -q " 512×777$" && kill -0 $GLIMMER_PID 2>/dev/null'

# 2. Image Size (a sheet, on the front document, whichever that is): Height set through AXValue only with Keep proportions
# on, then Resize at once. No document is 250 high before; afterwards the front one is, with its width in proportion.
DOC=$(curl -s --max-time 30 $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 800, "height": 500, "background": "white", "name": "AX size"}' | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
sleep 1; post debug/fixture '{"name":"imageSize"}'; sleep 1.5
SET=$(ax --set-value AXTextField "Height in pixels" 250)
sleep 0.3; ax --press AXButton Resize >/dev/null; sleep 2
BEFORE=$NEW$'\n'"AX size 800×500"; AFTER=$(sizes)
RESIZED=$(echo "$AFTER" | grep "×250$")
# In proportion: its new width is one of the earlier documents' widths scaled to 250 high (rounded).
WANT=($(echo "$BEFORE" | python3 -I -c '
import sys, re
for l in sys.stdin:
    m = re.search(r"(\d+)×(\d+)$", l.strip())
    if m: print(round(int(m.group(1)) * 250 / int(m.group(2))))'))
check "Image Size: Height 250 set through accessibility ($SET) resizes the front document to 250 high in proportion (now: $(echo $AFTER | tr '\n' ';'); widths in proportion: ${WANT[*]})" '[[ -n "$RESIZED" ]] && (( ${WANT[(Ie)${${RESIZED##* }%%×*}]} ))'
(( fails == 0 )) && echo "passed" || echo "$fails failed"
exit $(( fails > 0 ))
