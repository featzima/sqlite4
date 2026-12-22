# For the test scripts, which read this file. `part TITLE COMMAND...` starts a part that doesn't depend on the others.
# `report` waits for all of them, prints in order what they said, and fails if one did.
parts=$(mktemp -d)
trap 'rm -rf "$parts"' EXIT
titles=() running=()

part() {
  "${@:2}" > "$parts/${#titles[@]}" 2>&1 &
  running+=($!)
  titles+=("$1")
}

report() {
  local failed=0 verdict i
  for i in "${!titles[@]}"; do
    verdict=passed
    wait "${running[i]}" || { verdict=FAILED; failed=1; }
    echo "== ${titles[i]}: $verdict"
    cat "$parts/$i"
  done
  titles=() running=()
  return $failed
}
