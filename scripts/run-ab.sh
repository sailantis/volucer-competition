#!/bin/bash
# Launch the A/B in a tmux session so it survives the SSH connection that started it.
#
# The ssh client here is driven from PowerShell, where quoting a `&`-backgrounded
# remote command is unreliable: the job either dies with the session or never starts.
# A tmux session is the one way to start it that does not depend on how the caller
# quotes things, and it also gives a place to attach to if a cell hangs.
#
# Usage: bash run-ab.sh [ROUNDS] [CONC]
set -uo pipefail
ROUNDS="${1:-5}"
CONC="${2:-8,16,32}"
SESSION="ab-error-pages"

cd "$(dirname "$0")/.." || exit 1

# Nothing from a previous attempt may hold a port or a pipe.
pkill -f 'volucer-error-pages-ab' 2>/dev/null
pkill -f 'worker.php' 2>/dev/null
tmux kill-session -t "$SESSION" 2>/dev/null
sleep 1

tmux new-session -d -s "$SESSION" \
    "cd '$PWD' && ROUNDS='$ROUNDS' CONC='$CONC' bash scripts/ab-error-pages.sh 2>&1 | tee ~/ab-error-pages.log; echo EXIT=\$? >> ~/ab-error-pages.log; sleep 600"

sleep 5
echo "session $SESSION started; log at ~/ab-error-pages.log"
tmux list-sessions
