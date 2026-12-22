#!/bin/bash
# SQLite's own tables with a mistake in the seventh line. tests/selftest.sh checks that run.sh, beside this file, notices.
"$sqlite" "$@" | sed '7s/$/0/'
