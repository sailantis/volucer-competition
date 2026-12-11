#!/usr/bin/env bash
# Shared helpers for the language benchmark: process-tree accounting, memory and CPU sampling,
# template stamping, and the gate.
#
# Sourced by `run.sh` and `sweep-origins.sh` so the two cannot disagree about what a PSS sample
# is or how a template is stamped. The functions here are lifted from `scripts/matrix.sh` where
# the question is the same — a sample that means one thing in one harness and another in the
# next is how a comparison stops being one — and simplified for a six-arm grid.
#
# Nothing in this file measures anything on its own.

# Every server is a plain background job, so `$!` is the server itself. Selecting by PPID descent
# is what makes an arm's footprint its own: `ps` also lists whatever else the host is running,
# and counting that would attribute a stranger's memory to whichever arm happens to be up.
#
# `setsid` is deliberately not used — it forks when the caller is already a group leader, which
# makes `$!` the short-lived `setsid` rather than the server and leaves the arm untrackable.
tree_pids() {
    [ "$#" -gt 0 ] || return 0
    ps -eo pid=,ppid= 2>/dev/null | awk -v roots="$*" '
        { pid[NR] = $1; ppid[NR] = $2; n = NR }
        END {
            k = split(roots, r, " ")
            for (j = 1; j <= k; j++) if (r[j] != "") sel[r[j]] = 1
            changed = 1
            while (changed) {
                changed = 0
                for (i = 1; i <= n; i++) {
                    if (sel[pid[i]] || pid[i] == "") continue
                    if (sel[ppid[i]]) { sel[pid[i]] = 1; changed = 1 }
                }
            }
            for (i = 1; i <= n; i++) if (sel[pid[i]]) print pid[i]
        }'
}

# Summed PSS and summed RSS over a set of pids, plus the process count.
#
# PSS rather than RSS alone, because RSS counts a fork-shared page once per process and would
# flatter `attach` the way it once flattered it by 1,621 MB against its true 65. Both are
# recorded so the difference stays visible instead of being argued about.
mem_sample() {
    local pss=0 rss=0 n=0 p s r
    for p in "$@"; do
        n=$((n + 1))
        s="$(awk '/^Pss:/{print $2; exit}' "/proc/$p/smaps_rollup" 2>/dev/null)"
        r="$(awk '/^VmRSS:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)"
        pss=$((pss + ${s:-0}))
        rss=$((rss + ${r:-0}))
    done
    echo "$pss $rss $n"
}

# `utime + stime` in clock ticks over a set of pids, summed from `/proc/PID/stat`, optionally
# restricted to processes whose executable name matches `$2`.
#
# Sampled before and after a run so a row can carry CPU per request for each half of the
# deployment. That column is what turns "this arm is 8% slower" into "this arm spends 3x the
# CPU", which is the shape of the repository's largest finding rather than a difference of
# wall-clock noise.
#
# **The split is by process name, not by subtree.** Splitting an arm's tree into "front-end" and
# "backend" by walking parent links would need to know which child is the origin's root, and it
# would break the moment a server added an intermediate process. Every arm here has exactly one
# `volucer` process in its tree and everything else is the application, so summing `volucer`'s
# ticks against the rest is both simpler and harder to get wrong.
cpu_ticks() { # pids... ; filter (optional, via $COMM_FILTER)
    local total=0 p rest u s comm
    for p in "$@"; do
        [ -r "/proc/$p/stat" ] || continue
        if [ -n "${COMM_FILTER:-}" ]; then
            comm="$(cat "/proc/$p/comm" 2>/dev/null)"
            [ "$comm" = "$COMM_FILTER" ] || continue
        fi
        # Field 2 is `(comm)`, which may contain spaces and parentheses, so the split starts
        # after the *last* `)`. Everything after that is space-separated, and utime/stime are
        # fields 14 and 15 of the whole line — 12 and 13 once the pid and `(comm)` are removed.
        rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)"
        [ -n "$rest" ] || continue
        u="$(echo "$rest" | awk '{print $12}')"
        s="$(echo "$rest" | awk '{print $13}')"
        total=$((total + ${u:-0} + ${s:-0}))
    done
    echo "$total"
}

# The clock ticks per second, so a tick count can be reported as microseconds.
CLK_TCK=$(getconf CLK_TCK 2>/dev/null || echo 100)

