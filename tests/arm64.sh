#!/bin/bash
# tests/arm64.sh. The comparison with SQLite, natively on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
tools/fetch_sqlite.sh
tools/fetch_sqllogictest.sh
exec tests/run.sh arm64
