<?php

declare(strict_types=1);

/**
 * The `ephpm-worker` arm's entry point: ePHPm's resident worker mode.
 *
 * `[php] mode = "worker"` boots this file once per worker thread and the loop
 * below serves every request that worker is handed — the same warm model
 * `embedded-worker.php` gives the volucer embedded arms and `worker.php` gives
 * the attach/worker arms: the application boot is paid once per worker, not per
 * request.
 *
 * The script lives under `document_root` (`public/`) because ePHPm resolves
 * `[php.worker] script` against the document root and refuses a path that
 * resolves outside it; the application and the vendor tree are one level up, as
 * they are for `public/index.php`.
 *
 * `send_response()` takes the `name => list<string>` shape every Azera response
 * holds, which is why the header is written as a one-element list.
 */

$root = dirname(__DIR__);
$dbPath = $root . '/data/bench.sqlite';
$bare = getenv('BENCH_BARE') === '1';
if (!$bare && !file_exists($dbPath)) {
    error_log('Database not found. Run: php seed.php');
    exit(1);
}

require $root . '/vendor/autoload.php';
require $root . '/BenchApp.php';

// The harness reads this line back from the arm's log to prove the opcache mode
// and the JIT mode this worker actually started with (assert_mode_live): ePHPm
// builds the engine's php.ini from its own config keys, so a wrong
// `ini_overrides` row would otherwise be invisible. `error_log` rather than
// `fwrite(STDERR)`: the worker SAPI defines no STDERR stream.
$opcache = opcache_get_status(false);
error_log(sprintf(
    '[ephpm-worker] pid %d  php %s  memory_limit=%s  opcache=%s  validate_timestamps=%s'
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

while (($envelope = \Ephpm\Worker\take_request()) !== null) {
    // In worker mode PHP does not populate superglobals per request, so the
    // request comes from the envelope ePHPm hands over.
    $server = $envelope->serverVars();
    $result = $app->dispatch(
        (string) ($server['REQUEST_METHOD'] ?? 'GET'),
        (string) ($server['REQUEST_URI'] ?? '/'),
    );
    $app->cleanup();

    \Ephpm\Worker\send_response(
        $result->status,
        ['Content-Type' => ['text/html; charset=utf-8']],
        $result->body,
    );
}