# A `DUR`/`WARMUP` spelling ("10s", "500ms", "1m") as seconds, so a tick delta can be divided by
# it. Unparseable input returns 0, and the one caller treats 0 as "cannot compute" rather than
# emitting an infinity into the table.
#
# `LC_ALL=C` because awk formats with the locale's decimal separator: on a German host
# `printf "%.3f", 2.5` writes `2,500`, which is a number no reader of this table accepts.
duration_seconds() {
    LC_ALL=C awk -v d="${1:-}" 'BEGIN{
        ms = 0; mult = 1
        if (d ~ /ms$/)     { sub(/ms$/, "", d); mult = 0.001 }
        else if (d ~ /s$/) { sub(/s$/,  "", d) }
        else if (d ~ /m$/) { sub(/m$/,  "", d); mult = 60 }
        # `+0` rejects a trailing unit that survived, an empty string, and anything non-numeric.
        n = d + 0
        if (n <= 0 && d !~ /^[0-9.]+$/) { print "0"; exit }
        printf "%.3f", n * mult
    }'
}

# Cumulative CPU of a process tree, **robust to children that are forked and reaped during the
# run** — which the before/after subtraction in `run.sh` was not.
#
# That subtraction broke exactly where it mattered most. `php-attach` at high concurrency lets
# children come and go, so the pid list after the run was not the pid list before it, and
# `after - before` came out at or below zero. The harness clamped the negative and wrote
# `backend_cpu_us = 0.00`, which does not look like a failure — it looks like an arm that used no
# CPU, and it inflated `rps/core` from ~10,500 to 22,148. A number that is wrong in the flattering
# direction is the worst kind to publish.
#
# The fix is to sample *while* the run happens and keep the maximum cumulative ticks seen for each
# pid. A pid that appears mid-run contributes everything it ever used; a pid present from the start
# contributes `max - baseline`. Each pid is still counted once, and no arithmetic can go negative
# because the maximum is monotonic by construction.
#
# Samples land in `$CPU_WATCH_FILE` as `pid<TAB>ticks`; `cpu_watch_total` folds them.
cpu_watch_start() { # file, roots...
    local file="$1"; shift
    CPU_WATCH_FILE="$file"
    CPU_WATCH_ROOTS=("$@")
    : >"$CPU_WATCH_FILE"
    # The sentinel must exist *before* the sampler is started: the loop's condition is its
    # existence, so creating it afterwards lets the first iteration see it missing and exit, which
    # would leave every cell with an empty sample file and a CPU column of zero.
    : >"$CPU_WATCH_FILE.run"
    (
        while [ -e "$CPU_WATCH_FILE.run" ]; do
            local ids
            ids="$(pids_of "${CPU_WATCH_ROOTS[@]}")"
            local p rest
            for p in $ids; do
                rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
                [ -n "$rest" ] || continue
                # Fields 12 and 13 after the pid and `(comm)` are utime and stime.
                echo "$rest" | awk -v pid="$p" '{ print pid "\t" ($12 + $13) }'
            done >>"$CPU_WATCH_FILE"
            sleep 0.2
        done
    ) &
    CPU_WATCH_PID=$!
}

cpu_watch_stop() {
    rm -f "$CPU_WATCH_FILE.run" 2>/dev/null
    [ -n "${CPU_WATCH_PID:-}" ] && wait "$CPU_WATCH_PID" 2>/dev/null
    CPU_WATCH_PID=""
}

# Max cumulative ticks per pid from the samples: `pid<TAB>ticks` on stdout.
cpu_watch_peaks() {
    awk -F'\t' '{ if ($2 + 0 > max[$1]) max[$1] = $2 + 0 }
        END { for (p in max) print p "\t" max[p] }' "$1" 2>/dev/null | sort -k1,1n
}

