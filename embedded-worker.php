<?php

declare(strict_types=1);

/**
 * The `embedded_language` arm's entry point: the interpreter loaded into
 * volucer's own process, with no transport and no second process.
 *
 * `mode = "worker"` boots `bootstrap()` once per lane and loops on the module's
 * own `\Volucer\Worker\take_request()` / `send_response()` functions. That is the
 * same warm model `worker.php` gives the attach and worker arms: the boot is paid
 * once per lane rather than per request.
 *
 * `send_response()` takes the `name => list<string>` shape every Azera response
 * holds, which is why the header is written as a one-element list.
 */

$dbPath = __DIR__ . '/data/bench.sqlite';
$bare = getenv('BENCH_BARE') === '1';
if (!$bare && !file_exists($dbPath)) {
    fwrite(STDERR, "Database not found. Run: php seed.php\n");
    exit(1);
}

require __DIR__ . '/vendor/autoload.php';
require __DIR__ . '/BenchApp.php';

// The harness reads this line back from the arm's log to prove the opcache mode
// the engine was actually started with (assert_mode_live). `error_log` rather
// than `fwrite(STDERR)`: the embed SAPI exposes no STDERR stream to the script.
//
// `jit` is the *effective* mode from opcache_get_status, not the ini spelling:
// the engine accepts a mode and can silently decline it (no ZTS JIT, a buffer
// too small), and the comparison only means something when every arm actually
// ran the same one.
$opcache = opcache_get_status(false);
error_log(sprintf(
    '[embedded-worker] pid %d  php %s  memory_limit=%s  opcache=%s  validate_timestamps=%s'
        . '  jit=%s  jit_on=%s  jit_kind=%s',
    getmypid(),
    PHP_VERSION,
    ini_get('memory_limit'),
    var_export((bool) ini_get('opcache.enable'), true),
    var_export((bool) ini_get('opcache.validate_timestamps'), true),
    (string) ini_get('opcache.jit'),
    (($opcache['jit']['on'] ?? false) ? 'true' : 'false'),
    (string) ($opcache['jit']['kind'] ?? '-'),
));

$app = new BenchApp($dbPath, $bare);
$app->bootstrap();

while (($request = \Volucer\Worker\take_request()) !== null) {
    $result = $app->dispatch($request->method(), $request->uri());
    $app->cleanup();

    \Volucer\Worker\send_response(
        $result->status,
        ['Content-Type' => ['text/html; charset=utf-8']],
        $result->body,
    );
}
