#!/bin/zsh
# Commits only when the checks pass. A failing check leaves nothing committed and nothing
# newly staged. (2026-11-16: a commit went in with a site test failing, because the commit
# was chained after the checks without their result deciding it.)
#
#   scripts/commit-checked.sh <file with the commit message>
#   GLIMMER_COMMIT_RELEASE=1 scripts/commit-checked.sh <file>   (also the release build and its binary check)
#
# Runs: the site texts against the switches, check-strings, the package tests, the Debug
# build, and the site build in strict mode. Each check's whole output is kept in build/commit-check/.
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
tests() {
  swift test --package-path Packages/GlimmerKit --skip "$TIMED" --skip "$ALONE" 2>&1 | tee "$LOGS/tests-full.log" | grep -E "error:|✘|Test run with"
  ! grep -qE "error:|✘ Test run|recorded an issue" "$LOGS/tests-full.log" && [[ $(grep -c "✔ Test run with" "$LOGS/tests-full.log") -ge 5 ]]
}
alone() {
  swift test --package-path Packages/GlimmerKit --filter "$ALONE" 2>&1 | tee "$LOGS/alone-full.log" | grep -E "error:|✘|Test run with"
  ! grep -qE "error:|✘ Test run|recorded an issue" "$LOGS/alone-full.log" && grep -q "✔ Test run with [1-9]" "$LOGS/alone-full.log"
}
timed_tests() {
  if swift test --package-path Packages/GlimmerKit --filter "$TIMED" > "$LOGS/timed.log" 2>&1 && ! grep -q "recorded an issue" "$LOGS/timed.log"; then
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
site() { local here="$PWD"; for s in "$PWD/../the-apps/site" "$HOME/Projekt/the-apps/site"; do [[ -f "$s/build.mjs" ]] && { (cd "$s" && node build.mjs --strict); return; }; done; echo "the-apps/site not found"; return 1; }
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
run manual scripts/check-manual.py
run tests tests
run alone alone
timed_tests
run project project
run debug-build debug_build
[[ "${GLIMMER_COMMIT_RELEASE:-0}" == 1 ]] && run release-build release_build
run site site
run unchanged scripts/check-unchanged.sh end "$LOGS"
git add -A && git commit -q -F "$MSG" && git log --oneline -1
