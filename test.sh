#!/bin/bash
# Runs every unit test: the model, the file format, media reading and
# placement, and the command and undo layer. Shows only the lines worth
# reading, but fails whenever the tests fail or do not build.
set -uo pipefail
cd "$(dirname "$0")"
out=$(swift test --package-path Packages/ThreadKit --skip '^ThreadPlaybackTests\.' 2>&1)
status=$?
# The sound tests wait for the Mac's decoder. All at once they took every
# thread it needs to answer and hung, so they go one at a time (40 seconds).
if [ $status = 0 ]; then
  out+=$'\n'$(swift test --skip-build --no-parallel --package-path Packages/ThreadKit --filter '^ThreadPlaybackTests\.' 2>&1)
  status=$?
fi
echo "$out" | grep -E "✔|✘|passed|failed|error|warning|recorded an issue" | grep -vE "^\s*$" || true
exit $status
