<?php

declare(strict_types=1);

/**
 * The null entry point for the `serve` arm: no boot, no dispatch, a constant 59 bytes.
 *
 * Point `--script` and `document_root` at this directory to reproduce the isolation below.
 *
 * # Why this file exists
 *
 * It separates "this arm is slow" from "this arm's transport is slow". The same trick isolated the
 * `worker` arm earlier, where a null entry point gave 50,661 rps against 47,525 for the real app —
 * so the hop, not the application, was the cost.
 *
 * Here it produced the number that explains the `serve` row:
 *
 *     null            90,140 rps   <- the transport's ceiling, with no PHP work at all
 *     real app        54,700 rps   <- that ceiling minus one framework boot per request
 *     `attach` real   92,179 rps   <- the same ceiling, boot paid once in the master
 *
 * `90,140` against `attach`'s `92,179` is the finding: the embedded engine and the plain CLI master
 * are **within 2.2% of each other on the transport**, and the whole distance between the two arms is
 * the boot `--serve` cannot hoist. That is a property of the mode, not of the engine, and a script
 * cannot fix it — nothing survives the request. Measured directly, a global, a `function_exists`
 * definition and a class static all reset on every request in the same child:
 *
 *     globals=1 func_defined_now=yes static=1 classstatic=1
 *     globals=1 func_defined_now=yes static=1 classstatic=1      (second request, same child)
 *
 * # Why the constant is a hard-coded string rather than a read of `../text.txt`
 *
 * `run-hop.sh`'s byte gate hashes the response and compares it to `text.txt`, so the two must agree
 * byte for byte — including the CRLF terminator the benchmark file carries. Reading `text.txt` here
 * would be a second source of truth that a future edit could silently desynchronise from the gate;
 * writing the same 59 bytes makes the gate the only thing that can disagree, which is where it
 * belongs.
 */

header('Content-Type: text/plain; charset=utf-8');
echo "Volucer language benchmark: GET /text, one constant body.\r\n";
