#!/bin/bash
# Launch the error-path A/B in tmux, for the same reason run-ab.sh exists: the
# caller is PowerShell, where quoting a `&`-backgrounded remote command is
# unreliable and a job started that way dies with the SSH session.
#
# Usage: bash run-ab-path.sh [ROUNDS]
set -uo pipefail
ROUNDS="${1:-5}"
SESSION="ab-error-path"

cd "$(dirname "$0")/.." || exit 1

pkill -f 'volucer-error-path-ab' 2>/dev/null
pkill -f 'worker.php' 2>/dev/null
tmux kill-session -t "$SESSION" 2>/dev/null
sleep 1

tmux new-session -d -s "$SESSION" \
    "cd '$PWD' && ROUNDS='$ROUNDS' bash scripts/ab-error-path.sh '$ROUNDS' 2>&1 | tee ~/ab-error-path.log; echo EXIT=\$? >> ~/ab-error-path.log; sleep 600"

sleep 5
echo "session $SESSION started; log at ~/ab-error-path.log"
tmux list-sessions
