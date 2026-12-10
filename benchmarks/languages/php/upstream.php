<?php

declare(strict_types=1);

/**
 * The upstream arm — an HTTP origin that boots the app once and serves it itself.
 *
 * `attach` exists for the case where the server owns the application. This is the other
 * model: the origin runs its own listener and volucer relays HTTP to it, exactly as the
 * Python, Ruby and Node arms do. For PHP that origin is ePHPm, which links Zend in via FFI
 * and serves HTTP from the same process, so the web-server-to-PHP hop is gone by
 * construction rather than proxied.
 *
 *     ephpm serve --config <stamped> --listen 127.0.0.1:<origin> --document-root <this dir>
 *
 * **The boot happens at include time, once per worker**, which is what makes this arm
 * comparable with the other origin arms: Fastify, Falcon and Roda are all booted once and
 * then dispatched per request. Moving `bootstrap()` into the handler would make this the only
 * arm that rebuilds its container per request, and the difference would read as a PHP result.
 *
 * The config picks the mode, and the two differ in memory model rather than in syntax:
 *
 *   `[php] mode = "worker"`       a resident loop; the framework a worker booted survives
 *                                 across requests. This is what the benchmark uses, because
 *                                 it is the only mode comparable with the other three arms.
 *   `[php] mode = "per_request"`  stock Apache/FPM shape: a fresh PHP request context each
 *                                 time, so the boot below is paid per request. Correct, but
 *                                 not equivalent — the config template pins worker mode.
 */

require __DIR__ . '/bootstrap.php';
require __DIR__ . '/App.php';

use App\Languages\App;

/**
 * Booted once here, not inside the handler.
 *
 * The application is the same `App` the attach arm uses — same router, same route, same
 * controller — so a difference between the two PHP arms is never the application.
 */
$app = new App();
$app->bootstrap();

/**
 * One request in, one response out.
 *
 * Takes the SAPI's server variables rather than either mode's request object: worker mode
 * hands over an `Ephpm\Worker\Envelope` and per-request mode populates `$_SERVER`, and the
 * only thing this function needs from either is `REQUEST_URI` and `REQUEST_METHOD`. Keeping
 * that difference at the call site is what stops the two entry paths from drifting.
 *
 * @param array<string, mixed> $serverVars
 * @return array{0: int, 1: array<string, string>, 2: string}
 */
function respond(App $app, array $serverVars): array
{
    // The path alone. This page takes no query, and letting one through would only add work
    // the other arms do not do.
    $uri = (string) ($serverVars['REQUEST_URI'] ?? '/text');
    $path = (string) parse_url($uri, PHP_URL_PATH);

    $result = $app->dispatch(
        (string) ($serverVars['REQUEST_METHOD'] ?? 'GET'),
        $path === '' ? '/text' : $path,
    );

    // The resident-worker contract, the same one `supervisor.php` honours: drop this request's
    // scope before the next one. In a persistent worker the request-scoped heap would
    // otherwise survive, which shows up as memory and latency climbing across a run rather
    // than as an error.
    $app->cleanup();

    return [$result->status, $result->headers, $result->body];
}

if (\function_exists('ephpm\\worker\\take_request')) {
    // Worker mode. `take_request()` blocks until a request is available and returns null while
    // the pool drains, so the loop ends by itself on shutdown rather than spinning.
    while (($request = \ephpm\worker\take_request()) !== null) {
        [$status, $headers, $body] = respond($app, $request->serverVars());
        \ephpm\worker\send_response($status, $headers, $body);
    }
} else {
    // Per-request mode: ePHPm includes this file once per request and the response is whatever
    // the script emits. Reaching here means the config chose FPM semantics — the template does
    // not, so this branch exists so that a mis-stamped config fails visibly in the body gate
    // rather than crashing the origin.
    [$status, $headers, $body] = respond($app, $_SERVER);

    http_response_code($status);
    foreach ($headers as $name => $value) {
        header($name . ': ' . $value);
    }
    echo $body;
}
