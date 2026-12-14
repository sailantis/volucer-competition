<?php

declare(strict_types=1);

/**
 * The `embedded_language` arm's worker entry point — the arm the docs quote as "no hop", but which
 * had no arm anywhere in this repository.
 *
 * The interpreter is loaded into volucer's own process, so a request reaches the application
 * through a C ABI and its answer comes back in memory: there is no transport and no second
 * process. `mode = "worker"` means the entrypoint boots **once per lane**, inside one resident PHP
 * request, and the loop below runs until the lane is told to stop.
 *
 * **`take_request()`/`send_response()` are the module's own functions, not the SDK's.** They are
 * compiled into `volucer_php.so` under the `Volucer\Worker` namespace, which is why this file does
 * not use the SDK's `Worker` class — an embedded lane has no socket to connect to. The two names
 * resolve only through the module, so a run that failed to load it fails here with "call to
 * undefined function" rather than quietly serving nothing.
 *
 * The application is required from `../php/` for the same reason `worker.php` does: a difference
 * between two arms must not be the application.
 */

require __DIR__ . '/../php/bootstrap.php';
require __DIR__ . '/../php/App.php';

use App\Languages\App;

$app = new App();
// Once per lane. This is the property worker mode exists for, and it is what makes this arm
// comparable with `worker` and `attach` on equal terms: all three bootstrap once and then dispatch
// per request.
$app->bootstrap();

while (($request = \Volucer\Worker\take_request()) !== null) {
    // `path()` rather than `uri()`: this page takes no query, and parsing one would be work the
    // other arms do not do.
    $path = $request->path();
    $result = $app->dispatch($request->method(), $path === '' ? '/text' : $path);

    // The module resets the request context between iterations, but it cannot reset *our* state:
    // an object that accumulates request data on a resident instance would leak it into the next
    // request. This is the application's own half of the contract.
    $app->cleanup();

    \Volucer\Worker\send_response($result->status, $result->headers, $result->body);
}
