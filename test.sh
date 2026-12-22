#!/bin/bash
# Runs every unit test: the model, the file format, media reading and
# placement, and the command and undo layer. Shows only the lines worth
# reading, but fails whenever the tests fail or do not build.
set -uo pipefail
cd "$(dirname "$0")"
out=$(swift test --package-path Packages/ThreadKit 2>&1)
status=$?
echo "$out" | grep -E "✔|✘|passed|failed|error|warning|recorded an issue" | grep -vE "^\s*$" || true
exit $status
