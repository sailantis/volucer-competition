#!/bin/bash
# The published matrix: 8/16/32 workers, four endpoints, five rounds.
#
# Arms: the three warm shapes (attach, worker, unix), the cold forked one
# (prefork), the decomposition (external), and the three other servers.
#
# THE WARM PAIR CHANGED, and the previous list said why it was the other one:
#
#   out  volucer-tcp     replaced by volucer-unix. `tcp` is the loopback-port
#                        fallback -- the only warm shape that also runs on Windows --
#                        and this host is Linux, where it measures a transport
#                        nobody deploys. `unix` is the socket transport a Linux
#                        deployment actually gets, and it is the arm that pairs with
#                        `worker` to answer "does the transport matter": same
#                        server, same process model, same SDK, only the address
#                        differs.
#   out  volucer-fastcgi `spawn_cgi` with one process per slot. `prefork` is the
#                        same cold path with `children`, which is the shape it is
#                        deployed in and the one that competes. Measuring both
#                        spent ~20 minutes on a configuration the report does not
#                        draw a throughput conclusion from.
#   in   volucer-worker   the pipe transport, which is volucer's default on Linux
#                        and the arm every other warm shape is a variation on.
#
# The consequence is that no two arms answer the same question any more:
#
#   attach vs worker   the fork/memory model (one boot, N forked children)
#   worker vs unix     the transport alone (pipe vs unix socket)
#   prefork            the cold path's best shape
#
# prefork is pinned to w=1 because its `workers` counts LISTENING SOCKETS: the
# process count is its `children`, so w=1 ch=8 is 9 PHP processes and is the only
# shape comparable with w=8 on the one-process-per-slot arms.
#
# Four endpoints, and `/api/items-fast` is the API route: it is the *unhydrated*
# path, which is the one every other arm in the comparison measures (hydration is a
# framework property, not a server property, so drawing a hydrating route beside an
# unhydrated one would put a second variable between two server measurements).
# `/items-fast` is its template twin, so the pair differs only in JSON versus
# template. The hydrating routes `/api/items` and `/items` are the framework's own
# cost and belong to the documentation page, not here.
cd "$HOME/volucer-competition" || exit 1

rm -rf "$HOME/matrix-warm-modes"

ARMS=volucer-attach,volucer-worker,volucer-unix,volucer-prefork,volucer-external,rr,frankenphp,fpm \
ENDPOINTS="/echo,/,/api/items-fast,/items-fast" \
WORKERS_LIST=8,16,32 \
ARM_WORKERS="volucer-prefork=1" \
CHILDREN_LIST="8,16,32" \
CONC=32,64,96 \
OPCACHE_MODES=on \
ORDER=interleaved \
ROUNDS=5 \
DUR=10s WARMUP=2s THREADS=12 \
INI_SCAN_DIR="$HOME/jit-on" \
RUNDIR="$HOME/matrix-warm-modes" \
bash scripts/matrix.sh > "$HOME/matrix-warm-modes.log" 2>&1

echo "EXIT=$?"
echo "rows: $(grep -c '' "$HOME/matrix-warm-modes/matrix.tsv" 2>/dev/null)"
