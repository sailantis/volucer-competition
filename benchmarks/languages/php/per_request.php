<?php

declare(strict_types=1);

/**
 * The front controller for the *per-request* memory model.
 *
 * `upstream.php` is the resident loop: ePHPm includes it once and it drives
 * `\ephpm\worker\take_request()` itself. This file is the other model. ePHPm includes it once per
 * request, PHP emits the response through the SAPI, and nothing survives between requests except
 * what OPcache holds.
 *
 * It exists because `upstream.php` cannot serve both. That file picks its branch with
 * `function_exists('ephpm\\worker\\take_request')`, and those functions are compiled into ePHPm in
 * *both* modes — so under `per_request` it took the worker branch, found no request queue, and
 * answered every URL with a 200 and an empty body. A gate would eventually have caught that; a
 * 200 with zero bytes is not something to discover from a throughput number.
 *
 * The route is fixed at `/text` rather than taken from `REQUEST_URI`, and that is what the model
 * actually is: a per-request server maps one script to one URL. An FPM pool behind nginx does the
 * same thing through `fastcgi_param SCRIPT_FILENAME`, so both sides of that comparison route the
 * same way and neither is paying for a router lookup the other does not do.
 *
 * Booted per request, which is the whole point — no state is carried over, so there is nothing to
 * amortise and `$app->cleanup()` has nothing to release.
 */

require __DIR__ . '/bootstrap.php';
require __DIR__ . '/App.php';

use App\Languages\App;

$app = new App();
$app->bootstrap();

$result = $app->dispatch('GET', '/text');

http_response_code($result->status);
foreach ($result->headers as $name => $values) {
    foreach ((array) $values as $index => $value) {
        header($name . ': ' . $value, $index === 0);
    }
}
echo $result->body;
