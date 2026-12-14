<?php

declare(strict_types=1);

/**
 * The resident entrypoint for the `serve` arm: boot once per child, then loop over requests.
 *
 * # Why this file exists separately from `serve_request.php`
 *
 * `--serve` has two modes and they need different entrypoints, because they sit on opposite sides of
 * PHP's request lifecycle:
 *
 * - **per-request** runs `php_request_startup()` → script → `php_request_shutdown()` for every HTTP
 *   request. Any ordinary script works, and the application's bootstrap is paid **per request**.
 * - **resident** opens one PHP request per *child*, runs this file inside it, and the file loops on
 *   `\Volucer\Worker\take_request()`. Everything above the loop is paid once per child.
 *
 * The second is what "one boot shared by every child" was supposed to mean, and on the reference rig
 * the difference is not small: per-request measured 55,105 rps against `attach`'s 93,249, and a null
 * script showed the engine and transport were not the cause (90,140 rps). The boot was.
 *
 * # Why the loop cannot be replaced by a single dispatch
 *
 * `take_request()` returns `null` when the host has no more work for this lane — a drain, a recycle, or
 * the connection closing. That `null` is the loop's only exit, so a script that returns after one
 * request ends the lane and the connection, which looks exactly like a crash to the supervisor.
 *
 * # What is deliberately the same as every other arm
 *
 * The route, the controller, the headers and the 59-byte body all come from `../php/App.php`, the same
 * class `attach`, `worker` and `embedded_language` boot. `../php/bootstrap.php` is required rather than
 * assumed: the embed SAPI runs with whatever INI the host was given.
 *
 * The `cleanup()` after each request is the same rule the other warm arms follow — the next request may
 * name a different route and must not inherit this one's state.
 */

require __DIR__ . '/../php/bootstrap.php';
require __DIR__ . '/../php/App.php';

use App\Languages\App;
use Volucer\Worker\Envelope;

// Above the loop, so it is paid once per child rather than once per request. This is the entire
// reason the resident mode exists.
$app = new App();
$app->bootstrap();

while (($request = \Volucer\Worker\take_request()) instanceof Envelope) {
    $path = (string) parse_url($request->path(), PHP_URL_PATH);
    $result = $app->dispatch($request->method(), $path === '' ? '/text' : $path);

    $app->cleanup();

    // `Response::getHeaders()` is a PSR-7 map of name => list of values, which is the shape the worker
    // protocol's `send_response()` takes. Flattening it here would put a per-request loop in every
    // application that ever answers a request.
    \Volucer\Worker\send_response($result->status, $result->headers, $result->body);
}
