<?php

declare(strict_types=1);

/**
 * The Swoole arms' entry point: an HTTP server written in an extension, driving the same BenchApp.
 *
 * It uses the `sailantis/azera-swoole` adapter rather than a hand-rolled loop, so the arm measures
 * the adapter and the server together rather than a benchmark-only reimplementation:
 *
 *   swoole-base      SWOOLE_BASE     each worker accepts on the shared socket and serves in-process
 *   swoole-process   SWOOLE_PROCESS  a reactor accepts and hands the connection's fd to a worker
 *
 * Environment, set by `scripts/matrix.sh`:
 *
 *   AZERA_SWOOLE_HOST / AZERA_SWOOLE_PORT     listen address
 *   AZERA_SWOOLE_WORKERS                      worker processes
 *   AZERA_SWOOLE_MODE                         "base" | "process"
 *
 * The adapter boots the application once per worker in `onWorkerStart` (after the fork), disables
 * coroutines and never recycles a worker — the same warm shape as the `worker` arm, so a difference
 * between them is the server and not the process model.
 */

require __DIR__ . '/vendor/autoload.php';

if (!extension_loaded('swoole')) {
    fwrite(STDERR, "swoole-worker: the swoole extension is not loaded in this PHP\n");
    exit(1);
}

$server = new Azera\Swoole\AzeraSwooleServer([
    'host' => getenv('AZERA_SWOOLE_HOST') ?: '127.0.0.1',
    'port' => (int) (getenv('AZERA_SWOOLE_PORT') ?: 18700),
    'workers' => (int) (getenv('AZERA_SWOOLE_WORKERS') ?: 4),
    'root' => __DIR__,
    'mode' => getenv('AZERA_SWOOLE_MODE') ?: 'base',
    // The measured bytes are a page, not an API response; trusting forwarded headers is the real
    // deployment default and costs one header scan per request on every arm equally.
    'trust_proxy_headers' => true,
]);

$server->start();