# Sum of (peak - baseline) over the sampled pids, optionally restricted to one executable name.
#
# A pid with no baseline was born during the run, so its whole peak is the work it did. That is the
# point of the sampler: a child that served 4,000 requests and exited is charged for them.
# `want` is a comma-separated set rather than one name, because the front-end is not always the
# same process: volucer's comm is `volucer`, while the nginx arms run `nginx` and its workers share
# the master's comm. Matching only `volucer` made every other front-end invisible and charged the
# whole stack -- proxy and origin together -- to the backend column.
#
# The awk program is single-quoted, so it carries no `#` comments of its own: bash leaves them to
# awk, and awk treats the `#` as a comment in some contexts and as a syntax error in others.
cpu_watch_total() { # peaks-file baseline-file [comm-filter]
    local peaks="$1" base="$2" want="${3:-}"
    awk -F'\t' -v want="$want" '
        FNR == NR { base[$1] = $2 + 0; next }
        {
            pid = $1; peak = $2 + 0
            if (want != "") {
                comm = ""
                while ((getline line < ("/proc/" pid "/comm")) > 0) { comm = line; break }
                close("/proc/" pid "/comm")
                split(want, wants, ",")
                matched = 0
                for (i in wants) if (comm == wants[i]) { matched = 1; break }
                if (!matched) next
            }
            used += peak - (pid in base ? base[pid] : 0)
        }
        END { print used + 0 }
    ' "$base" "$peaks"
}

# A pid list as space-separated words, for the samplers above.
pids_of() {
    tree_pids "$@" | tr '\n' ' '
}

# Wait for a unix socket the measured server only *dials*.
#
# `attach` is the one shape where the server under test is not the first process started: volucer
# only dials, so if it starts first its pool fails on a missing socket and the cell is recorded as
# "attach does not work" rather than as "the harness started the two sides in the wrong order".
# Existence is enough and connecting would not be: an extra connect is an extra connection for the
# supervisor to fork a child for, which is a probe that perturbs the thing it measures.
wait_socket() {
    local path="$1" i
    for i in $(seq 1 240); do
        [ -S "$path" ] && return 0
        sleep 0.25
    done
    return 1
}

# Wait for a 200 on `path`, not merely for the port to answer.
#
# Both an origin server and a FastCGI child can accept a connection before the application is
# reachable, and a 502 arriving mid-cell would be recorded as a throughput number. A 200 is not
# proof either — that is the gate's job.
wait_ready() {
    local port="$1" path="${2:-/text}" i code
    for i in $(seq 1 240); do
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 \
            "http://127.0.0.1:$port$path" 2>/dev/null)"
        [ "$code" = "200" ] && return 0
        sleep 0.25
    done
    return 1
}

# Wait for a 200, and give up as soon as the server that was supposed to produce it is gone.
#
# `wait_ready` alone costs the full 60 s when the listener never comes up, and in this harness that
# is the common failure: an origin whose command does not exist exits immediately, and the
# harness would then spend a minute per round discovering it. Worse, volucer exits too — an
# `upstream` backend whose `command` dies during startup takes the server down with it — so the
# absence of the process is the answer, and waiting for it is pure delay.
#
# `$2` is the pid that must stay alive; an empty or already-gone pid falls through to the ordinary
# wait, because a pid can legitimately be reaped and a check that treated that as failure would
# skip a healthy arm.
wait_ready_or_dead() { # port [path] [pid]
    local port="$1" path="${2:-/text}" pid="${3:-}" i code
    for i in $(seq 1 240); do
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 \
            "http://127.0.0.1:$port$path" 2>/dev/null)"
        [ "$code" = "200" ] && return 0
        if [ -n "$pid" ] && [ "$i" -gt 8 ] && ! kill -0 "$pid" 2>/dev/null; then
            return 2
        fi
        sleep 0.25
    done
    return 1
}

#: The content type every arm sends. Defined here rather than in each harness, because the gate is
#: also here and a harness that named a different string would gate the right bytes with the wrong
#: header — the failure would read as a framework default rather than as a typo.
CONTENT_TYPE="text/plain; charset=utf-8"

