#!/bin/zsh
# The tree the gate checked is the tree it commits (the-apps COMFORT.md, from Jämmer, 4f051b7): commit-checked.sh
# marks the start and refuses to commit if any file the commit will hold (tracked, or new and not ignored, exactly
# what `git add -A` takes) changed while its checks ran, also one changed and changed back.
#
#   scripts/check-unchanged.sh start <folder>   a marker file and the tree's hash, in <folder>
#   scripts/check-unchanged.sh end <folder>     0 = nothing changed since; 1 = something did, named
#
# Run in the repository (or any git folder: the self-test uses a throwaway one).
set -uo pipefail
mode=${1:?usage: check-unchanged.sh start|end <folder>}; dir=${2:?usage: check-unchanged.sh start|end <folder>}
files() { { git ls-files -z; git ls-files -z --others --exclude-standard; } | sort -zu; }
tree_hash() { files | xargs -0 shasum -a 256 2>&1 | shasum -a 256 | cut -d' ' -f1; }
case $mode in
  start)
    : > "$dir/gate-start"
    tree_hash > "$dir/gate-start.sha"
    sleep 1   # a change in the marker's own second would not be newer than it; the hash still sees one
    ;;
  end)
    [[ -f "$dir/gate-start" && -f "$dir/gate-start.sha" ]] || { echo "No start mark in $dir: the tree's state at the start is unknown."; exit 1; }
    changed=()
    for f in ${(0)"$(files)"}; do [[ -e "$f" && "$f" -nt "$dir/gate-start" ]] && changed+=("$f"); done
    now=$(tree_hash)
    if (( ${#changed} > 0 )) || [[ "$now" != "$(cat "$dir/gate-start.sha")" ]]; then
      echo "The tree changed while the checks ran, so what they checked is not what would be committed."
      (( ${#changed} > 0 )) && printf '  changed since the start: %s\n' "${changed[@]}"
      [[ "$now" != "$(cat "$dir/gate-start.sha")" ]] && echo "  the files' contents differ from the start (also a file changed and changed back, or removed)"
      exit 1
    fi
    ;;
  *) echo "usage: check-unchanged.sh start|end <folder>"; exit 2 ;;
esac
