# Keys and the front check for GUI test scripts, to the test copy's own pid only (sourced; set GUI_PID first).
# Series rule: synthetic input goes only to the app under test, checked before every key. System Events sent keys to
# whatever app was in front, and its "set frontmost" reached any app (2026-11-26), so nothing here uses it:
# - keys: build/safekey (scripts/safekey.swift) posts to the pid, and refuses unless that pid is the front app;
# - the front: checked, never forced. The copy comes to the front by its own launch (scripts/test-app.sh checks that);
#   if something else has taken it, the key is not sent and the step says so.
# - menus: the-apps/tools/safemenu; buttons: build/axread --press; a sheet's texts: build/axread --sheet.
[[ build/safekey -nt scripts/safekey.swift ]] || xcrun swiftc -O -o build/safekey scripts/safekey.swift 2>/dev/null || { echo "Couldn't build scripts/safekey.swift"; exit 1; }
[[ build/axread -nt scripts/axread.swift ]] || xcrun swiftc -O -o build/axread scripts/axread.swift 2>/dev/null || { echo "Couldn't build scripts/axread.swift"; exit 1; }
isfront() { build/safekey --pid "$GUI_PID" front >/dev/null 2>&1; }
# The old "bring it to the front" is a check now: it says when the copy isn't in front, and the keys after it refuse.
front() { isfront || echo "▸ the test copy (pid $GUI_PID) isn't in front; keys to it are refused until it is"; sleep 0.3; return 0; }
# press <key code> [--cmd] [--shift] [--opt] [--ctrl]: one key to the copy, only while it is in front.
press() { local said; said=$(build/safekey --pid "$GUI_PID" key "$@" 2>&1) || { echo "✘ ${said:-key $1 not sent}"; return 1; }; sleep 0.6; }
# typetext <text>: the text as typed characters, only while the copy is in front.
typetext() { local said; said=$(build/safekey --pid "$GUI_PID" type "$1" 2>&1) || { echo "✘ ${said:-text not typed}"; return 1; }; }