# A short, stable slug for an arm, used where a long name would exceed a system limit.
#
# The relay is a unix socket and its path is capped at 107 bytes. Two things make that bind tighter
# than it looks:
#
#   - the Python SDK binds `{path}.{pid}.new` first and `rename(2)`s it onto the configured path,
#     so the *temporary* name is roughly 12 bytes longer than the one the harness names;
#   - the arm names here are long (`python-serial-upstream` is 22 characters).
#
# Measured: `…/results/serial/work/ya/sock/python-attach.relay` is 104 bytes, and its temporary
# sibling 116 — `OSError: AF_UNIX path too long`. Slugs keep the path at 93 bytes and leave room for
# a seven-digit pid.
arm_slug() { # arm
    case "$1" in
        php-attach)             echo pa ;;
        python-attach)          echo ya ;;
        ruby-attach)            echo ra ;;
        python-upstream)        echo pu ;;
        ruby-upstream)          echo ru ;;
        node-upstream)          echo nu ;;
        python-serial-upstream) echo ps ;;
        ruby-serial-upstream)   echo rs ;;
        *) echo "$1" | cut -c1-2 ;;
    esac
}

# The gate: a 200 is not evidence the right bytes were served.
#
# An arm that answered 200 with a different body is measuring a different response; an arm that
# served PHP's *source* with a happy 200 is the failure this repository has already published
# once. So the body is compared byte for byte against `text.txt` and its sha256 is printed per
# arm, which also makes a silent difference between two arms visible in the log rather than in
# the table.
# The content type is a separate claim from the body, and one an arm can get wrong while serving
# the right bytes. Both are read from **one GET**, not from a `HEAD`.
#
# `curl -I` sends HEAD, and none of these applications route HEAD: Falcon answers 405 with an
# `application/json` error body, Roda answers a 404 with `text/html`, and the assertion would then
# be checking the error page's content type rather than the route's. That is a real measurement
# trap — the failure looks like a wrong framework default and is entirely the harness's fault.
# Reading the header block off the GET that already fetched the body makes the two claims come from
# the same response.
# The content type is a separate claim from the body, and one an arm can get wrong while serving
# the right bytes. Both are read from **one GET**, not from a `HEAD`.
#
# `curl -I` sends HEAD, and none of these applications route HEAD: Falcon answers 405 with an
# `application/json` error body, Roda answers a 404 with `text/html`, and the assertion would then
# be checking the error page's content type rather than the route's. That is a real measurement
# trap — the failure looks like a wrong framework default and is entirely the harness's fault.
# Reading the header block off the GET that already fetched the body makes the two claims come from
# the same response.
gate_response() { # port name want_body_file want_content_type
    local port="$1" name="$2" want="$3" want_type="$4"
    local body_file header_file got want_hash got_type size

    body_file="$LOG/gate-$name.body"
    header_file="$LOG/gate-$name.headers"

    curl -sS --max-time 20 -D "$header_file" "http://127.0.0.1:$port/text" -o "$body_file" 2>/dev/null

    # **Hashed as a file, never as `$(...)`.** Command substitution strips every trailing newline,
    # so a payload whose last byte is `\n` arrives one byte shorter and an arm that served it
    # correctly fails the gate. This file's payload ends in `\n`, which is why it caught this:
    # every arm, including ones known to be right, was rejected as 58 bytes against 59.
    got="$(sha256sum "$body_file" 2>/dev/null | awk '{print $1}')"
    want_hash="$(sha256sum "$want" | awk '{print $1}')"
    size="$(wc -c < "$body_file" 2>/dev/null | tr -d ' ')"
    # `tolower($0) ~ /^content-type:/` rather than `BEGIN{IGNORECASE=1}`. **mawk does not implement
    # `IGNORECASE`** — it is a gawk extension — and Ubuntu's `awk` is mawk, so the case-insensitive
    # form silently matches nothing on a capitalised header. That never showed up until this
    # benchmark proxied ePHPm through nginx: every previous front-end (volucer, and ePHPm speaking
    # for itself) writes `content-type:` in lower case, so the pattern matched by luck, while nginx
    # canonicalises it to `Content-Type:` and the gate reported an empty content type for a
    # response whose headers demonstrably contained it. `tolower()` is POSIX and works in both awk
    # implementations, so this now holds whichever awk is installed.
    got_type="$(awk 'tolower($0) ~ /^content-type:/{sub(/^[^:]*:[[:space:]]*/, ""); sub(/\r$/, ""); print; exit}' "$header_file" 2>/dev/null)"
    # Trim a trailing CRLF/space; a header value that reaches this file ends with one, and a gate
    # that fails on an invisible byte is worse than one that fails on a visible difference.
    got_type="${got_type%$'\r'}"
    got_type="${got_type%"${got_type##*[![:space:]]}"}"

    local failed=0
    if [ "$got" != "$want_hash" ]; then
        failed=1
        echo "  gate FAILED [$name]: body is not text.txt" >&2
        echo "    got  ${size:-0} bytes sha256 ${got:0:16}" >&2
        echo "    want $(wc -c <"$want") bytes sha256 ${want_hash:0:16}" >&2
        case "$(cat "$body_file" 2>/dev/null)" in
            *"<?php"*) echo "    got PHP SOURCE — a file server served the script" >&2 ;;
            "")        echo "    got an EMPTY body" >&2 ;;
        esac
        echo "    body: $(head -c 120 "$body_file" 2>/dev/null)" >&2
    fi

    if [ "$got_type" != "$want_type" ]; then
        failed=1
        echo "  gate FAILED [$name]: content-type is '$got_type', expected '$want_type'" >&2
        echo "    status: $(head -1 "$header_file" 2>/dev/null | tr -d '\r')" >&2
    fi

    [ "$failed" -eq 0 ] || return 1

    printf '  gate ok   %-16s %s bytes, sha256 %s, %s\n' \
        "$name" "${size:-0}" "${got:0:16}" "$got_type"
    return 0
}


