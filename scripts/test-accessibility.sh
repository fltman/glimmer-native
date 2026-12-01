#!/bin/zsh
# Reads Glimmer through the accessibility API with content in place: a conversation in the
# Assistant, a job list, many layers and history steps, every sheet and alert, the link bar
# in its states, Settings › AI with a loaded model list, and Agent Access. After each state:
# the-apps/tools/axaudit --strict (no unnamed controls) and a full read of every element
# (scripts/axread.swift), and the app must still be running. Empty panels proved too little:
# on 2026-11-16 a message in the Assistant crashed the app for anyone using VoiceOver.
#
#   scripts/test-accessibility.sh                          (no network: the offline copy)
#   GLIMMER_NETWORK_TESTS=1 scripts/test-accessibility.sh  (also Settings › AI with Berget's public model list)
#
# Runs the Debug copy through scripts/test-app.sh (GUI lock, supervisor, no key). The states
# come from the debug build's fixtures (App/DebugFixtures.swift). Exit 0 = all passed.
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${GLIMMER_PORT:-}" ]]; then
  scripts/build-test-tools.sh axread window-shot || exit 1   # under the build lock, before the GUI lock
  # The picture services are hidden until each has been tried; the test copy shows them, with fal chosen and agreed to.
  # GLIMMER_LANG=sv: the same pass with the copy in Swedish. Every text looked for is named as the source
  # names it and resolved through the catalogue (scripts/catalog-text.py), so one script serves both.
  [[ "${GLIMMER_LANG:-en}" == en ]] || GLIMMER_ARGS="-AppleLanguages (${GLIMMER_LANG}) -AppleLocale ${GLIMMER_LANG}_SE ${GLIMMER_ARGS:-}"
  ARGS="-ai.textProvider berget -ai.textModel.berget glimmer-test/not-a-model -ai.imageProvider fal -ai.imageNoticeShown.fal YES ${GLIMMER_ARGS:-}"
  if [[ "${GLIMMER_NETWORK_TESTS:-0}" == 1 ]]; then
    # NETWORK TEST, on purpose: Settings › AI is read with Berget's public model list loaded (no key).
    GLIMMER_ARGS="$ARGS" exec scripts/test-app.sh "$0"
  fi
  # The default: a copy that macOS lets make no connection at all (scripts/offline-copy.sh),
  # so nothing here can reach beyond this Mac.
  COPY=$(scripts/offline-copy.sh | tail -1) || exit 1
  GLIMMER_ARGS="$ARGS" GLIMMER_TEST_APP="$COPY" exec scripts/test-app.sh "$0"
