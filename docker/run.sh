#!/bin/bash
# docker/run.sh COMMAND [ARGUMENT...]. Works in the x86-64 Linux container, since Rattle needs one.
#
#   prove       proves every crate, and checks that each planted bug is refused
#   diff        compares answers with SQLite 3.55.0
#   bench 1|3|4 compares speed with SQLite, on the workloads of that phase. $RUNS says how often, $SCALE makes each run
#               shorter.
#   dev NAME    checks one crate again while you edit it. Add --only PREFIX for some functions.
#   bazel ...   runs Bazel, for example: docker/run.sh bazel build //crates/varint
#   stop        stops the container. What it has proven stays in the volume sqlite4-cache.
#
# Any other command runs in the project folder inside the container.
set -euo pipefail
cd "$(dirname "$0")/.."

start() {
  [ -z "$(docker ps -q --filter 'name=^sqlite4$')" ] || return 0
  tools/fetch_rattle.sh
  docker build --quiet --platform linux/amd64 --tag sqlite4 docker > /dev/null
  docker run --detach --rm --init --name sqlite4 --platform linux/amd64 \
    --volume "$PWD:/host" --volume "$PWD/build/rattle:/opt/rattle:ro" \
    --volume sqlite4-src:/src --volume sqlite4-cache:/cache sqlite4 sleep infinity > /dev/null
}

# inside FOLDER COMMAND...
inside() {
  local options=(--interactive --workdir "$1" --env RUNS --env SCALE)
  [ ! -t 0 ] || [ ! -t 1 ] || options+=(--tty)
  docker exec "${options[@]}" sqlite4 "${@:2}"
}

# Bazel works on a copy of the project in /src. That is faster than /host, the folder shared with the
# Mac, and tests/planted can put bugs into the copy without touching the real files.
copy() {
  inside / rsync --archive --delete --exclude=/build --exclude=/.git --exclude=/.claude --exclude=/packages \
    --exclude=/planted --exclude='/bazel-*' --exclude=__pycache__ /host/ /src/
}

# Bazel pins what it downloads in this file, which belongs in git.
save_lock() { inside / rsync --archive /src/MODULE.bazel.lock /host/; }

case ${1:-} in
  prove)
    start
    copy
    inside /src bazel build //...
    save_lock
    inside /src python3 tests/planted/run.py
    ;;
  diff)
    tools/fetch_sqlite.sh
    tools/fetch_sqllogictest.sh
    start
    copy
    inside /src bazel build //tests/codec //tests/tables //tests/sql
    inside /host tests/run.sh x86_64 /src/bazel-bin/tests/{codec/codec,tables/tables,sql/sql}
    ;;
  bench)
    start
    copy
    inside /src bazel build //tests/codec //tests/tables
    inside /host tools/build_sqlite.sh build/sqlite/x86_64
    case ${2:-} in
      1) inside /host python3 bench/phase1.py /src/bazel-bin/tests/codec/codec build/sqlite/x86_64/codec ;;
      3|4) inside /host python3 "bench/phase$2.py" x86_64 /src/bazel-bin/tests/tables/tables ;;
      *) echo "bench 1, bench 3 or bench 4" >&2; exit 2 ;;
    esac
    ;;
  dev)
    start
    copy
    inside /src bazel run --noshow_progress --ui_event_filters=-info "//crates/$2:$2.dev" -- "${@:3}"
    ;;
  bazel)
    start
    copy
    inside /src "$@"
    save_lock
    ;;
  stop) docker stop sqlite4 ;;
  '') sed -n 's/^# \{0,1\}//p' "$0" | sed 1d; exit 2 ;;
  *)
    start
    inside /host "$@"
    ;;
esac
