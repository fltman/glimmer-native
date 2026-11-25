#!/bin/zsh
# The agent's steps that the coverage audit added (AgentCoverageTests; SIBLINGS.md "Agenten når allt som fönstret
# gör"), run through the API of a running test copy: each does what its window control does, and refuses what it must.
#
#   scripts/test-agent-coverage.sh        (starts an offline test copy under the GUI lock; exit 0 = passed)
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_TEST_LIMIT=240 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1
H=(-H 'X-Glimmer-Agent: 1')
OUT=$(mktemp -d); fails=0
ok() { echo "✔ $1"; }
bad() { echo "✘ $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1 ($(head -c 300 $OUT/r.json))"; fi; }
py() { python3 -I -c "import sys,json;d=json.load(open('$OUT/r.json'));print($1)" 2>/dev/null; }
steps() { CODE=$(curl -s --max-time 60 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/steps" -d "{\"steps\":[$1]}"); }
doc() { curl -s --max-time 30 -o $OUT/r.json $H "$B/documents/$DOC"; }
reason() { py '[r.get("reason") for r in d.get("results",[]) if r.get("reason")] or d.get("error",{}).get("reason")'; }

CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Coverage"}')
DOC=$(py 'd["document"]["id"]')
check "a blank document opens" '[[ $CODE == 201 && -n $DOC ]]'

# Expand and Contract (Select › Expand…, Contract…).
steps '{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":100}},{"op":"expand_selection","params":{"radius":10}}'
doc; check "expand_selection grows the box by its radius" '[[ $(py "d[\"selectionBounds\"][\"width\"]") -ge 118 ]]'
steps '{"op":"contract_selection","params":{"radius":30}}'
doc; check "contract_selection shrinks it" '[[ $(py "d[\"selectionBounds\"][\"width\"]") -le 82 ]]'
steps '{"op":"expand_selection","params":{"radius":0}}'
check "a radius of 0 is refused" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'
steps '{"op":"deselect"},{"op":"contract_selection","params":{"radius":5}}'
check "with no selection it is refused" '[[ $CODE == 422 && "$(reason)" == *no_selection* ]]'

# A channel as a selection (Channels panel › Load as Selection): white everywhere selects all of it.
steps '{"op":"load_channel","params":{"channel":"red"}}'
doc; check "load_channel red on white selects the canvas" '[[ "$(py "d[\"selectionBounds\"][\"width\"]")" == 400 ]]'
steps '{"op":"load_channel","params":{"channel":"purple"}}'
check "an unknown channel is refused" '[[ $CODE == 422 ]]'

# An adjustment's settings (Properties panel).
steps '{"op":"deselect"},{"op":"add_adjustment","params":{"type":"brightness_contrast","params":{"brightness":0.1}}},{"op":"update_adjustment","params":{"type":"brightness_contrast","params":{"contrast":0.4}}}'
doc; check "update_adjustment changes only the key given" '[[ "$(py "[l[\"settings\"] for l in d[\"layers\"] if l.get(\"kind\")==\"adjustment\"][0]")" == *"brightness"*"0.1"* && "$(py "[l[\"settings\"][\"contrast\"] for l in d[\"layers\"] if l.get(\"kind\")==\"adjustment\"][0]")" == 0.4 ]]'
steps '{"op":"update_adjustment","params":{"type":"exposure","params":{"exposure":1}}}'
check "the wrong type is refused" '[[ $CODE == 422 && "$(reason)" == *wrong_type* ]]'
steps '{"op":"update_adjustment","params":{"type":"brightness_contrast","params":{"exposure":1}}}'
check "a setting the kind lacks is refused by name" '[[ $CODE == 422 && "$(reason)" == *unknown_parameter* ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$DOC/undo"
doc; check "it was one undo step" '[[ "$(py "[l[\"settings\"].get(\"contrast\") for l in d[\"layers\"] if l.get(\"kind\")==\"adjustment\"][0]")" == None ]]'

# A text layer's words.
steps '{"op":"add_text","params":{"text":"Hello"}},{"op":"set_text","params":{"text":"Goodbye"}}'
doc; check "set_text replaces the words and the layer's name follows" '[[ "$(py "[l[\"text\"]+\"|\"+l[\"name\"] for l in d[\"layers\"] if l.get(\"kind\")==\"text\"][0]")" == "Goodbye|Goodbye" ]]'
steps '{"op":"set_text","params":{"text":"  "}}'
check "empty text is refused" '[[ $CODE == 422 && "$(reason)" == *empty_text* ]]'
steps '{"op":"set_text","params":{"target":"Background","text":"x"}}'
check "a layer that isn't text is refused" '[[ $CODE == 422 ]]'

# Fill with a pattern (Edit › Fill with Pattern).
steps '{"op":"new_layer","params":{"name":"Pattern"}},{"op":"fill_pattern","params":{"pattern":"stripes","scale":16,"color":"#000000","background":"#ffffff"}}'
check "fill_pattern runs" '[[ $CODE == 200 ]]'
curl -s --max-time 30 $H "$B/documents/$DOC/image?format=png&maxSide=64" -o $OUT/p.png
check "the canvas has dark and light now" '[[ "$(sips -g pixelWidth $OUT/p.png 2>/dev/null | tail -1)" == *64* ]] && python3 -I - $OUT/p.png <<PY
import sys, subprocess
subprocess.run(["sips", "-s", "format", "bmp", sys.argv[1], "--out", sys.argv[1] + ".bmp"], capture_output=True)
d = open(sys.argv[1] + ".bmp", "rb").read(); off = int.from_bytes(d[10:14], "little"); px = d[off:]
sys.exit(0 if min(px) < 60 and max(px) > 200 else 1)
PY'
steps '{"op":"fill_pattern","params":{"pattern":"plaid"}}'
check "an unknown pattern is refused" '[[ $CODE == 422 ]]'

# The import report is in GET document (nothing to report for a blank one).
doc; check "a blank document has no importReport" '[[ "$(py "\"importReport\" in d")" == False ]]'

rm -rf $OUT
(( fails == 0 )) && echo "passed" || echo "$fails failed"
exit $(( fails > 0 ))
