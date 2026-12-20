#!/bin/bash
# Wait for a tmux-run A/B to finish, then print the tail of its log.
#
# A script rather than an inline remote command because the caller's shell
# (PowerShell) expands `$(...)`, backticks and `$var` inside a double-quoted ssh
# argument before the remote shell ever sees it, which has already mangled two
# attempts at this one-liner.
#
# Usage: wait-ab.sh [LOG] [TIMEOUT_SECONDS]
set -uo pipefail
LOG="${1:-$HOME/ab-error-pages.log}"
TIMEOUT="${2:-900}"
# ab-error-pages.log -> ab-error-pages
SESSION="$(basename "$LOG" .log)"

deadline=$(( $(date +%s) + TIMEOUT ))
while [ "$(date +%s)" -lt "$deadline" ]; do
    if grep -q '^EXIT=' "$LOG" 2>/dev/null; then
        echo "run finished: $(grep '^EXIT=' "$LOG")"
        tail -10 "$LOG"
        exit 0
    fi
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "tmux session $SESSION is gone and no EXIT marker was written:"
        tail -20 "$LOG"
        exit 1
    fi
    sleep 10
done

echo "timed out after ${TIMEOUT}s; still running:"
tail -8 "$LOG"
exit 2
