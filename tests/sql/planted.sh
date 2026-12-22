#!/bin/bash
# SQLite's own answers with a mistake in the seventh line. tests/selftest.sh checks that run.sh, beside this file, notices.
[ "$1" = tokens ] || set -- "$@" /dev/null
"$sqlite" "$@" | sed '7s/$/0/'
