#!/bin/bash
# Downloads the pinned SQLite sources into build/downloads and checks them against
# the SHA3-256 hashes that sqlite.org publishes on its download page.
set -euo pipefail
cd "$(dirname "$0")/.."
version=3550000
fetch() { # FOLDER FILE SHA3
  local folder=build/downloads/$1 file=$2 want=$3 got
  mkdir -p "$folder"
  [ -f "$folder/$file" ] || curl -fsSL -o "$folder/$file" "https://www.sqlite.org/2026/$file"
  got=$(openssl dgst -sha3-256 -r "$folder/$file" | cut -d' ' -f1)
  [ "$got" = "$want" ] || { echo "hash mismatch: $file" >&2; exit 1; }
  [ -d "$folder/${file%.zip}" ] || (cd "$folder" && unzip -q "$file")
}
fetch amalgamation sqlite-amalgamation-$version.zip d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214 &
a=$!
fetch src sqlite-src-$version.zip 1f452f4ec87773effe57e6cb21a437383b90837d4ad68873de3cecca3c193f0f &
b=$!
wait $a; wait $b
