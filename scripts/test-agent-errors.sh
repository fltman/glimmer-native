#!/bin/zsh
# The order in which a request of steps is refused, the same in every app of the series (the-apps COMFORT.md, from
# Flimmer's K2a): what is wrong with the request itself, then the document, then what is missing, then what it costs.
# Each condition alone, then each pair, where the earlier one must win. Run through the API of an offline test copy,
# with no key: nothing paid is ever sent.
#
#   scripts/test-agent-errors.sh        (starts an offline test copy under the GUI lock; exit 0 = passed)
#
# Before all of them, by design: a POST without the X-Glimmer-Agent header is refused (403). It is no sign-in but
# the guard that keeps a web page from posting to the app, so no body is read without it.
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_TEST_LIMIT=180 GLIMMER_NEEDS_FRONT=0 GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
B=http://127.0.0.1:$GLIMMER_PORT/api/v1
H=(-H 'X-Glimmer-Agent: 1')
OUT=$(mktemp -d); fails=0
ok() { echo "✔ $1"; }
bad() { echo "✘ $1"; fails=$((fails + 1)); }
py() { python3 -I -c "import sys,json;d=json.load(open('$OUT/r.json'));print($1)" 2>/dev/null; }
# post <document> <steps> [extra fields]: the answer's code in CODE, its body in r.json.
post() { CODE=$(curl -s --max-time 60 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents/$1/steps" -d "{\"steps\":[$2]${3:+,$3}}"); }
said() { py 'd.get("error",{}).get("message","") + " " + str(d.get("error",{}).get("reason","")) + " " + str(d.get("error",{}).get("code",""))'; }
expect() {   # expect <what> <code> <words in the answer>
  local words=$(said)
  if [[ $CODE == $2 && "$words" == *"$3"* ]]; then ok "$1 ($CODE)"; else bad "$1: wanted $2 with “$3”, got $CODE: ${words:0:200}"; fi
}

CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' $H -H 'Content-Type: application/json' -X POST "$B/documents" -d '{"width": 200, "height": 150, "background": "white", "name": "Errors"}')
DOC=$(py 'd["document"]["id"]')
[[ $CODE == 201 && -n $DOC ]] && ok "a blank document opens" || { bad "a blank document opens ($CODE)"; exit 1; }
GONE=00000000-0000-4000-8000-000000000000
UNKNOWN='{"op":"no_such_op"}'
PAID='{"op":"inpaint_selection","params":{"prompt":"a cloud"}}'
SHRINK='{"op":"contract_selection","params":{"radius":5}}'
SELECT='{"op":"select_rect","params":{"x":20,"y":20,"width":50,"height":50}}'
post $DOC '{"op":"deselect"}'

echo "── each alone"
post $DOC "$UNKNOWN";                 expect "the request: an unknown op" 404 'unknown op'
post $GONE "$SELECT";                 expect "the document: one that isn't open" 404 'No open document'
post $DOC "$SHRINK";                  expect "what is missing: a selection" 422 'no_selection'
post $DOC "$SELECT";  post $DOC "$PAID"; expect "what it costs: a paid step without allowPaid" 402 'allowPaid'
post $DOC "$PAID" '"allowPaid": true'; expect "what it costs: a paid step with no key" 402 'needs a key'
post $DOC '{"op":"deselect"}'

echo "── each pair: the earlier one is said"
post $GONE "$UNKNOWN";                expect "the request before the document" 404 'unknown op'
post $DOC "$SELECT"
post $DOC "$PAID,$UNKNOWN";           expect "the request before the price, also in a later step" 404 'unknown op'
post $DOC '{"op":"deselect"}'
post $GONE "$SHRINK";                 expect "the document before what is missing" 404 'No open document'
post $GONE "$PAID";                   expect "the document before the price" 404 'No open document'
post $DOC "$PAID";                    expect "what is missing before the price" 422 'no_selection'
post $DOC "$PAID" '"allowPaid": true'; expect "what is missing before a missing key" 422 'no_selection'
post $DOC "$SELECT,$PAID";            expect "a selection made by an earlier step counts: then the price" 402 'allowPaid'

echo "── the guard before all of them"
CODE=$(curl -s --max-time 30 -o $OUT/r.json -w '%{http_code}' -H 'Content-Type: application/json' -X POST "$B/documents/$GONE/steps" -d "{\"steps\":[$UNKNOWN]}")
expect "no X-Glimmer-Agent header: refused before anything is read" 403 'X-Glimmer-Agent'

echo
(( fails == 0 )) && echo "All passed." || echo "$fails check(s) failed."
exit $(( fails > 0 ))
