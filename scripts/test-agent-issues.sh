#!/bin/zsh
# The three reports of 2026-12-08 on GitHub (fltman/glimmer-native #1–#3), each step as the report gives it, through
# the API of the no-network copy (scripts/test-app.sh: GUI lock, no key, nothing paid).
#   #1 transform_layer's scaleX/scaleY are percent of the current size on a smart object too (and degrees add up).
#   #2 apply_filter on a smart object adds a smart filter; a fallback to another pixel layer leaves the active layer
#      as it was and names the layer it worked on, so the image added next lands above the one the caller had.
#   #3 DELETE /api/v1/documents/{id} closes a document the API opened; unsaved, only with {"discard": true}.
#
#   scripts/test-agent-issues.sh        (exit 0 = passed)
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_TEST_LIMIT=180 GLIMMER_NEEDS_FRONT=0 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
python3 -I - "$GLIMMER_PORT" <<'PY'
import json, struct, sys, urllib.request, urllib.error, zlib
base = f"http://127.0.0.1:{sys.argv[1]}/api/v1"
fails = 0
def call(method, path, body=None, content="application/json"):
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method, headers={"X-Glimmer-Agent": "1", "Content-Type": content})
    try:
        with urllib.request.urlopen(req, timeout=120) as r: return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        raw = e.read()
        try: return e.code, json.loads(raw)
        except ValueError: return e.code, {"raw": raw[:200].decode(errors="replace")}
def check(what, ok, detail=""):
    global fails
    print(("✔ " if ok else "✘ ") + what + ("" if ok or not detail else f": {detail}"))
    fails += 0 if ok else 1
def png(w, h, rgb):
    """An opaque PNG of one color."""
    row = b"\x00" + bytes(rgb) * w
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(row * h)) + chunk(b"IEND", b""))
def blank(name):
    code, d = call("POST", "/documents", {"width": 400, "height": 300, "background": "white", "name": name})
    assert code == 201, (code, d)
    return d["document"]["id"]
def steps(doc, *ops):
    return call("POST", f"/documents/{doc}/steps", {"steps": [{"op": o, "params": p} for o, p in ops]})
def width_after(answer):
    return (answer.get("results") or [{}])[-1].get("info", {}).get("bounds", {}).get("width")
def active(doc):
    return call("GET", f"/documents/{doc}")[1]["document"]["activeLayer"]

# A document the person has (the copy's start window, when there is one) is never closed through the API (#3).
code, d = call("GET", "/documents")
start = next((x for x in d.get("documents", []) if x.get("startDocument")), None)
if start:
    code, d = call("DELETE", f"/documents/{start['id']}", {"discard": True})
    check(f"#3 the person's start document is not closed ({code} {d.get('error', {}).get('reason')})",
          code == 409 and d.get("error", {}).get("reason") == "not_made_by_api", d)

# 1: scale by 50 twice is 25 %, smart object or pixels; also after fit=contain.
for smart in ("true", "false"):
    doc = blank(f"scale-{smart}")
    code, d = call("POST", f"/documents/{doc}/layers?fit=none&smartObject={smart}", png(200, 100, (200, 40, 40)), "image/png")
    widths = [d["layer"]["bounds"]["width"]]
    for _ in range(2):
        widths.append(width_after(steps(doc, ("transform_layer", {"scaleX": 50, "scaleY": 50}))[1]))
    check(f"#1 smartObject={smart}: scale 50 twice makes 200 → 100 → 50 (got {widths})", widths == [200, 100, 50])
doc = blank("scale-fit")
code, d = call("POST", f"/documents/{doc}/layers?fit=contain", png(800, 600, (40, 120, 200)), "image/png")
first = d["layer"]["bounds"]["width"]
after = width_after(steps(doc, ("transform_layer", {"scaleX": 50, "scaleY": 50}))[1])
check(f"#1 after fit=contain: 50 % of the fitted width (got {first} → {after})", first == 400 and after == 200)
# Degrees add up: 45 twice is 90, a 200 × 100 layer then stands 100 wide.
doc = blank("rotate")
call("POST", f"/documents/{doc}/layers?fit=none", png(200, 100, (60, 160, 60)), "image/png")
steps(doc, ("transform_layer", {"degrees": 45}))
after = width_after(steps(doc, ("transform_layer", {"degrees": 45}))[1])
check(f"#1 degrees 45 twice turns a smart object 90° (width {after}, wanted about 100)", after is not None and abs(after - 100) <= 2)

# 2: the report's steps.
doc = blank("filter")
code, d = call("POST", f"/documents/{doc}/layers?name=photo&fit=cover", png(400, 300, (90, 90, 200)), "image/png")
photo = d["layer"]["id"]
code, d = steps(doc, ("apply_filter", {"type": "gaussian_blur", "params": {"radius": 10}}))
info = (d.get("results") or [{}])[0].get("info", {})
check(f"#2 a filter on the smart object is a smart filter on it ({info})", code == 200 and info.get("layer") == photo and info.get("smartFilter") is True)
check("#2 the active layer is still the photo", active(doc)["id"] == photo)
# A layer with no pixels of its own active (an adjustment): the filter falls back, says where, and leaves it active.
code, d = steps(doc, ("add_adjustment", {"type": "black_white"}))
adjustment = d["results"][0]["info"]["layer"]
code, d = steps(doc, ("apply_filter", {"type": "gaussian_blur", "params": {"radius": 4}}))
info = (d.get("results") or [{}])[0].get("info", {})
check(f"#2 the fallback is named ({info})", code == 200 and info.get("name") == "Background" and info.get("fallback") is True)
check("#2 after the fallback the adjustment is still the active layer", active(doc)["id"] == adjustment)
code, d = call("POST", f"/documents/{doc}/layers?name=second&fit=none", png(100, 100, (240, 200, 0)), "image/png")
order = [l["name"] for l in call("GET", f"/documents/{doc}")[1]["document"]["layers"]]
check(f"#2 the next image lands on top (top first: {order})", order[0] == "second")

# 3: close what the API opened.
doc = blank("close")
code, d = call("DELETE", f"/documents/{doc}")
check(f"#3 unsaved, without discard: refused ({code} {d.get('error', {}).get('reason')})", code == 409 and d.get("error", {}).get("reason") == "unsaved_changes", d)
code, d = call("DELETE", f"/documents/{doc}", {"discrad": True})
check(f"#3 a misspelled body parameter is refused by name ({code})", code == 400 and "discrad" in d.get("error", {}).get("message", ""), d)
code, d = call("DELETE", f"/documents/{doc}", {"discard": True})
check(f"#3 with discard: closed ({code} {d})", code == 200 and d.get("closed") == doc)
code, d = call("GET", f"/documents/{doc}")
check(f"#3 and gone ({code})", code == 404)
code, d = call("GET", "/documents")
names = [x.get("name") for x in d.get("documents", [])]
check(f"#3 the other documents are still open ({len(names)})", "filter" in names and "close" not in names, names)
print(f"{fails} check(s) failed." if fails else "All checks passed.")
sys.exit(1 if fails else 0)
PY
