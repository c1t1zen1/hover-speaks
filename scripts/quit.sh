#!/bin/bash
# Quit the Hover Speaks that is open, before another build of it starts (used by build.sh --run and dev.sh). Its process is
# HoverSpeaks: H's Hover, whose process is Hover, is never touched.
#   scripts/quit.sh [--check] [--take]
# Stops with 3 when that app is not from this worktree: someone else may be using it. --take quits it all the same,
# --check quits nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK= TAKE=
for arg in "$@"; do case "$arg" in --check) CHECK=1 ;; --take) TAKE=1 ;; esac; done

PIDS=$(pgrep -x HoverSpeaks) || exit 0
for pid in $PIDS; do
  APP=$(ps -o comm= -p "$pid") || continue
  APP=${APP%/Contents/MacOS/*}
  [ "$APP" != "$PWD/build/Hover Speaks.app" ] && [ -z "$TAKE" ] || continue
  BRANCH=$(git -C "${APP%/build/Hover Speaks.app}" branch --show-current 2>/dev/null || true)
  echo "Another Hover Speaks is open: ${BRANCH:+$BRANCH, }$APP. Quit it, or use --take." >&2
  exit 3
done
[ -z "$CHECK" ] || exit 0
kill $PIDS 2>/dev/null || true
for _ in {1..30}; do ps -p "${PIDS//$'\n'/,}" >/dev/null || exit 0; sleep 0.1; done
echo "Hover Speaks does not quit" >&2
exit 1
