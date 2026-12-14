<?php

declare(strict_types=1);

/**
 * The Swoole arms: **one entry point, two process models**, selected by `SWOOLE_MODE`.
 *
 * Swoole is the control experiment this benchmark was missing. It is a warm, no-hop, multi-process
 * server written by somebody else, so it can answer a question our own arms cannot: is the gap
 * between `embedded_language` and the forking arms a property of *volucer*, or a property of
 * *sending a request to another process*?
 *
 * The two modes are that experiment inside one vendor's codebase:
 *
 *   SWOOLE_BASE     each worker process accepts and serves in-process. **No hop.** This is
 *                   `embedded_language`'s cell reached with processes instead of threads.
 *   SWOOLE_PROCESS  a master runs reactor threads that `accept()` and hand the connection to a
 *                   worker over a Unix socket. **The hop**, and the same architecture as `worker`.
 *
 * `PROCESS` is Swoole's default. Running only the default is how "Swoole is slow" gets published
 * about a vendor while the arm actually measured was ours — the identical mistake this directory
 * was created to correct for volucer, so both modes are here and the report names which is which.
 *
 * # The boot lives in `onWorkerStart`, and that is load-bearing
 *
 * The warm property is what makes any of these arms comparable: the framework boots once and then
 * dispatches per request. Swoole forks its workers and *then* runs `onWorkerStart` in each child, so
 * the boot cannot be hoisted above the fork by requiring files at the top of this file — the
 * `require`s above only populate the master's class table for the child to inherit; the container
 * itself is built per child below. Moving `bootstrap()` out of `onWorkerStart` would turn these
 * arms cold and the comparison would collapse into a measurement of Azera's boot time.
 *
 * The consequence for **memory** is the opposite of `attach`'s and is reported as measured rather
 * than argued: because the boot happens after the fork, each of the N workers builds its own
 * container, so these arms do not get the copy-on-write sharing that makes `attach` cheap.
 *
 * # Why `enable_coroutine` is false, and the larger reason it must stay false
 *
 * With coroutines on, one worker multiplexes many in-flight requests and the arm stops being
 * comparable with `worker`/`attach`, which answer one request per process at a time. Off, a worker
 * reads a connection, answers it, and reads the next — the same shape as every other warm arm here,
 * so a difference between arms is not a difference in concurrency model.
 *
 * **That comparability argument is the weaker one.** The stronger one is correctness: `App` holds
 * `AppContext::instance()`, a process-scoped singleton that `dispatch()` mutates and `cleanup()`
 * unsets. A coroutine only switches at a yield point, so with `GET /text` — no I/O — nothing yields and
 * nothing crosses. Add one blocking call inside dispatch and requests begin reading each other's
 * container entries: measured at 0 correct out of 25 returned with a 2 ms yield, the rest fatal. See
 * `RESULTS-swoole.md`. `SWOOLE_COROUTINE=1` exists to reproduce that, not to be deployed.
 */

require __DIR__ . '/../php/bootstrap.php';
require __DIR__ . '/../php/App.php';

use App\Languages\App;
use Swoole\Http\Request as SwooleRequest;
use Swoole\Http\Response as SwooleResponse;
use Swoole\Http\Server as SwooleServer;

$host = getenv('SWOOLE_HOST') ?: '127.0.0.1';
$port = (int) (getenv('SWOOLE_PORT') ?: 18704);
$workers = (int) (getenv('SWOOLE_WORKERS') ?: 8);
$mode = strtolower(getenv('SWOOLE_MODE') ?: 'base');
$coroutine = (bool) (int) (getenv('SWOOLE_COROUTINE') ?: 0);

$modeConstant = $mode === 'process' ? SWOOLE_PROCESS : SWOOLE_BASE;

$server = new SwooleServer($host, $port, $modeConstant, SWOOLE_SOCK_TCP);

$server->set([
    'worker_num' => $workers,
    'task_worker_num' => 0,
    'daemonize' => false,
    'log_level' => SWOOLE_LOG_WARNING,
    // Off by default: one request per worker at a time, matching `worker`/`attach`. With it on, one
    // worker multiplexes many in-flight requests onto coroutines, which is a different concurrency
    // model and — because the application's container is a process-scoped singleton that the
    // request loop below *mutates* between requests — not necessarily a valid one. See `README.md`.
    'enable_coroutine' => $coroutine,
    // **Never recycle.** A recycled worker re-runs `onWorkerStart`, which would silently turn a
    // warm arm into a cold one partway through a run — the same trap as reading `max_requests = 0`
    // as "recycle always" on the volucer side.
    'max_request' => 0,
    'open_tcp_nodelay' => true,
    'backlog' => 4096,
    // Compression would change the body bytes and the gate would reject an arm that is right.
    'http_compression' => false,
]);

/** @var App|null $app */
$app = null;

$server->on('workerStart', static function (SwooleServer $server, int $workerId) use (&$app): void {
    $app = new App();
    $app->bootstrap();
});

$server->on('request', static function (SwooleRequest $request, SwooleResponse $response) use (&$app): void {
    if ($app === null) {
        $response->status(500);
        $response->end('worker started without a boot');

        return;
    }

    $uri = (string) ($request->server['request_uri'] ?? '/text');
    $path = (string) parse_url($uri, PHP_URL_PATH);
    $method = (string) ($request->server['request_method'] ?? 'GET');

    $result = $app->dispatch($method, $path === '' ? '/text' : $path);

    // The resident-worker contract, as every other warm arm pays it.
    $app->cleanup();

    $response->status($result->status);
    foreach ($result->headers as $name => $values) {
        foreach ((array) $values as $value) {
            $response->header((string) $name, (string) $value);
        }
    }
    $response->end($result->body);
});

$server->start();
