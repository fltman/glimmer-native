#!/bin/zsh
# Starts a test copy of the debug build, runs a command against it, and quits that copy
# (only it, by pid) when the command ends, fails or is interrupted.
#
#   scripts/test-app.sh <command> [args…]
#   scripts/test-app.sh zsh -c 'curl -s http://127.0.0.1:$GLIMMER_PORT/api/v1/status'
#
# The copy is the Debug build as a guest (scripts/guest-copy.sh, com.brattoo.glimmer.debug.guest): its own container,
# settings, saved windows and keychain item, so tests touch neither the real Glimmer nor the Debug build's own data
# (the Debug id's container is the one a person trying the Debug build uses: 2026-11-26 test runs left autosaved
# documents there). After the run the guest's container is emptied (scripts/guest-clean.sh). GLIMMER_TEST_APP picks
# another copy (the offline one); a copy with the plain Debug id is refused.
# The command gets GLIMMER_PID, GLIMMER_PORT and GLIMMER_APP. GLIMMER_ARGS adds launch arguments.
# The copy starts without restoring earlier windows, so the test sees only its own.
# The copy runs without OPENROUTER_API_KEY
# (no test spends money). It runs under the series' shared GUI lock through
# the-apps/tools/with-gui-lock.sh, which takes the lock atomically, never runs without it
# and releases only its own (exit 75: the lock wasn't free within GLIMMER_LOCK_WAIT seconds,
# default 600). Build first with scripts/test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
(( $# > 0 )) || { echo "Usage: $0 <command> [args…]"; exit 1; }
# The helper tools built before any lock is held, under the build lock if one is stale (never under the GUI lock).
if [[ "${GLIMMER_HOLDS_GUI_LOCK:-}" != 1 ]]; then scripts/build-test-tools.sh axread safekey window-shot || exit 1; fi
# The guest copy is made once, before the lock, and handed to the run under it.
if [[ -z "${GLIMMER_TEST_APP:-}" && "${GLIMMER_HOLDS_GUI_LOCK:-}" != 1 ]]; then
  GLIMMER_TEST_APP=$(scripts/guest-copy.sh | tail -1) || { echo "Couldn't make the guest copy."; exit 1; }
  export GLIMMER_TEST_APP GLIMMER_TEST_GUEST=1
fi
APP="${GLIMMER_TEST_APP:-}"
[[ -d "$APP" ]] || { echo "No test copy at ${APP:-(none)}: build first (scripts/test.sh)."; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)" != com.brattoo.glimmer.debug ]] \
  || { echo "$APP has the Debug build's own id: tests run in a guest or offline copy, never in its container."; exit 1; }

# Re-run this script under the shared lock; everything below runs only while it's held.
# The series' shared tools: THE_APPS_TOOLS, or the-apps/tools beside this repository, or in ~/Projekt.
TOOLS="${THE_APPS_TOOLS:-}"
if [[ -z "$TOOLS" ]]; then
  for candidate in "$PWD/../the-apps/tools" "$HOME/Projekt/the-apps/tools"; do
    if [[ -x "$candidate/with-gui-lock.sh" ]]; then TOOLS="$candidate"; break; fi
  done
fi
LOCKER="$TOOLS/with-gui-lock.sh"
IDLE="$TOOLS/user-idle.sh"
# Nobody at the Mac for 90 s before the copy starts (it comes to the front). Waited for first without the GUI lock, so
# a wait for the Mac to be free never holds up the other apps' runs (2026-11-26: an Allocations run sat under the
# lock waiting for idle while two siblings queued); then checked again under the lock, briefly.
# GLIMMER_IDLE_SECONDS: how long nobody must have touched the Mac, 90 by default; 0 when Anders has said "now"
# (2026-11-30: "när jag säger nu så kan du köra nu").
idle_for() {   # idle_for <seconds>: 0 once nobody has touched the Mac for 90 s, 1 if that didn't happen within <seconds>
  [[ -x "$IDLE" ]] || return 0
  (( ${GLIMMER_IDLE_SECONDS:-90} == 0 )) && return 0
  local waited=0
  until "$IDLE" --atleast ${GLIMMER_IDLE_SECONDS:-90} >/dev/null 2>&1; do
    (( waited >= $1 )) && return 1
    sleep 5; waited=$(( waited + 5 ))
  done
  (( waited > 0 )) && echo "▸ waited ${waited} s for an idle Mac"
  return 0
}
# A locked screen (it locks itself when nobody is at the Mac) lets no app come to the front: waited out here, without
# the lock, for up to GLIMMER_LOCKED_WAIT seconds (default 3600), and not counted against the idle wait.
# Locked: the session says so, or the login window is the front app (the screen saver's lock, before the session
# flag is set: 2026-11-26 a copy launched then and loginwindow kept the front).
screen_locked() {
  ioreg -n Root -d1 | grep -q CGSSessionScreenIsLocked && return 0
  [[ "$(lsappinfo list | awk '/\(in front\)/{f=1} f && /pid = /{match($0,/pid = [0-9]+/); print substr($0,RSTART+6,RLENGTH-6); exit}')" == "$(pgrep -x loginwindow | head -1)" ]]
}
if [[ "${GLIMMER_HOLDS_GUI_LOCK:-}" != 1 ]]; then
  locked=0
  while screen_locked; do
    (( locked >= ${GLIMMER_LOCKED_WAIT:-3600} )) && { echo "The screen stayed locked for ${GLIMMER_LOCKED_WAIT:-3600} s; the GUI lock was not taken."; exit 75; }
    (( locked == 0 )) && echo "▸ the screen is locked; waiting until it isn't"
    sleep 10; locked=$(( locked + 10 ))
  done
  idle_for "${GLIMMER_IDLE_WAIT:-600}" || { echo "The Mac was in use for ${GLIMMER_IDLE_WAIT:-600} s; the GUI lock was not taken."; exit 75; }
  [[ -n "$TOOLS" && -x "$LOCKER" ]] || { echo "Can't find with-gui-lock.sh: set THE_APPS_TOOLS to the-apps/tools."; exit 1; }
  # Inside the lock, under the series' supervisor: a time limit (GLIMMER_TEST_LIMIT seconds,
  # default 1800), and it ends when whoever started this script is gone, so a stopped agent
  # can't leave the app running on screen. The trap below then stops the test copy by its pid.
  SUPERVISOR="$TOOLS/run-supervised.sh"
  [[ -x "$SUPERVISOR" ]] || { echo "Can't find run-supervised.sh in $TOOLS."; exit 1; }
  # The supervisor's limit covers the short idle check under the lock too; the copy's own life is limited below (GLIMMER_TEST_LIMIT).
  exec "$LOCKER" glimmer --wait "${GLIMMER_LOCK_WAIT:-600}" -- "$SUPERVISOR" --timeout $(( ${GLIMMER_TEST_LIMIT:-1800} + ${GLIMMER_IDLE_UNDER_LOCK:-30} + 30 )) --watch "$PPID" -- env GLIMMER_HOLDS_GUI_LOCK=1 "$0" "$@"
fi
[[ "$(cat /tmp/gui-test.lock/owner 2>/dev/null)" == glimmer ]] || { echo "Not holding the GUI lock; not starting."; exit 75; }

# Each copy this script starts is recorded (build/test-copies/<pid>: its program and its start time), and stopped by
# that pid only while the pid is still that program, started then: a pid macOS has given to something else since is
# never touched, and nothing is stopped by its name. TERM first, KILL if TERM hasn't ended it in 5 s: on 2026-11-26
# two copies (16521, 83393) were still running long after their runs, TERM alone hadn't ended them.
RECORDS="$PWD/build/test-copies"
started_at() { ps -o lstart= -p "$1" 2>/dev/null | awk '{$1 = $1; print}'; }
same_copy() {   # same_copy <pid> <app> <start>: the pid is still that copy's program, started at that time
  [[ "$1" == <-> && "$(ps -o comm= -p "$1" 2>/dev/null)" == "$2/Contents/MacOS/Glimmer" && "$(started_at "$1")" == "$3" ]]
}
stop_copy() {   # stop_copy <pid> <app> <start>
  same_copy "$@" || return 0
  kill -TERM "$1" 2>/dev/null || true
  for _ in {1..20}; do same_copy "$@" || return 0; sleep 0.25; done
  echo "▸ the test copy (pid $1) didn't end on TERM within 5 s; stopped with KILL"
  same_copy "$@" && { kill -KILL "$1" 2>/dev/null || true; }
  for _ in {1..20}; do same_copy "$@" || return 0; sleep 0.25; done
  echo "▸ the test copy (pid $1) is still running"
  return 1
}
PID=""
cleanup() {  # stops only this test copy; with-gui-lock.sh releases the lock
  [[ -n "${COPY_WATCH:-}" ]] && kill "$COPY_WATCH" 2>/dev/null
  # The copy first, then its warnings: a slow log read must never leave it running.
  if [[ -n "$PID" && -n "${PID_START:-}" ]]; then
    stop_copy "$PID" "$APP" "$PID_START" && rm -f "$RECORDS/$PID"
  fi
  [[ -n "$PID" && -n "${STARTED:-}" ]] && warnings
  # The guest's container emptied of what the run left (autosaved documents, window state, link journal), and said.
  if [[ "${GLIMMER_TEST_GUEST:-}" == 1 && "${GLIMMER_HOLDS_GUI_LOCK:-}" == 1 ]] && { [[ -z "$PID" ]] || ! kill -0 "$PID" 2>/dev/null; }; then
    scripts/guest-clean.sh 2>&1 | sed 's/^/▸ guest-clean: /'
  fi
}
trap cleanup EXIT INT TERM

# A copy an earlier run left behind (its record still here) is stopped before this one starts, by its recorded pid.
mkdir -p "$RECORDS"
for record in "$RECORDS"/<->(N); do
  left_app=$(sed -n 1p "$record"); left_start=$(sed -n 2p "$record")
  if same_copy "${record:t}" "$left_app" "$left_start"; then
    echo "▸ a test copy an earlier run left running (pid ${record:t}, started $left_start) is stopped first"
    stop_copy "${record:t}" "$left_app" "$left_start" || exit 1
  fi
  rm -f "$record"
done
BEFORE=" $( (pgrep -x Glimmer || true) | tr "\n" " ") "
# GLIMMER_FAKE_SERVICE=http://127.0.0.1:<port>: the copy calls a stand-in on this Mac instead of OpenRouter, with a key that
# is no key (scripts/test-service-failures.sh). Refused for any other address, so no test can send a paid request anywhere.
KEYENV=(-u OPENROUTER_API_KEY)
if [[ -n "${GLIMMER_FAKE_SERVICE:-}" ]]; then
  [[ "$GLIMMER_FAKE_SERVICE" == http://127.0.0.1:* ]] || { echo "GLIMMER_FAKE_SERVICE must be on 127.0.0.1."; exit 1; }
  KEYENV=(OPENROUTER_API_KEY=not-a-key-for-the-stand-in)
  GLIMMER_ARGS="-ai.endpoint $GLIMMER_FAKE_SERVICE ${GLIMMER_ARGS:-}"
fi
# The tests look for the app's English words (menus, sheets), so the copy speaks English whatever this Mac's language is,
# unless the test chose a language itself (GLIMMER_ARGS with -AppleLanguages).
[[ "${GLIMMER_ARGS:-}" == *"-AppleLanguages"* ]] || GLIMMER_ARGS="-AppleLanguages (en) ${GLIMMER_ARGS:-}"
# No link journal: a test copy must not open what another run left waiting (the journal has its own test, test-linked-restart.sh).
[[ "${GLIMMER_ARGS:-}" == *"-linkJournal"* ]] || GLIMMER_ARGS="-linkJournal NONE ${GLIMMER_ARGS:-}"
# Idle again now that the lock is held (the wait for the lock may have been long): GLIMMER_IDLE_UNDER_LOCK seconds at
# most, default 30, and then the lock goes back (exit 75) instead of being held while someone works.
idle_for "${GLIMMER_IDLE_UNDER_LOCK:-30}" || { echo "Someone is using the Mac; the GUI lock is given back and the test copy was not started."; exit 75; }
env $KEYENV open -n "$APP" --args -skipWelcome -skipAgentSplash -quiet YES -ai.noKeychain YES -ApplePersistenceIgnoreState YES ${=GLIMMER_ARGS:-}
PORT=""
for _ in {1..80}; do
  if [[ -z "$PID" ]]; then
    for p in $(pgrep -x Glimmer || true); do  # only to find it; it's stopped by this pid alone
      # Taken only with its start time read: without it the copy couldn't be told apart, and so couldn't be stopped.
      if [[ "$BEFORE" != *" $p "* && "$(ps -o comm= -p "$p")" == "$APP/Contents/MacOS/Glimmer" ]]; then
        start=$(started_at "$p")
        if [[ -n "$start" ]]; then PID=$p; PID_START=$start; print -r -- "$APP"$'\n'"$PID_START" > "$RECORDS/$PID"; fi
      fi
    done
  fi
  if [[ -n "$PID" ]]; then
    PORT=$(lsof -nP -a -p "$PID" -iTCP -sTCP:LISTEN 2>/dev/null | awk -F: '/LISTEN/ {split($2, a, " "); print a[1]; exit}' || true)
    if [[ -n "$PORT" ]]; then break; fi
  fi
  sleep 0.25
done
[[ -n "$PID" && -n "$PORT" ]] || { echo "The test copy didn't start its agent server."; exit 1; }
# The copy lives at most GLIMMER_TEST_LIMIT seconds (the budget), counted from its start.
( sleep ${GLIMMER_TEST_LIMIT:-1800}; same_copy "$PID" "$APP" "$PID_START" && { echo "▸ the test copy reached its limit of ${GLIMMER_TEST_LIMIT:-1800} s; stopped"; stop_copy "$PID" "$APP" "$PID_START"; } ) &
COPY_WATCH=$!
# A key in the environment is allowed in one case only: the one that is no key, in a copy pointed at the stand-in on this Mac.
ENVKEYS=$( (ps eww -p "$PID" | grep -o "OPENROUTER_API_KEY=[^ ]*" || true) | sort -u)
if [[ -n "$ENVKEYS" ]]; then
  if [[ -n "${GLIMMER_FAKE_SERVICE:-}" && "$ENVKEYS" == "OPENROUTER_API_KEY=not-a-key-for-the-stand-in" && "$(ps -o command= -p "$PID")" == *"-ai.endpoint http://127.0.0.1:"* ]]; then :
  else echo "The test copy has an OpenRouter key in its environment."; exit 1; fi
fi
echo "▸ Test copy pid $PID on port $PORT"
# The copy must come to the front by its own launch. macOS may refuse it (cooperative activation, or the screen locked
# meanwhile): then the run stops at once instead of sending input to another app. Checked without AppleScript, by the
# front app's pid (lsappinfo). GLIMMER_NEEDS_FRONT=0 for a run that only talks to the copy's API.
front_pid() { lsappinfo list | awk '/\(in front\)/{f=1} f && /pid = /{match($0,/pid = [0-9]+/); print substr($0,RSTART+6,RLENGTH-6); exit}'; }
if [[ "${GLIMMER_NEEDS_FRONT:-1}" == 1 ]]; then
  for _ in {1..20}; do [[ "$(front_pid)" == "$PID" ]] && break; sleep 0.25; done
  [[ "$(front_pid)" == "$PID" ]] || { echo "The test copy didn't come to the front (pid $(front_pid) is); stopped before any input."; exit 75; }
fi
# AppKit's and SwiftUI's own warnings while the copy ran, from its log: a table view's delegate called reentrantly, a
# view publishing changes while it is being updated, constraints that can't all hold, the Main Thread Checker.
# /usr/bin/log by its path: in zsh a bare `log` is the builtin that lists logins, and found nothing (2026-11-26).
STARTED=$(date '+%Y-%m-%d %H:%M:%S')
warnings() {
  local found
  found=$(/usr/bin/log show --style compact --start "$STARTED" --predicate "processID == $PID" 2>/dev/null \
    | grep -E "reentrant operation|Publishing changes from within view updates|Unable to simultaneously satisfy constraints|Main Thread Checker" \
    | sed -E 's/^[^ ]+ [^ ]+ +//' | sort | uniq -c | sort -rn | head -10)
  [[ -n "$found" ]] && { echo "▸ AppKit and SwiftUI warnings from the test copy:"; echo "$found" | sed 's/^/    /'; }
  return 0
}
GLIMMER_PID=$PID GLIMMER_PORT=$PORT GLIMMER_APP=$APP "$@"
