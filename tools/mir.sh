#!/bin/bash
# tools/mir.sh NAME...: proves the programs of tests/NAME in the container, and writes the intermediate code that each
# verdict covers to build/mir/NAME.mir. tools/translate turns that into C.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/mir
# An old file must not outlive a failure.
for name in "$@"; do rm -f "build/mir/$name.mir"; done
docker/run.sh bazel build --noshow_progress --show_result=0 --ui_event_filters=-info "${@/#///tests/}"
docker exec --workdir /src sqlite4 python3 /host/tools/proven_mir.py /host/build/mir "${@/#///tests/}"