fi
TOOLS="${THE_APPS_TOOLS:-}"
for candidate in "$PWD/../the-apps/tools" "$HOME/Projekt/the-apps/tools"; do [[ -z "$TOOLS" && -x "$candidate/axaudit/axaudit" ]] && TOOLS="$candidate"; done
AUDIT="$TOOLS/axaudit/axaudit"; MENU="$TOOLS/safemenu/safemenu"
B=http://127.0.0.1:$GLIMMER_PORT/api/v1
H=(-H 'X-Glimmer-Agent: 1' -H 'Content-Type: application/json')
fails=0
ok() { echo "✔ $1"; }
bad() { echo "✘ $1"; fails=$((fails + 1)); }
GUI_PID=$GLIMMER_PID; source scripts/gui-input.sh   # keys to the copy's pid only, the front checked, no System Events
fixture() { [[ "$(curl -s --max-time 10 -o /dev/null -w '%{http_code}' $H -X POST "$B/debug/fixture" -d "{\"name\":\"$1\"}")" == 200 ]]; }
steps() { curl -s --max-time 60 -o /dev/null $H -X POST "$B/documents/$ID/steps" -d "{\"steps\":[$1]}"; }
# read_state <name> <text that must be among what was read> [seconds to wait first]
# Audits and reads everything on screen now. The app must survive both, and the expected
# text must have been read: a state that never appeared can't pass as "nothing wrong found".
LANG_="${GLIMMER_LANG:-en}"; SHOTS=build/a11y-shots$([[ $LANG_ == en ]] || echo "-$LANG_")
T() { scripts/catalog-text.py "$LANG_" "$1"; }                          # a text of the app, as a pattern, in the copy's language
M() { scripts/catalog-text.py --exact "$LANG_" "$1" | sed 's/\\\(.\)/\1/g'; }  # the same as plain words, for a menu title
shots=0; mkdir -p $SHOTS; rm -f $SHOTS/*.png
TITLES=build/a11y-titles-$LANG_.txt; : > "$TITLES"
read_state() {
  sleep "${3:-1.2}"
  local audit; audit=$("$AUDIT" --pid $GLIMMER_PID --strict 2>&1); local code=$?
  local all; all=$(perl -e 'alarm 60; exec @ARGV' build/axread $GLIMMER_PID 2>&1)
  local seen; seen=$(echo "$all" | tail -1)
  if ! kill -0 $GLIMMER_PID 2>/dev/null; then bad "$1: the app is gone after being read"; echo "    $seen"; exit 1; fi
  local want; want=$(T "$2")
  if ! echo "$all" | grep -qE -- "$want"; then bad "$1: “$2” was not on screen$([[ $LANG_ == en ]] || echo " (in $LANG_: $(echo "$want" | sed 's/\\//g' | cut -c1-70))"), so this state was not read ($seen)"; return; fi
  # What the state is about is brought into view first: a picture of the top of a window is not a look at what is further down.
  perl -e 'alarm 15; exec @ARGV' build/axread $GLIMMER_PID --show any "$(echo "$want" | sed 's/\\\(.\)/\1/g; s/\.\*.*//')" >/dev/null 2>&1; sleep 0.4
  # A picture of each state too (the app's own windows only): a read does not see a sheet that is cut off or a label that wraps.
  # Every menu item and every button of this state, for the Title Case check at the end.
  perl -e 'alarm 60; exec @ARGV' build/axread $GLIMMER_PID --titles >> "$TITLES" 2>/dev/null
  shots=$((shots + 1)); build/window-shot $GLIMMER_PID $SHOTS "$(printf '%02d' $shots)-$(echo "$1" | tr -c 'A-Za-z0-9' '-' | cut -c1-48)" >/dev/null 2>&1
  if (( code == 0 )); then ok "$1 ($seen; $(echo "$audit" | tail -1 | cut -d: -f1))"; else bad "$1: $(echo "$audit" | grep -E "UNNAMED|WEAK|OPAQUE|VALUE|SILENT|SAMEID" | head -3 | tr '\n' ' ')"; fi
}

ID=$(curl -s --max-time 60 -H 'X-Glimmer-Agent: 1' -H 'Content-Type: image/jpeg' -X POST --data-binary @site/source-images/mug.jpg "$B/documents?name=accessibility" | python3 -c 'import sys,json;print(json.load(sys.stdin)["document"]["id"])')
[[ -n "$ID" ]] || { echo "Couldn't open a document."; exit 1; }
# Many layers of several kinds, and a history to go with them.
for i in 1 2 3 4; do
  steps "{\"op\":\"add_text\",\"params\":{\"text\":\"Layer $i\",\"y\":$((200 * i))}},{\"op\":\"add_adjustment\",\"params\":{\"type\":\"black_white\"}},{\"op\":\"new_layer\",\"params\":{\"name\":\"Paint $i\"}}"
done
steps '{"op":"select_rect","params":{"x":300,"y":300,"width":400,"height":300}}'
front
read_state "the document with a selection (selection bar)" "Deselect"

"$MENU" --pid $GLIMMER_PID --check "$(M Edit)" "$(M "Heal Selection")" >/dev/null 2>&1 && ok "Edit › Heal Selection is there and enabled" || bad "Edit › Heal Selection"
# Every menu, walked: each item named.
menus=$("$AUDIT" --pid $GLIMMER_PID --menus --strict 2>&1); mcode=$?
if (( mcode == 0 )); then ok "the menus, walked ($(echo "$menus" | tail -1 | cut -c1-90))"; else bad "the menus: $(echo "$menus" | grep -E "UNNAMED|WEAK|OPAQUE|VALUE|SILENT|SAMEID" | head -3 | tr '\n' ' ')"; fi
# The side panel, each tab with content.
fixture panel:layers && read_state "the Layers panel with 13 layers" "Paint 4" || bad "fixture panel:layers"
fixture panel:paths && read_state "the Paths tab" "Paths" || bad "fixture panel:paths"
fixture panel:channels && read_state "the Channels tab" "Channels" || bad "fixture panel:channels"
fixture panel:history && read_state "the History tab with steps, named by what the agent did" "Select Rectangle" || bad "fixture panel:history"
fixture assistant && read_state "the Assistant: requests, a plan with a failed and a skipped step, an error, a refusal" "Claude declined this request (cyber). Nothing was changed." || bad "fixture assistant"
read_state "the plan's failed step says why" "No font named “Nope” is installed."
fixture waiting && read_state "a plan and a command that wait for Run, because the request didn't name them" "I think you mean Rasterize Layer. You didn't name it, so it waits for you." || bad "fixture waiting"
read_state "an extra step the model added, offered and waiting" "The assistant also suggests Auto Enhance, which you didn't ask for. Run it now on the picture as it is?"
fixture paidPlan && read_state "a plan with a paid step: the price is not known, and the tick for the service" "Price not known in advance" || bad "fixture paidPlan"
if [[ "$(build/axread $GLIMMER_PID --enabled AXButton "$(M "Run")")" == disabled ]]; then ok "Run on that plan is off until the tick is made"; else bad "Run on a paid plan is not off before the tick"; fi
fixture paidPanel && read_state "the Harmonize panel: the price is not known, the tick, its button off" "Harmonize Layer" || bad "fixture paidPanel"
if [[ "$(build/axread $GLIMMER_PID --enabled AXButton "$(M "Harmonize Layer")")" == disabled ]]; then ok "Harmonize Layer is off until the tick is made"; else bad "Harmonize Layer is not off before the tick"; fi
fixture refusedPlan && read_state "a plan that can't run because a step would be refused: said, and no Run" "The plan asks Exposure for a setting it doesn't have (brightness), so it can't run. Nothing was changed. Ask again, perhaps in other words." || bad "fixture refusedPlan"
fixture jobs && read_state "the job list: running, failed, done with a cost, canceled" "OpenRouter rejected the API key." || bad "fixture jobs"
fixture clear   # the job list's running job must not put its spinner in the pictures that follow

# The link bar.
fixture linked && read_state "the bar of a linked document" "Editing frame-0412.png for Flimmer. Command-S saves it back." || bad "fixture linked"
fixture brokenLink && read_state "the bar of a document whose link is broken" "no longer where it was" || bad "fixture brokenLink"
fixture clear

# Every sheet and alert, one at a time; Escape closes it.
alert() { fixture $1 && read_state "alert: $1" "$2" || bad "fixture $1"; front; press 53; fixture clear; sleep 0.4; }
alert healWarning "The area is 203 px across at its thickest. Heal Selection gives good results up to about 120 px; beyond that the fill may smear or repeat."
alert firstUse "a small picture of it"
alert firstUseNoPictures "takes no pictures, so none is sent"
alert cantSee "This model can't look at pictures"
alert unknownTextPrice "You are asked this once for"
alert error "Couldn't save photo.png: The file “photo.png” couldn’t be opened because you don’t have permission to view it."
fixture imageSize && read_state "sheet: Image Size" "Image Size" 1.5 || bad "fixture imageSize"; front; press 53; fixture clear; sleep 0.5
fixture canvasSize && read_state "sheet: Canvas Size" "Canvas Size" 1.5 || bad "fixture canvasSize"; front; press 53; fixture clear; sleep 0.5

# More of the window (2026-11-30, the coordinator: all main panels, the omnibar, the Layers panel's properties, the
# sheets): the Photoshop and price sheets, Export, Export for Web, Batch Process, the omnibar with its rows, the
# Properties of a Curves and an Exposure layer, the brush's options.
fixture psdExport && read_state "sheet: Export as Photoshop File" "Export as Photoshop File" 1.5 || bad "fixture psdExport"; front; press 53; fixture clear; sleep 0.5
fixture paidQuestion && read_state "the price question of a paid picture job" "Generate “a red balloon”" 1 || bad "fixture paidQuestion"; front; press 53; fixture clear; sleep 0.5
sheet_from_menu() {   # sheet_from_menu <name> <text that must be read> <menu> <item>
  front; "$MENU" --pid $GLIMMER_PID "$(M "$3")" "$(M "$4")" >/dev/null 2>&1 && read_state "$1" "$2" 1.5 || bad "$1: $3 › $4 didn't open"
  front; press 53; sleep 0.6
}
sheet_from_menu "sheet: Export" "Format" "File" "Export…"
sheet_from_menu "sheet: Export for Web" "Limit file size" "File" "Export for Web…"
sheet_from_menu "sheet: Batch Process" "Images" "File" "Batch Process…"
front; press 40 --cmd; sleep 1; typetext "add layer mask"   # the palette opens before the typing (a second is enough here)
# The document has a selection (above): the usual mask command then reads as Reveal Selection (a6512f5).
read_state "the omnibar with its rows (⌘K, “add layer mask”, with a selection)" "Add Layer Mask (Reveal Selection)" 1.5
front; press 53; sleep 0.3; press 53; sleep 0.4
fixture panel:layers
steps '{"op":"add_adjustment","params":{"type":"curves"}}' && read_state "the Properties of a Curves layer" "RGB curve" 1.2 || bad "the Curves layer's properties"
steps '{"op":"add_adjustment","params":{"type":"exposure"}}' && read_state "the Properties of an Exposure layer" "Exposure" 1.2 || bad "the Exposure layer's properties"
front; press 11; read_state "the brush's options bar" "Hardness" 0.8 || bad "the brush's options"
front; press 9; sleep 0.3   # V: back to Move

# Agent Access, with its selectable "text for your agent".
fixture splash && read_state "Agent Access (the splash)" "Text for your agent" 1.5 || bad "fixture splash"
front; press 53

# Settings › AI with a model list loaded from the service.
front; "$MENU" --pid $GLIMMER_PID "Glimmer" "$(M "Settings…")" >/dev/null 2>&1; sleep 1.5
perl -e 'alarm 20; exec @ARGV' build/axread $GLIMMER_PID --press AXButton AI >/dev/null 2>&1   # the Settings toolbar's AI tab
sleep 5
if [[ "${GLIMMER_NETWORK_TESTS:-0}" == 1 ]]; then
# The chosen model is one Berget doesn't have, so "(no longer listed)" shows only once the
# service's list has loaded (it needs the network; Berget's list is public, no key).
read_state "Settings › AI with Berget's model list loaded" "glimmer-test/not-a-model (no longer listed)"
# Open the Model menu and read the names in it, as they came from the service.
(perl -e 'alarm 20; exec @ARGV' build/axread $GLIMMER_PID --press AXPopUpButton Model >/dev/null 2>&1 &)
sleep 2
listed=$(perl -e 'alarm 60; exec @ARGV' build/axread $GLIMMER_PID 2>/dev/null | grep -cE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.:-]+$')
kill -0 $GLIMMER_PID 2>/dev/null || { bad "the app is gone after the Model menu was read"; exit 1; }
if (( listed > 0 )); then ok "the Model menu's names were read ($listed model ids from Berget's list)"; else bad "no model name was read from the open Model menu"; fi
press 53
else
read_state "Settings › AI with Berget chosen (no network: the model list is not loaded)" "Berget"
echo "– the model list from the service is a network test: GLIMMER_NETWORK_TESTS=1 scripts/test-accessibility.sh"
fi

echo
# The picture service chosen in Settings › AI (hidden in release builds until a service is offered).
read_state "Settings › AI, Pictures with fal chosen" "Model for editing"
read_state "Settings › AI, Pictures: the tick that the service states no price in advance" "Glimmer cannot say what a picture costs before it is made. Until this is ticked, the buttons that make pictures stay gray. Untick it to be asked again."

# English buttons and menu items in Title Case (SIBLINGS.md, "Språk"): every menu item, and every button of the states read above,
# as the running app names them, so titles that come from a variable or a register are checked too.
if [[ $LANG_ == en ]]; then
  if case_report=$(scripts/check-title-case.py "$TITLES"); then ok "$case_report"; else echo "$case_report" | sed 's/^/    /'; bad "buttons or menu items that are not in Title Case (above)"; fi
fi

# The manual against the menus as they are now, and the kept copy of the menus against them (Config/menus-en.txt is
# what scripts/check-manual.py reads in the commit gate; the system's Window menu, the Undo item's changing name and
# macOS's own Quit and Keep Windows, which comes and goes with System Settings › Desktop & Dock, are left out).
if [[ $LANG_ == en ]]; then
  perl -e 'alarm 60; exec @ARGV' build/axread $GLIMMER_PID --menus 2>/dev/null | grep -v "^Window › \|^Edit › Undo\|^Glimmer › Quit and Keep Windows" > build/menus-live.txt
  if manual_report=$(scripts/check-manual.py build/menus-live.txt); then ok "$manual_report"; else echo "$manual_report" | sed 's/^/    /'; bad "the manual names menu items or shortcuts the app does not have (above)"; fi
  if cmp -s build/menus-live.txt Config/menus-en.txt; then ok "the kept copy of the menus is what the app has"; else diff build/menus-live.txt Config/menus-en.txt | head -12 | sed 's/^/    /'; bad "the menus differ from Config/menus-en.txt (above): copy build/menus-live.txt over it when the change is meant"; fi
fi

MODE=$([[ "${GLIMMER_NETWORK_TESTS:-0}" == 1 ]] && echo "NETWORK TEST (Berget's public model list was fetched)" || echo "no network (a copy that can make no connection)")
# What was read is the debug build, which has every switched feature. A release has only those
# set to YES in Config/Features.xcconfig; what is read here beyond them does not ship yet.
SHIP=$(grep -E '^GLIMMER_[A-Z]+ *= *YES' Config/Features.xcconfig | sed 's/GLIMMER_//; s/ *=.*//' | tr '\n' ' ')
HELD=$(grep -E '^GLIMMER_[A-Z]+ *= *NO' Config/Features.xcconfig | sed 's/GLIMMER_//; s/ *=.*//' | tr '\n' ' ')
echo "Switched features in the build that was read: all on (debug). In a release: on: ${SHIP:-none}; off: ${HELD:-none}."
echo "Language of the copy: $LANG_. Pictures of each state: $SHOTS."
if (( fails == 0 )); then echo "All accessibility checks passed. Run: $MODE."; else echo "$fails accessibility check(s) failed."; exit 1; fi
