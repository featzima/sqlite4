#!/bin/bash
# SQLite's own tables with a mistake in the seventh line, and with $EVERY also in each line that is so many lines behind it.
# tests/selftest.sh checks that run.sh, beside this file, notices.
"$sqlite" "$@" | awk -v every="${EVERY:-1000000000}" 'NR % every == 7 { print $0 "0"; next } { print }'