# Stamp a template. `{{NAME}}` -> value, one pair per argument, in `NAME=value` form.
#
# A value is inserted verbatim, so a `&`, `|` or `#` in a path is not special. That is why this is
# `sed` with an explicit replacement rather than a shell expansion: a template is data, and one
# whose stamping depends on the caller's quoting is a template that breaks on the one host whose
# path has a space.
#
# **Comment lines are not stamped.** The templates explain what `{{WORKERS}}` and `{{RELAY}}` mean
# in prose, and substituting those words would rewrite the explanation into its own values — the
# comment would then read "`8` is stamped to the number of connections", which is wrong and is the
# only copy of that reasoning in the file. A `#` at the start of a line (after optional leading
# whitespace) marks a comment, and a stamped config keeps every one of them.
stamp() { # template out NAME=value...
    local template="$1" out="$2"; shift 2
    local -a args=()
    local pair
    for pair in "$@"; do
        args+=(-e "s|{{${pair%%=*}}}|${pair#*=}|g")
    done

    # `IFS= read -r` keeps leading whitespace and backslashes; the `|| [ -n "$line" ]` keeps a last
    # line that has no trailing newline, which a template generated by an editor may well have.
    : > "$out"
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            '#'* | [[:space:]]'#'*)
                printf '%s\n' "$line" >> "$out"
                ;;
            *)
                printf '%s\n' "$line" | sed "${args[@]}" >> "$out"
                ;;
        esac
    done < "$template"
}

# Refuse to run from a filesystem that would charge its own reads to every arm.
#
# A checkout on WSL's `/mnt/` bridge, or on NFS, makes every `require` and `import` in a boot path
# a network or VM round trip. On a constant page that is not a rounding error: it is a per-request
# cost that no arm deserves and that would never appear in the table.
refuse_foreign_fs() {
    local root="$1" fs
    fs="$(stat -f -c '%T' "$root" 2>/dev/null || echo unknown)"
    case "$root" in
        /mnt/*)
            echo "FATAL: $root is under /mnt — this is WSL's 9p bridge, and every require/import" >&2
            echo "       on every arm's boot path would be a VM filesystem round trip. Copy the" >&2
            echo "       checkout into the distro's own filesystem (\$HOME) and run it there." >&2
            return 1
            ;;
    esac
    case "$fs" in
        nfs*|cifs|smb*|fuse*|9p*)
            echo "FATAL: $root is on a '$fs' filesystem, so every require/import would be a" >&2
            echo "       network or VM round trip charged to every arm. Measure from a local disk." >&2
            return 1
            ;;
    esac
    return 0
}

# How many processes this arm is expected to have, and how many it actually has.
#
# The number is not the same quantity across arms and a reader needs the kind beside the number —
# that ambiguity cost a real misreading in this repository before. `attach` counts dialled
# connections, whose forks the supervisor creates; an upstream arm counts the origin's own
# workers, which the server names.
proc_kind() { # model
    case "$1" in
        attach)   echo "connections+forks" ;;
        upstream) echo "origin-workers" ;;
        *)        echo "processes" ;;
    esac
}
