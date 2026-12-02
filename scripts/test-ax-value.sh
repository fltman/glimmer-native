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
# along then. So Height is set alone, and to a height the copy can't remember from an earlier run.)
TALL=$((601 + RANDOM % 170))
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "File" "New…" >/dev/null 2>&1; sleep 1.5
SET=$(ax --set-value AXTextField Height $TALL)
sleep 0.3; ax --press AXButton Create >/dev/null; sleep 2
NEW=$(sizes)
check "New Document: Height set through accessibility ($SET) makes a document $TALL high (open: $(echo $NEW | tr '\n' ';'))" 'echo "$NEW" | grep -q "×$TALL$"'
# 1b. Width, the field with the focus, through AXValue (its field editor), then Create: a focused field read inside its
# own change recursed without end in Flimmer.
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "File" "New…" >/dev/null 2>&1; sleep 1.5
SETW=$(ax --set-value AXTextField Width 512)
sleep 0.3; ax --press AXButton Create >/dev/null; sleep 2
NEW=$(sizes)
check "New Document: Width, focused, set through accessibility ($SETW) makes a document 512 wide, and the copy is still running" 'echo "$NEW" | grep -q " 512×$TALL$" && kill -0 $GLIMMER_PID 2>/dev/null'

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

# 3. A field bound to a number through a format, not focused: the Navigator's view rotation set to 33.33 through AXValue. The
# binding keeps one decimal, so once it has the value the field shows 33.3; without it the field keeps 33.33. The field reads
# numbers with the Mac's region's decimal mark (with a Swedish region "33.33" doesn't parse and the field shows 0), so a comma
# is tried, then a point; without the follower both keep the text as set.
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "View" "Navigator" >/dev/null 2>&1; sleep 1
for D in , .; do
  SET=$(ax --set-value AXTextField "View rotation in degrees" "33${D}33"); sleep 1
  SHOWN=$(ax | grep -A1 -x "View rotation in degrees" | tail -1)   # the line after its name: its value
  [[ $SHOWN == "33${D}3" ]] && break
done
check "Navigator: view rotation 33${D}33 set through accessibility ($SET) reaches the binding, which shows it as 33${D}3 ($SHOWN)" '[[ $SHOWN == "33${D}3" ]]'
ax --set-value AXTextField "View rotation in degrees" 0 >/dev/null; sleep 0.5

# 3b. The same kind of field with the focus (Rotate by Angle's Angle, through its field editor), then OK at once: the front
# document turns, one document's sides swap.
BEFORE=$(sizes)
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "Image" "Rotate by Angle…" >/dev/null 2>&1; sleep 1.5
SET=$(ax --set-value AXTextField "Angle in degrees" 90)
sleep 0.3; ax --press AXButton OK >/dev/null; sleep 2
AFTER=$(sizes)
TURNED=$(python3 -I - "$BEFORE" "$AFTER" <<'PY'
import sys, re
size = lambda t: sorted(tuple(map(int, m.groups())) for m in re.finditer(r"(\d+)×(\d+)$", t, re.M))
before, after = size(sys.argv[1]), size(sys.argv[2])
new = [s for s in after if s not in before or after.count(s) > before.count(s)]
print("yes" if any((h, w) in before and w != h for w, h in new) else "no")
PY
)
check "Rotate by Angle: Angle 90 set through accessibility ($SET) turns the front document (before: $(echo $BEFORE | tr '\n' ';') after: $(echo $AFTER | tr '\n' ';'))" '[[ $TURNED == yes ]]'

# 4. A SecureField (Jämmer's and Drömmer's had the fault; Glimmer's passed this before the follower too): Settings' OpenRouter key, set through AXValue to a made-up text that is not a key. Save is enabled only
# when the binding differs from the saved key, so it says whether the binding got the text. Save is never pressed: the
# field is emptied again the same way, Save goes back to off, and Settings is closed. Nothing reaches the keychain.
~/Projekt/the-apps/tools/safemenu/safemenu --pid $GLIMMER_PID "Glimmer" "Settings…" >/dev/null 2>&1; sleep 1.5
OFF=$(ax --enabled AXButton Save)
SET=$(ax --set-value AXTextField "API key" "glimmer-test-not-a-key"); sleep 0.5
ON=$(ax --enabled AXButton Save)
ax --set-value AXTextField "API key" "" >/dev/null; sleep 0.5
BACK=$(ax --enabled AXButton Save)
press 13 --cmd   # ⌘W closes Settings
check "Settings: the key field set through accessibility ($SET) enables Save (before $OFF, after $ON), and emptied so, Save is off again ($BACK)" '[[ $OFF == disabled && $ON == enabled && $BACK == disabled ]]'
(( fails == 0 )) && echo "passed" || echo "$fails failed"
exit $(( fails > 0 ))
