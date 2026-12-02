#!/bin/zsh
# Commits only when the checks pass. A failing check leaves nothing committed and nothing
# newly staged. (2026-11-16: a commit went in with a site test failing, because the commit
# was chained after the checks without their result deciding it.)
#
#   scripts/commit-checked.sh <file with the commit message>
#   GLIMMER_COMMIT_FULL=1 scripts/commit-checked.sh <file>      (the whole suite: when a block merges into main)
#   GLIMMER_COMMIT_RELEASE=1 scripts/commit-checked.sh <file>   (the whole suite, the release build and its binary check)
#
# Targeted (the-apps SIBLINGS.md 60820e0, Anders 2026-11-30): every commit runs the fast source checks and the site
# build in strict mode, plus a build and the tests for what changed: the package target and the targets that depend
# on it directly, their test targets, and the Debug build when the package's sources or the app changed. The whole
# suite (every test target, the …AloneTests, the timing tests) runs with GLIMMER_COMMIT_FULL=1 when a block merges
# into main, and before every release (release.sh runs scripts/test.sh). Package.swift, Config/ (the package reads
# Features.xcconfig) and the shared test support make a commit full by themselves. Still judged by the exit code;
# the tree still stands still. Each check's whole output is kept in build/commit-check/.
set -uo pipefail
# A full build or test suite: one at a time across the three sessions (scripts/with-build-lock.sh).
[[ "${GLIMMER_BUILD_LOCKED:-0}" == 1 ]] || exec "$(dirname "$0")/with-build-lock.sh" "$0" "$@"
cd "$(dirname "$0")/.."
MSG="${1:?usage: commit-checked.sh <file with the commit message>}"
[[ -s "$MSG" ]] || { echo "No commit message in $MSG"; exit 2; }
[[ -n "$(git status --porcelain)" ]] || { echo "Nothing to commit."; exit 2; }
LOGS=build/commit-check; mkdir -p $LOGS
# What the checks see is what is committed: the tree is marked now, and a file changed while they run, also one
# changed and changed back, refuses the commit at the end (the-apps COMFORT.md, from Jämmer, 4f051b7).
scripts/check-unchanged.sh start "$LOGS" || { echo "Couldn't mark the tree's state."; exit 1; }
# What changed decides what is built and tested. A target's tests run when it or a target it depends on directly
# changed (Package.swift: Render and Tools and AI use Core, Tools uses Render, GlimmerRenderTests uses AI); the app
# uses every target, so a change to the package's sources builds the app too.
FULL=0; [[ "${GLIMMER_COMMIT_FULL:-0}" == 1 || "${GLIMMER_COMMIT_RELEASE:-0}" == 1 ]] && FULL=1
APP=0; typeset -A T
KNOWN=(GlimmerCoreTests GlimmerRenderTests GlimmerToolsTests GlimmerAITests GlimmerHealTests)
for f in "${(@f)$(git status --porcelain -uall | cut -c4- | sed 's/.* -> //')}"; do
  case "$f" in
    Packages/GlimmerKit/Package.swift|Packages/GlimmerKit/Package.resolved|Config/*) FULL=1 ;;
    Packages/GlimmerKit/Sources/*)
      APP=1
      case "${${f#Packages/GlimmerKit/Sources/}%%/*}" in
        GlimmerCore) T[GlimmerCoreTests]=1 T[GlimmerRenderTests]=1 T[GlimmerToolsTests]=1 T[GlimmerAITests]=1 ;;
        GlimmerRender) T[GlimmerRenderTests]=1 T[GlimmerToolsTests]=1 ;;
        GlimmerTools) T[GlimmerToolsTests]=1 ;;
        GlimmerAI) T[GlimmerAITests]=1 T[GlimmerRenderTests]=1 ;;
        GlimmerHeal) T[GlimmerHealTests]=1 ;;
        *) FULL=1 ;;
      esac ;;
    Packages/GlimmerKit/Tests/Support/PSDTestSupport/*) T[GlimmerCoreTests]=1 T[GlimmerRenderTests]=1 ;;
    Packages/GlimmerKit/Tests/Support/*) FULL=1 ;;
    Packages/GlimmerKit/Tests/*)
      target="${${f#Packages/GlimmerKit/Tests/}%%/*}"
      if (( ${KNOWN[(Ie)$target]} )); then T[$target]=1; else FULL=1; fi ;;
    Packages/*) FULL=1 ;;
    App/*|project.yml|QuickLook/*) APP=1 ;;
  esac
done
(( FULL )) && APP=1
if (( FULL )); then echo "▸ the whole suite"
else echo "▸ targeted: tests ${${(j:, :)${(@ok)T}}:-none}; Debug build: $( (( APP )) && echo yes || echo no)"; fi
run() {   # run <name> <command…>
  local name="$1"; shift
  if "$@" > "$LOGS/$name.log" 2>&1; then echo "✔ $name"; else echo "✘ $name failed: $LOGS/$name.log"; tail -5 "$LOGS/$name.log" | sed 's/^/    /'; echo "Nothing was committed."; exit 1; fi
}
# Tests that assert a wall-clock limit do not decide a commit: on a Mac where other sessions
# are building they fail for the machine's reasons, and a gate that does that teaches
# running it again until it passes. They run here and a missed limit is a warning;
# scripts/test-performance.sh is where they are real assertions (before a release, and after
# any change to the renderer or the compositor). The limits themselves are not loosened.
TIMED="PerformanceTests"
# Suites named …AloneTests measure the whole process (its memory footprint): beside other suites they count what those
# allocate and fail for nothing (HostileImageTests, 2026-11-26). They run after the others, in a process of their own,
# and decide the commit like any test.
ALONE="AloneTests"
# The package's tests under a watchdog (the-apps COMFORT row 79, after Jämmer's gate hung two hours on a blocked test):
# built first, without one; then run under run-supervised.sh with a limit (GLIMMER_TEST_RUN_LIMIT, 600 s), through
# script(1), so that each line is in the log as it is printed and survives the run being stopped. Stopped, it names the
# tests that began and never ended: a test blocked on a thread is not interrupted by .timeLimit.
watched_test() {   # watched_test <log> <swift test arguments…>
  local log=$1 sup="" s code limit=${GLIMMER_TEST_RUN_LIMIT:-600}; shift
  for s in "$PWD/../the-apps/tools/run-supervised.sh" "$HOME/Projekt/the-apps/tools/run-supervised.sh"; do [[ -x "$s" ]] && { sup=$s; break; }; done
  [[ -n "$sup" ]] || { echo "error: run-supervised.sh not found" | tee "$log"; return 1; }
  swift build --build-tests --package-path Packages/GlimmerKit > "$log" 2>&1 || return 1
  "$sup" --timeout "$limit" -- script -q "$log.raw" swift test --skip-build --package-path Packages/GlimmerKit "$@" < /dev/null > /dev/null 2>&1; code=$?   # (script needs stdin that is not a socket)
  sed 's/\x1b\[[0-9;]*m//g' "$log.raw" | tr -d '\r\004\010' >> "$log"; rm -f "$log.raw"
  if (( code == 124 || code == 125 || code == 143 )); then
    { echo "✘ Test run stopped by the watchdog after $limit s. Begun and never ended:"
      python3 -I -c '
import re, sys
from collections import Counter
begun, ended = Counter(), Counter()
for line in open(sys.argv[1], encoding="utf8", errors="replace"):
    # Whole tests only: a parameterised test says each case has begun, but ends once, "with 2 test cases passed".
    if m := re.match(r"\s*◇ Test (?!case )(.+?) started\.", line): begun[m.group(1)] += 1
    elif m := re.match(r"\s*[✔✘➜] Test (?!case )(.+?)(?: with \d+ test cases?)? (passed|failed|skipped)", line): ended[m.group(1)] += 1
left = begun - ended
print("\n".join(f"    {name}" for name in sorted(left)) or "    (none: it stopped between tests)")' "$log"
    } | tee -a "$log"
    # script(1) gives its command a session of its own, which the supervisor's group stop doesn't reach: what is left
    # of this package's test bundles is stopped by pid, each checked to run from this package's build.
    local p c
    for p in $(pgrep -f "$PWD/Packages/GlimmerKit/.build/" 2>/dev/null); do
      c=$(ps -o command= -p "$p" 2>/dev/null)
      [[ "$c" == *"$PWD/Packages/GlimmerKit/.build/"*.xctest* ]] && { kill -KILL "$p" 2>/dev/null; echo "    (stopped what was left of the test run: pid $p)" | tee -a "$log"; }
    done
  fi
  return $code
}
tests() {
  local only=() runs=5
  (( FULL )) || { only=(--filter "^(${(j:|:)${(@ok)T}})\\."); runs=1; }
  watched_test "$LOGS/tests-full.log" "${only[@]}" --skip "$TIMED" --skip "$ALONE"
  grep -E "error:|✘|Test run with" "$LOGS/tests-full.log"
  ! grep -qE "error:|✘ Test run|recorded an issue" "$LOGS/tests-full.log" && [[ $(grep -c "✔ Test run with" "$LOGS/tests-full.log") -ge $runs ]]
}
alone() {
  watched_test "$LOGS/alone-full.log" --filter "$ALONE"
  grep -E "error:|✘|Test run with" "$LOGS/alone-full.log"
  ! grep -qE "error:|✘ Test run|recorded an issue" "$LOGS/alone-full.log" && grep -q "✔ Test run with [1-9]" "$LOGS/alone-full.log"
}
timed_tests() {
  if watched_test "$LOGS/timed.log" --filter "$TIMED" > /dev/null && ! grep -q "recorded an issue" "$LOGS/timed.log"; then
    echo "✔ timing tests (not part of the gate)"
  else
    echo "⚠ a timing test missed its limit (load average $(sysctl -n vm.loadavg | awk '{print $2}')): $LOGS/timed.log. Not a reason to refuse this commit; run scripts/test-performance.sh on a quiet Mac."
    grep "recorded an issue" "$LOGS/timed.log" | sed 's/\x1b\[[0-9;]*m//g' | cut -c1-200 | sed 's/^/    /'
  fi
}
# The project is generated from project.yml and not in git: generated here, every time, so a new file under App/ is
# always in the build. Then every Swift file under App/ must be in it. (2026-11-26: a new App/MemoryPressure.swift was
# outside a stale generated project, and only the build's "cannot find 'MemoryPressure'" said so.)
project() {
  command -v xcodegen >/dev/null || { echo "xcodegen is not installed: the project can't be generated from project.yml"; return 1; }
  xcodegen generate --quiet || return 1
  local f missing=0
  for f in App/**/*.swift(N); do
    grep -qF "/* ${f:t} in Sources */" Glimmer.xcodeproj/project.pbxproj || { echo "✘ $f is not in the generated project's sources"; missing=1; }
  done
  return $missing
}
# Offline: Sparkle is used as it is checked out; when it is not there the build stops instead of fetching (scripts/packages-offline.sh).
debug_build() { local flags; flags=$(scripts/packages-offline.sh build/DerivedData) || return 1; xcodebuild ${=flags} -project Glimmer.xcodeproj -scheme Glimmer -configuration Debug -derivedDataPath build/DerivedData build 2>&1 | grep -E "error:|BUILD" | tee /dev/stderr | grep -q "BUILD SUCCEEDED"; }
release_build() {
  local flags; flags=$(scripts/packages-offline.sh build/DerivedData-release) || return 1
  xcodebuild ${=flags} -project Glimmer.xcodeproj -scheme Glimmer -configuration Release -derivedDataPath build/DerivedData-release \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= build 2>&1 | grep -E "error:|BUILD" | tee /dev/stderr | grep -q "BUILD SUCCEEDED" \
    && scripts/check-release-binary.sh build/DerivedData-release/Build/Products/Release/Glimmer.app
}
# Into a folder of its own, removed after: two gates (or a gate and a publish) never write the same site/dist at once
# (2026-11-30: sips failed on a file another build was writing).
site() {
  local s tmp code
  for s in "$PWD/../the-apps/site" "$HOME/Projekt/the-apps/site"; do
    [[ -f "$s/build.mjs" ]] || continue
    tmp=$(mktemp -d -t glimmer-site) && [[ -d "$tmp" && "$tmp" == */glimmer-site.* ]] || { echo "no temporary folder for the site"; return 1; }
    # --self glimmer: Glimmer from this working tree, the other apps from their committed main, so another app's
    # unfinished site edits can't stop this gate (the-apps 7abcd08, after Drömmer's missing picture, 2026-12-02).
    (cd "$s" && node build.mjs --strict --self glimmer --out "$tmp/site"); code=$?
    rm -rf -- "$tmp"
    return $code
  done
  echo "the-apps/site not found"; return 1
}
# In zsh `path` is tied to PATH: a script that uses it as an ordinary variable empties the search path
# (it happened in two sessions' GUI scripts, whose cleanup then never ran). The series' check, when it is there.
zsh_path() { local tool; for tool in "$PWD/../the-apps/tools/check-zsh-path.sh" "$HOME/Projekt/the-apps/tools/check-zsh-path.sh"; do [[ -x "$tool" ]] && { "$tool" scripts; return; }; done; echo "check-zsh-path.sh not found: skipped"; }
# The message promises only what is changed (a silently failed edit script once left a "Manual:" line
# with no manual change in the commit; scripts/check-message.py).
run message scripts/check-message.py "$MSG"
run zsh-path zsh_path
run features scripts/apply-features.py --check
run strings scripts/check-strings.py
run entitlements scripts/check-entitlements.sh
run text-logic scripts/check-text-logic.py
run fetching scripts/check-fetching.sh
run status scripts/check-status.py
# Glimmer is purple whatever the system accent; every window root through glimmerWindowRoot() (scripts/check-accent.py).
run accent scripts/check-accent.py
run manual scripts/check-manual.py
if (( FULL || ${#T} )); then run tests tests; else echo "– tests: nothing in the package changed"; fi
# The …AloneTests are in GlimmerRenderTests (HostileImageTests).
if (( FULL || ${+T[GlimmerRenderTests]} )); then run alone alone; fi
(( FULL )) && timed_tests
if (( APP )); then run project project; run debug-build debug_build; else echo "– Debug build: neither the package's sources nor the app changed"; fi
[[ "${GLIMMER_COMMIT_RELEASE:-0}" == 1 ]] && run release-build release_build
run site site
run unchanged scripts/check-unchanged.sh end "$LOGS"
git add -A && git commit -q -F "$MSG" && git log --oneline -1
