<?php

declare(strict_types=1);

/**
 * The FastCGI front controller for the php-fpm comparison.
 *
 * php-fpm runs one script per request and hands the response back through FastCGI, so this is the
 * same memory model as ePHPm's `per_request` above and the same file shape — boot, dispatch the
 * fixed `/text` route, emit. Two servers, one model: a difference between them is then a
 * difference in the server, not in what the application does.
 *
 * nginx sets `SCRIPT_FILENAME` to this file for every path, so it is the front controller rather
 * than a script named in the URL. Nothing here reads `REQUEST_URI` beyond deciding *not* to route
 * on it, which is deliberate: an FPM pool and a per-request ePHPm both map one script to one URL,
 * and giving one of them a router would price the other for something it does not do.
 *
 * OPcache is what makes this viable at all — without it every request would recompile
 * `bootstrap.php`, `App.php` and the framework. It is on in the pool
 * (`opcache.enable=1`), and the JIT comes from the host drop-in because `opcache.jit` is
 * `PHP_INI_SYSTEM` and a `php_admin_value` line for it is accepted but inert.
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
