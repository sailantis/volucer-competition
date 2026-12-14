<?php

declare(strict_types=1);

/**
 * The file volucer will actually name, for the `serve` arm only.
 *
 * `volucer-php-host --serve` resolves the script to run in this order: the `script_filename` the
 * request carries, then the host's own `--script` default. Volucer always fills in the first — it
 * resolves its default front controller (`index.php`) against `document_root` and sends the
 * absolute path — so `--script` is never reached for a normal HTTP request, and the arm fails with
 *
 *     500  Fatal error: Failed opening required '.../php/index.php'
 *
 * which `run-hop.sh` correctly reports as "serve never answered 200". The fix is not to pass a
 * different `--script`: it is to make the path volucer names exist, because that is the path the
 * engine will execute. This file is one `require` so the entry point itself stays a single source
 * of truth, `serve_request.php`, which is also what `--script` names for the paths that carry none.
 */

require __DIR__ . '/serve_request.php';
