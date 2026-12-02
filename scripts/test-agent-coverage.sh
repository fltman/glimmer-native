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
echo "under the GUI lock from $(date +%H:%M:%S), test copy pid ${GLIMMER_PID:-?}"
B=http://127.0.0.1:$GLIMMER_PORT/api/v1
H=(-H 'X-Glimmer-Agent: 1')
OUT=$(mktemp -d); fails=0
ok() { echo "✔ $1"; }
bad() { echo "✘ $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1 ($(head -c 300 $OUT/r.json))"; fi; }
py() { python3 -I -c "import sys,json;d=json.load(open('$OUT/r.json'));print($1)" 2>/dev/null; }
steps() { CODE=$(curl -s --max-time 60 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/steps" -d "{\"steps\":[$1]}"); }
doc() { curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$DOC"; }
# A field of the document as GET answers it (inside "document"); empty when it isn't there, which no check takes for a number.
dpy() { python3 -I -c "import sys,json;d=json.load(open('$OUT/d.json'))['document'];print($1)" 2>/dev/null; }
num() { [[ "$1" == <-> ]]; }
# The share of a PNG's pixels that are red (#ff0000-ish), 0…1, two decimals; of a rect of it when one is given.
cat > $OUT/red.py <<'PYRED'
import sys, zlib, struct
d = open(sys.argv[1], "rb").read(); i = 8; w = h = 0; data = b""
while i < len(d):
    n, t = struct.unpack(">I4s", d[i:i+8]); c = d[i+8:i+8+n]; i += 12 + n
    if t == b"IHDR": w, h, depth, ctype = struct.unpack(">IIBB", c[:10])
    if t == b"IDAT": data += c
raw = zlib.decompress(data); bpp = 4 if ctype == 6 else 3; stride = w * bpp; rows = []; prev = bytearray(stride); p = 0
for y in range(h):
    f = raw[p]; line = bytearray(raw[p+1:p+1+stride]); p += 1 + stride
    for x in range(stride):
        a = line[x-bpp] if x >= bpp else 0; b = prev[x]; cc = prev[x-bpp] if x >= bpp else 0
        if f == 1: line[x] = (line[x] + a) & 255
        elif f == 2: line[x] = (line[x] + b) & 255
        elif f == 3: line[x] = (line[x] + (a + b) // 2) & 255
        elif f == 4:
            pa, pb, pc = abs(b - cc), abs(a - cc), abs(a + b - 2 * cc)
            line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else cc)) & 255
    rows.append(line); prev = line
# Optionally only inside x y width height (the PNG's pixels).
rx, ry, rw, rh = (int(v) for v in sys.argv[2:6]) if len(sys.argv) >= 6 else (0, 0, w, h)
# Optionally another colour than red (hex), within 60 on each channel.
want = bytes.fromhex(sys.argv[6]) if len(sys.argv) >= 7 else None
def hit(r, x):
    if want is None: return r[x] > 200 and r[x+1] < 60 and r[x+2] < 60
    return all(abs(r[x+i] - want[i]) <= 60 for i in range(3))
red = sum(1 for y in range(ry, ry + rh) for x in range(rx * bpp, (rx + rw) * bpp, bpp) if hit(rows[y], x))
print(round(red / (rw * rh), 2))
PYRED
redshare() { python3 -I $OUT/red.py "$@" 2>/dev/null; }   # <png> [x y width height [rrggbb]]
# A step's reason, or a refused request's (a request refused before it runs, such as for a missing model, says it in error.code).
reason() { py '[r.get("reason") for r in d.get("results",[]) if r.get("reason")] or d.get("error",{}).get("reason") or d.get("error",{}).get("code")'; }

CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Coverage"}')
DOC=$(py 'd["document"]["id"]')
check "a blank document opens" '[[ $CODE == 201 && -n $DOC ]]'

# Expand and Contract (Select › Expand…, Contract…).
steps '{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":100}},{"op":"expand_selection","params":{"radius":10}}'
doc; W=$(dpy 'd["selectionBounds"]["width"]'); check "expand_selection grows the box by its radius ($W)" 'num "$W" && (( W >= 118 ))'
steps '{"op":"contract_selection","params":{"radius":30}}'
doc; W=$(dpy 'd["selectionBounds"]["width"]'); check "contract_selection shrinks it ($W)" 'num "$W" && (( W <= 82 ))'
steps '{"op":"expand_selection","params":{"radius":0}}'
check "a radius of 0 is refused" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'
steps '{"op":"deselect"},{"op":"contract_selection","params":{"radius":5}}'
check "with no selection it is refused" '[[ $CODE == 422 && "$(reason)" == *no_selection* ]]'

# A channel as a selection (Channels panel › Load as Selection): white everywhere selects all of it.
steps '{"op":"load_channel","params":{"channel":"red"}}'
doc; W=$(dpy 'd["selectionBounds"]["width"]'); check "load_channel red on white selects the canvas ($W)" '[[ "$W" == 400 ]]'
steps '{"op":"load_channel","params":{"channel":"purple"}}'
check "an unknown channel is refused" '[[ $CODE == 422 ]]'

# An adjustment's settings (Properties panel). Each request is one undo step, so the update is a request of its own.
steps '{"op":"deselect"},{"op":"add_adjustment","params":{"type":"brightness_contrast","params":{"brightness":0.1}}}'
steps '{"op":"update_adjustment","params":{"type":"brightness_contrast","params":{"contrast":0.4}}}'
adj() { dpy "[l[\"settings\"].get(\"$1\") for l in d[\"layers\"] if l.get(\"kind\")==\"adjustment\"][0]"; }
doc; BR=$(adj brightness); CO=$(adj contrast)
check "update_adjustment changes only the key given (brightness $BR, contrast $CO)" '[[ "$BR" == 0.1 && "$CO" == 0.4 ]]'
steps '{"op":"update_adjustment","params":{"type":"exposure","params":{"exposure":1}}}'
check "the wrong type is refused" '[[ $CODE == 422 && "$(reason)" == *wrong_type* ]]'
steps '{"op":"update_adjustment","params":{"type":"brightness_contrast","params":{"exposure":1}}}'
check "a setting the kind lacks is refused by name, before anything runs" '[[ $CODE == 400 && "$(py "d[\"error\"][\"message\"]")" == *"no parameter named exposure in params"* ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$DOC/undo"
doc; BR=$(adj brightness); CO=$(adj contrast)
check "undo takes back only the update (brightness $BR, contrast $CO)" '[[ "$BR" == 0.1 && ( "$CO" == None || "$CO" == 0 || "$CO" == 0.0 ) ]]'

# A text layer's words.
steps '{"op":"add_text","params":{"text":"Hello"}},{"op":"set_text","params":{"text":"Goodbye"}}'
doc; T=$(dpy '[l["text"]+"|"+l["name"] for l in d["layers"] if l.get("kind")=="text"][0]')
check "set_text replaces the words and the layer's name follows ($T)" '[[ "$T" == "Goodbye|Goodbye" ]]'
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

# Fill layers (Layer › New Fill Layer, the Gradient tool) and shapes (the Shape tool).
steps '{"op":"add_fill_layer","params":{"type":"solid","color":"#ff0000","name":"Red"}}'
doc; F=$(dpy '[l.get("fill","")+" "+l.get("color","") for l in d["layers"] if l["name"]=="Red"][0]')
check "add_fill_layer solid ($F)" '[[ "${F:l}" == "solid #ff0000" ]]'
steps '{"op":"add_fill_layer","params":{"type":"gradient","style":"radial","color":"#000000","color2":"#ffffff"}}'
doc; F=$(dpy 'd["layers"][0].get("fill","")+" "+d["layers"][0].get("style","")')
check "add_fill_layer gradient ($F)" '[[ "$F" == "gradient radial" ]]'
steps '{"op":"add_fill_layer","params":{"type":"solid","pattern":"dots"}}'
check "a setting of another kind of fill is refused" '[[ $CODE == 422 && "$(reason)" == *unknown_parameter* ]]'
steps '{"op":"add_shape","params":{"shape":"ellipse","x":20,"y":20,"width":120,"height":80,"color":"#00ff00","strokeWidth":4,"strokeColor":"#000000"}}'
doc; F=$(dpy 'str(d["layers"][0]["kind"])+" "+str(d["layers"][0]["hasMask"])+" "+str(d["layers"][0].get("bounds",{}).get("width"))')
check "add_shape ellipse is a masked fill layer about its box ($F)" '[[ "$F" == "fill True "<120-130>* ]]'
steps '{"op":"add_shape","params":{"shape":"line","x":300,"y":200,"width":-200,"height":-50}}'
check "a line may go up and left" '[[ $CODE == 200 ]]'
steps '{"op":"add_shape","params":{"shape":"rectangle","x":0,"y":0,"width":0,"height":10}}'
check "a box with no width is refused" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'

# Match Color with another open document as the reference (AI panel › Match Color…).
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 200, "height": 200, "background": "black", "name": "Reference"}')
REF=$(py 'd["document"]["id"]')
steps '{"op":"select_layer","params":{"name":"Background"}},{"op":"match_color","params":{"reference":"'$REF'","strength":1}}'
doc; M=$(dpy '[l["name"] for l in d["layers"] if l["name"].endswith("(matched)")]')
check "match_color adds a matched layer ($M)" '[[ $CODE == 200 && "$M" == *"(matched)"* ]]'
steps '{"op":"match_color","params":{"reference":"'$DOC'"}}'
check "this document as its own reference is refused" '[[ $CODE == 422 && "$(reason)" == *same_document* ]]'
steps '{"op":"match_color","params":{"reference":"no-such-document"}}'
check "an unknown reference is refused" '[[ $CODE == 422 && "$(reason)" == *unknown_document* ]]'

