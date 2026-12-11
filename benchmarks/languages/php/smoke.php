<?php

declare(strict_types=1);

/**
 * The PHP arm's real logic, without a server.
 *
 * Boots the application, dispatches `GET /text` through the router and dispatcher, and asserts
 * three things: the status, that the body is byte-identical to `text.txt`, and that the content
 * type is the one every other arm sends. It is the check that can run on any machine with PHP —
 * including the Windows one this repository is developed on, where the `attach` supervisor
 * cannot start at all because PHP has no `fork()` there.
 *
 *     php benchmarks/languages/php/smoke.php
 *
 * Exits non-zero with the failing assertion on the first mismatch, so it is usable as a gate.
 */

require __DIR__ . '/bootstrap.php';
require __DIR__ . '/App.php';

use App\Languages\App;
use Azera\Http\Response;

$app = new App();
$app->bootstrap();

$result = $app->dispatch('GET', '/text');
$expected = dirname(__DIR__) . '/text.txt';
$want = file_get_contents($expected);

if ($want === false) {
    fwrite(STDERR, "SMOKE FAILED: cannot read $expected\n");
    exit(1);
}

$failures = [];

if ($result->status !== 200) {
    $failures[] = sprintf('status is %d, expected 200', $result->status);
}

if ($result->body !== $want) {
    $failures[] = sprintf(
        "body is not text.txt (got %d bytes, expected %d); sha256 got %s want %s",
        strlen($result->body),
        strlen($want),
        hash('sha256', $result->body),
        hash('sha256', $want),
    );
}

// The header the arm sends is a constant, so asserting it against itself would prove nothing.
// What is worth proving is that the constant still agrees with what the framework would have
// sent — that is the claim the arm's comment makes, and the one that would silently rot if a
// controller changed `Response::text()` or the framework changed a default.
//
// It is checked by building the response directly rather than through `App::dispatch()`, so the
// assertion costs the measured path nothing and `App` grows no second entry point for a test.
$sent = App::HEADERS['Content-Type'] ?? null;
$sentFirst = is_array($sent) ? ($sent[0] ?? null) : $sent;
if ($sentFirst !== 'text/plain; charset=utf-8') {
    $failures[] = sprintf(
        'the arm sends Content-Type %s, expected text/plain; charset=utf-8',
        is_string($sentFirst) ? $sentFirst : '(absent)',
    );
}

// A flat `name => string` map is what Azera < 0.5 returns, a `name => list<string>` map from 0.5
// on; both are read here rather than pinning a shape, because which one the vendored framework
// returns is not what this assertion is about.
$fromFramework = Response::text('x')->getHeaders()['Content-Type'] ?? null;
$fromFramework = is_array($fromFramework) ? ($fromFramework[0] ?? null) : $fromFramework;
if ($fromFramework !== $sentFirst) {
    $failures[] = sprintf(
        'the constant disagrees with the framework: arm sends %s, Response::text() says %s',
        is_string($sentFirst) ? $sentFirst : '(absent)',
        is_string($fromFramework) ? $fromFramework : '(absent)',
    );
}

// The negative case, because "the route answers /text" and "the application routes at all" are
// different claims: an application that answered `text.txt` for every path would pass the
// checks above and would be measuring a file server.
$miss = $app->dispatch('GET', '/no-such-page');
if ($miss->status !== 404) {
    $failures[] = sprintf('/no-such-page answered %d, expected 404', $miss->status);
}

if ($failures !== []) {
    fwrite(STDERR, "SMOKE FAILED\n");
    foreach ($failures as $failure) {
        fwrite(STDERR, "  - $failure\n");
    }
    exit(1);
}

printf(
    "SMOKE OK: GET /text -> 200, %d bytes, sha256 %s\n",
    strlen($result->body),
    substr(hash('sha256', $result->body), 0, 16),
);
printf("           GET /no-such-page -> 404\n");
