#!/bin/zsh
# The GUI tests' helper tools, scripts/<name>.swift → build/<name>, compiled only when older than their source, and
# then under the series' build lock (rule since e570991: every build and test run takes it, small compiles too).
# Under the GUI lock nothing is compiled, because the build lock is never taken while the GUI lock is held: a stale
# tool is an error there, and scripts/test-app.sh and test-linked-restart.sh run this before they take the GUI lock.
#
#   scripts/build-test-tools.sh [name…]     default: axread safekey window-shot handover axcontrast
#
# Exit 0: all named tools are up to date. 1: one couldn't be built, or is stale under the GUI lock.
set -uo pipefail
cd "$(dirname "$0")/.."
(( $# > 0 )) || set -- axread safekey window-shot handover axcontrast
stale=()
for n in "$@"; do
  [[ -f "scripts/$n.swift" ]] || { echo "No scripts/$n.swift"; exit 1; }
  [[ build/$n -nt scripts/$n.swift ]] || stale+=("$n")
done
(( ${#stale} == 0 )) && exit 0
if [[ "${GLIMMER_HOLDS_GUI_LOCK:-}" == 1 ]]; then
  echo "build/${stale[1]} is older than scripts/${stale[1]}.swift, and nothing is compiled under the GUI lock: run scripts/build-test-tools.sh first."
  exit 1
fi
# The lock first; under it the check is made again (another run may have built them while this one waited).
[[ "${GLIMMER_BUILD_LOCKED:-0}" == 1 ]] || exec scripts/with-build-lock.sh "$0" "${stale[@]}"
mkdir -p build
for n in "${stale[@]}"; do
  # Built next to its place and moved in, so a test reading the old tool never sees half a file.
  xcrun swiftc -O -o "build/.$n.new" "scripts/$n.swift" 2>/dev/null && mv -f "build/.$n.new" "build/$n" \
    || { rm -f "build/.$n.new"; echo "Couldn't build scripts/$n.swift"; exit 1; }
done
exit 0