# A web project (.aips) through export.
CODE=$(curl -s --max-time 60 -o $OUT/p.aips -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/export" -d '{"format":"aips"}')
check "export format aips gives a JSON project" '[[ $CODE == 200 ]] && python3 -I -c "import json,sys; json.load(open(sys.argv[1]))" $OUT/p.aips'
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/export" -d '{"format":"aips","quality":0.5}')
check "aips with a quality is refused" '[[ $CODE == 400 ]]'

# Paths: the Pen tool's path from points, and the Paths panel's buttons.
steps '{"op":"add_path","params":{"points":[[50,50],[350,50],[350,250],[50,250]],"closed":true,"name":"Box"}}'
PID_=$(py '[r["info"]["path"] for r in d["results"]][0]')
doc; P=$(dpy '[str(len(p["subpaths"][0]["points"]))+" "+str(p["subpaths"][0]["closed"]) for p in d["paths"] if p["name"]=="Box"][0]')
check "add_path makes a closed path of four points ($P)" '[[ -n "$PID_" && "$P" == "4 True" ]]'
steps '{"op":"rename_path","params":{"path":"Box","name":"Frame"}}'
doc; check "rename_path" '[[ "$(dpy "[p[\"name\"] for p in d[\"paths\"]]")" == "[\x27Frame\x27]" || "$(dpy "d[\"paths\"][0][\"name\"]")" == Frame ]]'
steps '{"op":"path_to_selection","params":{"path":"'$PID_'"}}'
doc; W=$(dpy 'd["selectionBounds"]["width"]'); check "path_to_selection selects its inside ($W)" 'num "$W" && (( W >= 298 && W <= 302 ))'
steps '{"op":"deselect"},{"op":"new_layer","params":{"name":"Ink"}},{"op":"fill_path","params":{"color":"#0000ff"}},{"op":"stroke_path","params":{"color":"#000000","width":6}}'
check "fill_path and stroke_path paint on a pixel layer" '[[ $CODE == 200 ]]'
steps '{"op":"stroke_path","params":{"width":0}}'
check "a stroke of width 0 is refused" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'
steps '{"op":"type_on_path","params":{"text":"Around the box","size":20}}'
doc; check "type_on_path adds text along the path" '[[ "$(dpy "[l[\"name\"] for l in d[\"layers\"] if l.get(\"kind\")==\"text\" and l[\"text\"]==\"Around the box\"][0]")" == "Around the box" ]]'
steps '{"op":"delete_path","params":{"path":"Frame"}},{"op":"fill_path"}'
check "with the path deleted, fill_path has none to fill" '[[ $CODE == 422 && "$(reason)" == *unknown_path* ]]'

# Copy Text in Image as words for the agent, and Lens Blur (needs the depth model; this copy may not have it).
steps '{"op":"read_text"}'
check "read_text answers with text and lines" '[[ $CODE == 200 && "$(py "sorted(d[\"results\"][0][\"info\"].keys())")" == "[\x27lines\x27, \x27text\x27]" || ( $CODE == 200 && "$(py "\"lines\" in d[\"results\"][0][\"info\"]")" == True ) ]]'
steps '{"op":"lens_blur","params":{"focus":0.5,"blur":3}}'
check "lens_blur runs, or says the model is missing ($CODE $(reason))" '[[ $CODE == 200 || ( $CODE == 422 && "$(reason)" == *model_missing* ) ]]'
steps '{"op":"lens_blur","params":{"blur":9}}'
check "a blur outside 0.2…6 is refused for its value, before the model" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'

# Edit › Clear and the background colour.
steps '{"op":"set_background","params":{"color":"#123456"}},{"op":"new_layer","params":{"name":"Clearme"}},{"op":"select_all"},{"op":"fill","params":{"color":"#ff00ff"}},{"op":"select_rect","params":{"x":0,"y":0,"width":400,"height":300}},{"op":"clear_selection"}'
check "set_background and clear_selection run" '[[ $CODE == 200 ]]'
steps '{"op":"deselect"},{"op":"clear_selection"}'
check "clear_selection with no selection is refused" '[[ $CODE == 422 && "$(reason)" == *no_selection* ]]'

# The paid looks: never sent. This copy has no key and no keychain, so each stops at 402 before anything leaves the Mac;
# a value outside its range is refused before the price (series order). No request here carries a key.
for op in '"expand_canvas","params":{"right":100}' '"relight","params":{"direction":"left"}' '"remove_reflections","params":{}' '"harmonize","params":{}'; do
  steps "{\"op\":$op}"
  check "${op%%\",*} without allowPaid is refused as paid ($CODE)" '[[ $CODE == 402 ]]'
done
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$DOC/steps" -d '{"steps":[{"op":"relight","params":{"direction":"left"}}],"allowPaid":true}')
check "with allowPaid but no key it is refused, nothing sent ($CODE)" '[[ $CODE == 402 && "$(py "d[\"error\"][\"message\"]")" == *"needs a key"* ]]'
steps '{"op":"relight","params":{"direction":"left","intensity":3}}'
check "a value outside its range is refused before the price" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'

# A step's work that runs as a job (select_subject: Vision, on this Mac, no key) is in the document before the next
# step runs, and a request that outlasts the in-place limit answers 202 with its job, running, never "done" (2026-11-26).
PHOTO=$(curl -s --max-time 60 $H -H 'Content-Type: image/jpeg' -X POST --data-binary @site/source-images/mug.jpg "$B/documents?name=subject" | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
CODE=$(curl -s --max-time 120 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$PHOTO/steps" -d '{"steps":[{"op":"select_subject","params":{}},{"op":"fill","params":{"color":"#ff0000"}}]}')
curl -s --max-time 60 $H "$B/documents/$PHOTO/image?maxSide=64&format=png" -o $OUT/subject.png
RED=$(redshare $OUT/subject.png)
check "select_subject, then fill: the fill took the subject's selection, not the whole picture (200; red share $RED)" '[[ $CODE == 200 ]] && python3 -c "import sys; s=float(sys.argv[1]); sys.exit(0 if 0.02 < s < 0.9 else 1)" "${RED:-0}"'
# Steps that take far longer than the limit: wide blurs on a large document, which run off the main thread, so the
# answer is made while they run (on mug.jpg the steps ended inside the limit, runs 22:24 and 23:33, 2026-11-27).
BIG=$(curl -s --max-time 60 $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 6000, "height": 4000, "background": "white", "name": "Limit"}' | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])' 2>/dev/null)
curl -s --max-time 10 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/debug/step-limit" -d '{"seconds": 0.01}'
BLUR='{"op":"apply_filter","params":{"type":"gaussian_blur","params":{"radius":100}}}'   # the top of its range (5559ea7)
CODE=$(curl -s --max-time 120 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$BIG/steps" -d "{\"steps\":[{\"op\":\"new_layer\",\"params\":{}},{\"op\":\"fill_pattern\",\"params\":{\"pattern\":\"noise\",\"scale\":8}},$BLUR,$BLUR,$BLUR,$BLUR]}")
JOB=$(py 'd["job"]["id"]'); STATE=$(py 'd["job"]["status"]')
# 202 with the job running, or 200 with the results when the steps ended before the answer was made (steps on the
# main thread hold it); 202 "done" fails. The running path itself is tested in the package (StepAnswerTests).
RESULTS=$(py 'len(d.get("results", []))')
check "past the limit: 202 with the job running, or the results in place, never 202 done ($CODE ${STATE:-results $RESULTS})" '[[ ( $CODE == 202 && -n "$JOB" && "$STATE" == running ) || ( $CODE == 200 && ${RESULTS:-0} -gt 0 ) ]]'
[[ $CODE == 202 ]] && for _ in {1..60}; do STATE=$(curl -s --max-time 10 $H "$B/jobs/$JOB" | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["job"]["status"])' 2>/dev/null); [[ "$STATE" == running || "$STATE" == queued ]] || break; sleep 0.5; done
[[ $CODE == 202 ]] && check "and the job ends done ($STATE)" '[[ "$STATE" == done ]]'
curl -s --max-time 10 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/debug/step-limit" -d '{"seconds": 50}'

# A new adjustment layer takes the selection as its mask (NewAdjustmentMaskTests), and one undo takes back the layer
# and its mask together. The agent's add_adjustment keeps the selection; the window's command drops it, as in Photoshop.
# The selection goes in a request of its own: a request is one undo step.
adjs() { dpy 'len([l for l in d["layers"] if l.get("kind")=="adjustment"])'; }
masked() { dpy "[l['hasMask'] for l in d['layers'] if l['id']=='$1'][0]"; }   # the layer with that id
selw() { dpy 'd.get("selectionBounds",{}).get("width","none")'; }
steps '{"op":"deselect"},{"op":"select_rect","params":{"x":0,"y":0,"width":400,"height":100}}'
doc; N0=$(adjs)
steps '{"op":"add_adjustment","params":{"type":"exposure"}}'
L=$(py 'd["results"][0].get("info",{}).get("layer","")'); INFO=$(py 'd["results"][0].get("info",{}).get("masked")')
doc; N1=$(adjs); M=$(masked $L); SW=$(selw)
check "add_adjustment with a selection: masked by it, and the selection kept ($N0→$N1 layers, hasMask $M, info $INFO, selection $SW)" \
  '[[ $CODE == 200 ]] && (( N1 == N0 + 1 )) && [[ "$M" == True && "$INFO" == True && "$SW" == 400 ]]'
curl -s -o $OUT/r.json $H -X POST "$B/documents/$DOC/undo"
doc; N2=$(adjs); SW=$(selw)
check "one undo takes back the layer and its mask ($N2 layers, selection $SW)" '(( N2 == N0 )) && [[ "$SW" == 400 ]]'
# run_command leaves the adjustment commands to add_adjustment: the menu's own path is run through the debug route.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/debug/perform" \
  -d "{\"document\":\"$DOC\",\"command\":\"layer.adjustment.curves\"}")
doc; N3=$(adjs); L=$(dpy 'd["activeLayer"]["id"]'); M=$(masked $L); SW=$(selw)
check "the window's New Curves with a selection: masked by it, and the selection dropped ($N3 layers, hasMask $M, selection $SW)" \
  '[[ $CODE == 200 ]] && (( N3 == N0 + 1 )) && [[ "$M" == True && "$SW" == none ]]'
curl -s -o $OUT/r.json $H -X POST "$B/documents/$DOC/undo"
doc; N4=$(adjs); SW=$(selw)
check "one undo takes back the layer and its mask, and the selection is back ($N4 layers, selection $SW)" '(( N4 == N0 )) && [[ "$SW" == 400 ]]'
# A new fill layer the same way (Layer › New Fill Layer, add_fill_layer): masked by the selection, one undo for both.
steps '{"op":"add_fill_layer","params":{"type":"solid","color":"#3366cc"}}'
L=$(py 'd["results"][0].get("info",{}).get("layer","")'); INFO=$(py 'd["results"][0].get("info",{}).get("masked")')
doc; M=$(masked $L); SW=$(selw); FILLS=$(dpy 'len([l for l in d["layers"] if l.get("kind")=="fill"])')
check "add_fill_layer with a selection: masked by it, and the selection kept (hasMask $M, info $INFO, selection $SW)" \
  '[[ $CODE == 200 && "$M" == True && "$INFO" == True && "$SW" == 400 ]]'
curl -s -o $OUT/r.json $H -X POST "$B/documents/$DOC/undo"
doc; F2=$(dpy 'len([l for l in d["layers"] if l.get("kind")=="fill"])'); SW=$(selw)
check "one undo takes back the fill layer and its mask ($FILLS→$F2 fill layers, selection $SW)" '(( F2 == FILLS - 1 )) && [[ "$SW" == 400 ]]'
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/debug/perform" \
  -d "{\"document\":\"$DOC\",\"command\":\"layer.fill.solid\"}")
doc; L=$(dpy 'd["activeLayer"]["id"]'); M=$(masked $L); SW=$(selw); K=$(dpy "[l.get('kind') for l in d['layers'] if l['id']=='$L'][0]")
check "the window's Solid Color with a selection: a fill layer masked by it, and the selection dropped ($K, hasMask $M, selection $SW)" \
  '[[ $CODE == 200 && "$K" == fill && "$M" == True && "$SW" == none ]]'
curl -s -o $OUT/r.json $H -X POST "$B/documents/$DOC/undo"
doc; F3=$(dpy 'len([l for l in d["layers"] if l.get("kind")=="fill"])'); SW=$(selw)
check "one undo takes back the fill layer and its mask, and the selection is back ($F3 fill layers, selection $SW)" '(( F3 == FILLS - 1 )) && [[ "$SW" == 400 ]]'
steps '{"op":"deselect"}'

# New Layer via Cut (⇧⌘J): the selected pixels move to a new layer and leave a hole, in one undo step; without a
# selection it isn't available, as in Photoshop. A strip across the top, so both layers' bounds show the cut.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Cut"}')
CUT=$(py 'd["document"]["id"]')
cutreq() { CODE=$(curl -s --max-time 60 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$CUT/steps" -d "{\"steps\":[$1]}"); }
cutdoc() { curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$CUT"; }
cutreq '{"op":"new_layer","params":{"name":"Paint"}},{"op":"select_all"},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
cutreq '{"op":"select_rect","params":{"x":0,"y":0,"width":400,"height":100}}'
cutdoc; C0=$(dpy 'len(d["layers"])')
cutreq '{"op":"run_command","params":{"id":"layer.viaCut"}}'
cutdoc; C1=$(dpy 'len(d["layers"])'); NEWH=$(dpy "d['layers'][0].get('bounds',{}).get('height','none')"); NEWID=$(dpy 'd["layers"][0]["id"]')
# Pixel layers' bounds are whole tiles (512 px), so the hole is seen in the picture: with the new layer hidden, the
# strip shows the white background, two thirds red.
cutreq "{\"op\":\"set_layer\",\"params\":{\"target\":\"$NEWID\",\"visible\":false}}"
curl -s --max-time 60 $H "$B/documents/$CUT/image?maxSide=60&format=png" -o $OUT/cut.png; HOLE=$(redshare $OUT/cut.png)
check "New Layer via Cut: a new layer of the strip, and a hole in Paint ($C0→$C1 layers, new height $NEWH; red with it hidden $HOLE)" \
  '(( C1 == C0 + 1 )) && [[ "$NEWH" == 100 ]] && python3 -c "import sys; sys.exit(0 if 0.6 < float(sys.argv[1]) < 0.73 else 1)" "${HOLE:-0}"'
curl -s -o /dev/null $H -X POST "$B/documents/$CUT/undo"   # the hiding
curl -s -o $OUT/r.json $H -X POST "$B/documents/$CUT/undo"   # the cut
cutdoc; C2=$(dpy 'len(d["layers"])')
curl -s --max-time 60 $H "$B/documents/$CUT/image?maxSide=60&format=png" -o $OUT/cut.png; WHOLE=$(redshare $OUT/cut.png)
check "one undo takes back the new layer and fills the hole ($C2 layers, red $WHOLE)" \
  '(( C2 == C0 )) && python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) > 0.97 else 1)" "${WHOLE:-0}"'
cutreq '{"op":"deselect"},{"op":"run_command","params":{"id":"layer.viaCut"}}'
cutdoc; C3=$(dpy 'len(d["layers"])')
check "without a selection New Layer via Cut is refused, and nothing changes ($CODE $(py 'd.get("error",{}).get("message","")' | head -c 120), $C3 layers)" '[[ $CODE == 422 ]] && (( C3 == C0 ))'

# A layer's pixels as the selection (⌘-click its thumbnail; select_layer_pixels): replace, add, subtract; one undo each;
# an adjustment layer has none. Two red boxes on layers of their own, in the "Cut" document.
cutreq '{"op":"deselect"},{"op":"new_layer","params":{"name":"BoxA"}},{"op":"select_rect","params":{"x":20,"y":150,"width":100,"height":60}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"new_layer","params":{"name":"BoxB"}},{"op":"select_rect","params":{"x":200,"y":150,"width":80,"height":60}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
sel() { dpy "(lambda b: f'{b[\"x\"]},{b[\"y\"]},{b[\"width\"]},{b[\"height\"]}' if b else 'none')(d.get('selectionBounds'))"; }
cutreq '{"op":"select_layer_pixels","params":{"target":"BoxA"}}'
cutdoc; SA=$(sel); ACT=$(dpy 'd["activeLayer"]["name"]')
check "select_layer_pixels selects BoxA's pixels, and the active layer stays ($SA, active $ACT)" '[[ $CODE == 200 && "$SA" == 20,150,100,60 && "$ACT" == BoxB ]]'
cutreq '{"op":"select_layer_pixels","params":{"target":"BoxB","mode":"add"}}'
cutdoc; SB=$(sel)
check "mode add takes in BoxB too ($SB)" '[[ "$SB" == 20,150,260,60 ]]'
cutreq '{"op":"select_layer_pixels","params":{"target":"BoxA","mode":"subtract"}}'
cutdoc; SC=$(sel)
check "mode subtract leaves only BoxB ($SC)" '[[ "$SC" == 200,150,80,60 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$CUT/undo"
cutdoc; SD=$(sel)
check "one undo puts the selection back as it was ($SD)" '[[ "$SD" == 20,150,260,60 ]]'
cutreq '{"op":"add_adjustment","params":{"type":"exposure"}},{"op":"select_layer_pixels","params":{}}'
check "an adjustment layer has no pixels to select: refused ($CODE $(reason))" '[[ $CODE == 422 && "$(reason)" == *wrong_type* ]]'
cutreq '{"op":"deselect"},{"op":"select_layer","params":{"name":"BoxA"}}'
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/debug/perform" \
  -d "{\"document\":\"$CUT\",\"command\":\"select.layerPixels\"}")
cutdoc; SE=$(sel)
check "the window's Select Layer Pixels selects the active layer's pixels ($CODE, $SE)" '[[ $CODE == 200 && "$SE" == 20,150,100,60 ]]'

# Flip Layer Horizontal and Vertical: the active layer mirrored about the middle of what is on it, one undo step each;
# a text layer stays text; an adjustment layer is refused. An L: a bar along the top, a leg down the left.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Flip"}')
FLIP=$(py 'd["document"]["id"]')
flipreq() { CODE=$(curl -s --max-time 60 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$FLIP/steps" -d "{\"steps\":[$1]}"); }
fliplook() { curl -s --max-time 60 $H "$B/documents/$FLIP/image?maxSide=400&format=png" -o $OUT/flip.png; }
flipreq '{"op":"new_layer","params":{"name":"L"}},{"op":"select_rect","params":{"x":20,"y":20,"width":80,"height":20}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"select_rect","params":{"x":20,"y":40,"width":20,"height":60}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
fliplook; LEFT=$(redshare $OUT/flip.png 24 60 12 30); RIGHT=$(redshare $OUT/flip.png 84 60 12 30)
check "the L before: its leg on the left (left $LEFT, right $RIGHT)" '[[ "$LEFT" == 1.0 && "$RIGHT" == 0.0 ]]'
flipreq '{"op":"run_command","params":{"id":"layer.flipHorizontal"}}'
fliplook; LEFT=$(redshare $OUT/flip.png 24 60 12 30); RIGHT=$(redshare $OUT/flip.png 84 60 12 30); BAR=$(redshare $OUT/flip.png 30 24 60 12)
check "Flip Layer Horizontal: the leg is on the right, the bar still on top ($CODE; left $LEFT, right $RIGHT, bar $BAR)" '[[ $CODE == 200 && "$LEFT" == 0.0 && "$RIGHT" == 1.0 && "$BAR" == 1.0 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$FLIP/undo"
fliplook; LEFT=$(redshare $OUT/flip.png 24 60 12 30)
check "one undo puts the leg back on the left ($LEFT)" '[[ "$LEFT" == 1.0 ]]'
flipreq '{"op":"run_command","params":{"id":"layer.flipVertical"}}'
fliplook; TOP=$(redshare $OUT/flip.png 50 24 30 12); BOTTOM=$(redshare $OUT/flip.png 50 84 30 12)
check "Flip Layer Vertical: the bar is at the bottom ($CODE; top $TOP, bottom $BOTTOM)" '[[ $CODE == 200 && "$TOP" == 0.0 && "$BOTTOM" == 1.0 ]]'
flipreq '{"op":"add_text","params":{"text":"Flip me","x":200,"y":200}},{"op":"run_command","params":{"id":"layer.flipHorizontal"}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; K=$(dpy 'd["layers"][0]["kind"]')
check "a flipped text layer stays text ($CODE, $K)" '[[ $CODE == 200 && "$K" == text ]]'
flipreq '{"op":"add_adjustment","params":{"type":"exposure"}},{"op":"run_command","params":{"id":"layer.flipHorizontal"}}'
check "an adjustment layer has nothing to flip: refused ($CODE)" '[[ $CODE == 422 ]]'

# Image › Flip Horizontal still mirrors the whole image (it shares its per-layer code with Flip Layer): a fresh L's leg
# goes from the left edge to the right one.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Turn"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"L"}},{"op":"select_rect","params":{"x":20,"y":20,"width":80,"height":20}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"select_rect","params":{"x":20,"y":40,"width":20,"height":60}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"},{"op":"run_command","params":{"id":"image.flipHorizontal"}}'
fliplook; LEFT=$(redshare $OUT/flip.png 24 60 12 30); EDGE=$(redshare $OUT/flip.png 364 60 12 30)
check "Image › Flip Horizontal mirrors the whole image (left $LEFT, right edge $EDGE)" '[[ $CODE == 200 && "$LEFT" == 0.0 && "$EDGE" == 1.0 ]]'

# Image › Trim Transparent Edges: the canvas cut to what isn't transparent, in one undo step; nothing to trim changes
# nothing. A transparent document with a red box at 50,40 of 120 × 90.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "transparent", "name": "Trim"}')
FLIP=$(py 'd["document"]["id"]')
size() { curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; dpy "f'{d[\"width\"]}x{d[\"height\"]}'"; }
flipreq '{"op":"new_layer","params":{"name":"Box"}},{"op":"select_rect","params":{"x":50,"y":40,"width":120,"height":90}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
flipreq '{"op":"run_command","params":{"id":"image.trimTransparent"}}'
TRIMMED=$(size); fliplook; ALL=$(redshare $OUT/flip.png)
check "Trim Transparent Edges cuts the canvas to the box ($CODE, $TRIMMED, red $ALL)" '[[ $CODE == 200 && "$TRIMMED" == 120x90 && "$ALL" == 1.0 ]]'
flipreq '{"op":"run_command","params":{"id":"image.trimTransparent"}}'
AGAIN=$(size)
check "trimming again changes nothing ($AGAIN)" '[[ "$AGAIN" == 120x90 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$FLIP/undo"
BACK=$(size)
check "one undo gives the canvas back ($BACK)" '[[ "$BACK" == 400x300 ]]'

# Edit › Stroke… (stroke_selection): a line along the selection's edge, inside or outside it, one undo step; no
# selection or a width past 250 is refused. A 100 × 80 box at 100,100 on a white document.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Stroke"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"Lines"}},{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":80}}'
flipreq '{"op":"stroke_selection","params":{"width":10,"color":"#ff0000","position":"inside"}}'
fliplook; IN=$(redshare $OUT/flip.png 102 130 6 20); MID=$(redshare $OUT/flip.png 140 130 20 20); OUTS=$(redshare $OUT/flip.png 91 130 6 20)
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; SW=$(selw)
check "stroke_selection inside: red just inside the edge only, the selection kept ($CODE; inside $IN, middle $MID, outside $OUTS, selection $SW)" \
  '[[ $CODE == 200 && "$IN" == 1.0 && "$MID" == 0.0 && "$OUTS" == 0.0 && "$SW" == 100 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$FLIP/undo"
fliplook; IN=$(redshare $OUT/flip.png 102 130 6 20)
check "one undo takes the stroke away ($IN)" '[[ "$IN" == 0.0 ]]'
flipreq '{"op":"stroke_selection","params":{"width":10,"color":"#ff0000","position":"outside"}}'
fliplook; IN=$(redshare $OUT/flip.png 102 130 6 20); OUTS=$(redshare $OUT/flip.png 92 130 6 20)
check "stroke_selection outside: red just outside the edge ($CODE; inside $IN, outside $OUTS)" '[[ $CODE == 200 && "$IN" == 0.0 && "$OUTS" == 1.0 ]]'
flipreq '{"op":"stroke_selection","params":{"width":300}}'
check "a width past 250 is refused before anything runs ($CODE $(reason))" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'
flipreq '{"op":"deselect"},{"op":"stroke_selection","params":{"width":4}}'
check "with no selection it is refused ($CODE $(reason))" '[[ $CODE == 422 && "$(reason)" == *no_selection* ]]'

# Edit › Paste Into: what was copied lands on a new layer masked by the selection, centred on it; the selection goes; one
# undo. Glimmer's own clipboard is set by a debug route (a red 50 × 40 box), so the person's pasteboard isn't touched.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "PasteInto"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"select_rect","params":{"x":200,"y":100,"width":100,"height":80}}'
curl -s --max-time 30 -o /dev/null $H -H 'Content-Type: application/json' -X POST "$B/debug/clipboard" -d "{\"document\":\"$FLIP\",\"width\":50,\"height\":40,\"color\":\"#ff0000\"}"
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/debug/perform" -d "{\"document\":\"$FLIP\",\"command\":\"edit.pasteInto\"}")
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; N=$(dpy 'len(d["layers"])'); M=$(dpy 'd["layers"][0]["hasMask"]'); SW=$(selw)
fliplook; CENTRE=$(redshare $OUT/flip.png 230 125 40 30); BOX=$(redshare $OUT/flip.png 200 100 100 80); AWAY=$(redshare $OUT/flip.png 20 20 100 80)
check "Paste Into: a new masked layer, centred in the selection, the selection gone ($CODE; $N layers, hasMask $M, selection $SW; red centre $CENTRE, box $BOX, away $AWAY)" \
  '[[ $CODE == 200 && "$N" == 2 && "$M" == True && "$SW" == none && "$CENTRE" == 1.0 && "$BOX" == 0.25 && "$AWAY" == 0.0 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$FLIP/undo"
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; N=$(dpy 'len(d["layers"])'); SW=$(selw)
check "one undo takes the pasted layer away and gives the selection back ($N layers, selection $SW)" '[[ "$N" == 1 && "$SW" == 100 ]]'

# Image › Duplicate Image: the whole document in a new window named "… copy", without the selection; the original
# is left as it was. Its window opens asynchronously, so the copy is looked for for up to 5 s.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 320, "height": 200, "background": "white", "name": "Original"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"Paint"}},{"op":"select_rect","params":{"x":10,"y":10,"width":50,"height":50}},{"op":"fill","params":{"color":"#ff0000"}}'
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/debug/perform" -d "{\"document\":\"$FLIP\",\"command\":\"image.duplicate\"}")
COPY=""
for _ in {1..20}; do
  COPY=$(curl -s --max-time 10 $H "$B/status" | python3 -I -c 'import sys,json;print(next((x["id"] for x in json.load(sys.stdin)["documents"] if x["name"]=="Original copy"), ""))' 2>/dev/null)
  [[ -n "$COPY" ]] && break; sleep 0.25
done
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$COPY"; CS=$(dpy "f'{d[\"width\"]}x{d[\"height\"]} {d[\"layerCount\"]} {d[\"hasSelection\"]}'")
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; OS=$(dpy "f'{d[\"width\"]}x{d[\"height\"]} {d[\"layerCount\"]} {d[\"hasSelection\"]}'")
check "Duplicate Image opens “Original copy” with the same layers and no selection; the original keeps its own ($CODE; copy $CS; original $OS)" \
  '[[ $CODE == 200 && -n "$COPY" && "$COPY" != "$FLIP" && "$CS" == "320x200 2 False" && "$OS" == "320x200 2 True" ]]'

# Select › Border… (border_selection): the selection becomes a ring `width` wide, centred on its edge; one undo step.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Border"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"Ring"}},{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":80}}'
flipreq '{"op":"border_selection","params":{"width":20}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; RB=$(sel)
flipreq '{"op":"fill","params":{"color":"#ff0000"}}'
fliplook; EDGE=$(redshare $OUT/flip.png 92 130 16 20); MID=$(redshare $OUT/flip.png 130 120 40 40)
check "border_selection makes a 20 px ring about the edge ($RB; red on the edge $EDGE, in the middle $MID)" '[[ "$RB" == 90,90,120,100 && "$EDGE" == 1.0 && "$MID" == 0.0 ]]'
flipreq '{"op":"border_selection","params":{"width":2000}}'
check "a width past 1000 is refused before anything runs ($CODE $(reason))" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'

# Lock Transparent Pixels (lock_transparency; Layer › Lock Transparent Pixels): every pixel path keeps the locked layer's
# alpha, so what was transparent stays so: fill, a filter, the brush (stroke_path), the eraser (clear_selection), an
# on-device AI edit (heal_selection) and stroke_selection. Moving still works, and unlocked it paints everywhere. A red
# 100 × 80 box at 100,100 on a white document; "white" outside the box means the lock held there.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Lock"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"Shape"}},{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":80}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
flipreq '{"op":"lock_transparency","params":{"target":"Shape"}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; LK=$(dpy "[l.get('lockTransparency', False) for l in d['layers'] if l['name']=='Shape'][0]")
check "lock_transparency locks the layer, and GET document says so ($CODE, $LK)" '[[ $CODE == 200 && "$LK" == True ]]'
# Fill with no selection would cover the canvas: locked, only the box turns blue.
flipreq '{"op":"fill","params":{"color":"#0000ff"}}'
fliplook; IN=$(redshare $OUT/flip.png 110 110 80 60 0000ff); OUTW=$(redshare $OUT/flip.png 20 20 60 60 ffffff)
check "locked: fill turns only the box blue (blue in the box $IN, white outside $OUTW)" '[[ "$IN" == 1.0 && "$OUTW" == 1.0 ]]'
# A wide blur would spread the box's colour into the white around it.
flipreq '{"op":"apply_filter","params":{"type":"gaussian_blur","params":{"radius":30}}}'
fliplook; RIM=$(redshare $OUT/flip.png 80 100 15 80 ffffff)
check "locked: a blur doesn't spread past the box (white just outside $RIM)" '[[ "$RIM" == 1.0 ]]'
# The brush: a stroke along a path that runs through the box and far outside it.
flipreq '{"op":"add_path","params":{"points":[[20,140],[380,140]],"closed":false,"name":"Line"}},{"op":"stroke_path","params":{"path":"Line","color":"#ff0000","width":20}}'
fliplook; LINEOUT=$(redshare $OUT/flip.png 30 135 40 10 ffffff); LINEIN=$(redshare $OUT/flip.png 120 135 60 10 ff0000)
check "locked: the brush paints only inside the box ($CODE; red on the line inside $LINEIN, white on it outside $LINEOUT)" '[[ $CODE == 200 && "$LINEIN" == 1.0 && "$LINEOUT" == 1.0 ]]'
# The eraser: Clear takes nothing away.
flipreq '{"op":"select_rect","params":{"x":90,"y":90,"width":60,"height":50}},{"op":"clear_selection"},{"op":"deselect"}'
fliplook; KEPT=$(redshare $OUT/flip.png 105 105 30 20 ffffff)
check "locked: Clear erases nothing (white where it erased in the box: $KEPT)" '[[ "$KEPT" == 0.0 ]]'
# An on-device AI edit that writes pixels: Heal over the box's edge, in the layer itself (sampleAllLayers false; with it
# on, Heal puts its result on a layer of its own, which the lock doesn't concern), leaves the outside transparent.
flipreq '{"op":"select_rect","params":{"x":80,"y":120,"width":40,"height":40}},{"op":"heal_selection","params":{"sampleAllLayers":false}},{"op":"deselect"}'
fliplook; HEALOUT=$(redshare $OUT/flip.png 82 122 15 36 ffffff)
check "locked: Heal writes nothing outside the box ($CODE; white outside $HEALOUT)" '[[ $CODE == 200 && "$HEALOUT" == 1.0 ]]'
# An edit that both moves and paints: Heal entirely in the transparent area beside the box takes its texture from around,
# the box's colour among it; unlocked it would paint there, locked it must leave it transparent.
flipreq '{"op":"select_rect","params":{"x":60,"y":110,"width":36,"height":60}},{"op":"heal_selection","params":{"sampleAllLayers":false}},{"op":"deselect"}'
fliplook; BESIDE=$(redshare $OUT/flip.png 62 112 32 56 ffffff)
check "locked: Heal beside the box, sampling it, paints nothing there ($CODE; white $BESIDE)" '[[ $CODE == 200 && "$BESIDE" == 1.0 ]]'
# stroke_selection outside the box: nothing.
flipreq '{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":80}},{"op":"stroke_selection","params":{"width":10,"color":"#00ff00","position":"outside"}},{"op":"deselect"}'
fliplook; RING=$(redshare $OUT/flip.png 91 120 7 40 ffffff)
check "locked: stroke_selection outside the box paints nothing ($RING white)" '[[ "$RING" == 1.0 ]]'
# Moving a locked layer is allowed: the box goes 150 px to the right.
flipreq '{"op":"transform_layer","params":{"target":"Shape","moveX":150}}'
fliplook; OLD=$(redshare $OUT/flip.png 110 110 30 20 ffffff); NEW=$(redshare $OUT/flip.png 260 110 30 20 ffffff)
check "locked: the layer still moves (white where it was $OLD, where it went $NEW)" '[[ $CODE == 200 && "$OLD" == 1.0 && "$NEW" == 0.0 ]]'
# Unlocked, fill covers the canvas again.
flipreq '{"op":"lock_transparency","params":{"target":"Shape","locked":false}},{"op":"fill","params":{"color":"#0000ff"}}'
fliplook; ALLB=$(redshare $OUT/flip.png 20 20 60 60 0000ff)
check "unlocked: fill paints everywhere again (blue in the corner $ALLB)" '[[ "$ALLB" == 1.0 ]]'

# Select › Smooth… (smooth_selection): a speck beside a box goes, the box stays.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Smooth"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"select_rect","params":{"x":100,"y":100,"width":100,"height":80}},{"op":"select_rect","params":{"x":300,"y":200,"width":4,"height":4,"mode":"add"}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; BEFORE=$(sel)
flipreq '{"op":"smooth_selection","params":{"radius":10}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; AFTER=$(sel)
check "smooth_selection drops the speck and keeps the box ($CODE; $BEFORE → $AFTER)" '[[ $CODE == 200 && "$AFTER" == 100,100,100,80 ]]'
flipreq '{"op":"smooth_selection","params":{"radius":900}}'
check "a radius past 500 is refused ($CODE $(reason))" '[[ $CODE == 422 && "$(reason)" == *out_of_range* ]]'

# Layer › Align (align_layer, and the menu's commands): a 40 × 20 box centred in a selection, then on the canvas.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "Align"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"Logo"}},{"op":"select_rect","params":{"x":10,"y":10,"width":40,"height":20}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"select_rect","params":{"x":200,"y":100,"width":100,"height":100}}'
flipreq '{"op":"align_layer","params":{"align":"center"}},{"op":"align_layer","params":{"align":"middle"}}'
fliplook; MID=$(redshare $OUT/flip.png 232 142 36 16); OLD=$(redshare $OUT/flip.png 12 12 36 16 ffffff)
check "align_layer centre and middle put the box in the middle of the selection ($CODE; red there $MID, white where it was $OLD)" '[[ $CODE == 200 && "$MID" == 1.0 && "$OLD" == 1.0 ]]'
flipreq '{"op":"deselect"},{"op":"run_command","params":{"id":"layer.align.right"}},{"op":"run_command","params":{"id":"layer.align.bottom"}}'
fliplook; CORNER=$(redshare $OUT/flip.png 362 282 36 16)
check "Align Right Edges and Bottom Edges with no selection: the box in the canvas's bottom right corner ($CODE; red there $CORNER)" '[[ $CODE == 200 && "$CORNER" == 1.0 ]]'
flipreq '{"op":"align_layer","params":{"align":"sideways"}}'
check "an unknown alignment is refused ($CODE)" '[[ $CODE == 422 ]]'

# A group aligns by what shows in it (Group Layers puts the active layer, B, in a new group); a group used to have no bounds.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 400, "height": 300, "background": "white", "name": "AlignGroup"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{"name":"A"}},{"op":"select_rect","params":{"x":10,"y":10,"width":20,"height":20}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"new_layer","params":{"name":"B"}},{"op":"select_rect","params":{"x":40,"y":10,"width":20,"height":20}},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"},{"op":"run_command","params":{"id":"layer.group"}},{"op":"run_command","params":{"id":"layer.align.right"}}'
fliplook; RIGHTB=$(redshare $OUT/flip.png 382 12 16 16); STAYA=$(redshare $OUT/flip.png 12 12 16 16)
check "Align Right Edges on a group goes by what shows in it: B (grouped) at the right edge, A where it was ($CODE; $RIGHTB, $STAYA)" '[[ $CODE == 200 && "$RIGHTB" == 1.0 && "$STAYA" == 1.0 ]]'

# Image › Rotate by Angle… (rotate_canvas): a photo-like (opaque) 200 × 100 document turned 45° grows to 213 × 213 with
# the background colour (white) in the new corners; a transparent one stays transparent there; one undo.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 200, "height": 100, "background": "white", "name": "Turn45"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"select_all"},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"}'
flipreq '{"op":"rotate_canvas","params":{"degrees":45}}'
TURNED=$(size); fliplook; CORNERW=$(redshare $OUT/flip.png 2 2 10 10 ffffff); CENTRE=$(redshare $OUT/flip.png 96 96 20 20)
check "rotate_canvas 45°: 213x213, red in the middle, white (the background colour) in the corner ($CODE; $TURNED, red $CENTRE, white $CORNERW)" '[[ $CODE == 200 && "$TURNED" == 213x213 && "$CENTRE" == 1.0 && "$CORNERW" == 1.0 ]]'
curl -s -o /dev/null $H -X POST "$B/documents/$FLIP/undo"
BACK=$(size)
check "one undo gives 200x100 back ($BACK)" '[[ "$BACK" == 200x100 ]]'
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 200, "height": 100, "background": "transparent", "name": "Turn30"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"new_layer","params":{}},{"op":"select_all"},{"op":"fill","params":{"color":"#ff0000"}},{"op":"deselect"},{"op":"rotate_canvas","params":{"degrees":-30}}'
TURNED=$(size); fliplook; CORNERA=$(redshare $OUT/flip.png 1 1 8 8 ffffff); CORNERR=$(redshare $OUT/flip.png 1 1 8 8)
check "rotate_canvas −30° on a transparent image: 224x187 and the corners stay empty ($CODE; $TURNED, red $CORNERR)" '[[ $CODE == 200 && "$TURNED" == 224x187 && "$CORNERR" == 0.0 ]]'
# Paths turn with the image: a quarter turn by angle maps (10, 20) on 200 × 100 to (80, 10), as Rotate 90° Clockwise does.
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 200, "height": 100, "background": "white", "name": "TurnPath"}')
FLIP=$(py 'd["document"]["id"]')
flipreq '{"op":"add_path","params":{"points":[[10,20],[60,20]],"closed":false,"name":"P"}},{"op":"rotate_canvas","params":{"degrees":90}}'
curl -s --max-time 30 -o $OUT/d.json $H "$B/documents/$FLIP"; PT=$(dpy "','.join(str(round(v)) for v in d['paths'][0]['subpaths'][0]['points'][0])"); SZ=$(size)
check "rotate_canvas 90°: the path turns with the image ($CODE; $SZ, first point $PT)" '[[ $CODE == 200 && "$SZ" == 100x200 && "$PT" == 80,10 ]]'
# The import report is in GET document (nothing to report for a blank one).
doc; check "a blank document has no importReport" '[[ "$(dpy "\"importReport\" in d")" == False ]]'

rm -rf $OUT
echo "done at $(date +%H:%M:%S)"
(( fails == 0 )) && echo "passed" || echo "$fails failed"
exit $(( fails > 0 ))
