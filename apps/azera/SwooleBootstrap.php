<?php

declare(strict_types=1);

/**
 * The bootstrap provider the Swoole arms start through.
 *
 * `swoole-worker.php` runs `AzeraSwooleServer`, whose `WorkerBootstrap` resolves a framework
 * `BootstrapProvider` from the application root and calls `boot()` inside each worker after Swoole
 * has forked. This app's own `Bootstrap::boot(string $dbPath)` is a static with an argument, so it
 * cannot implement that interface directly; this is the three-line adapter that supplies the
 * database path and lets the framework resolve it by discovery like any other application.
 */

namespace App\Azera;

use Azera\Boot\BootstrapProvider;

final class SwooleBootstrap implements BootstrapProvider
{
    public function boot(): void
    {
        Bootstrap::boot(dirname(__DIR__, 2) . '/data/bench.sqlite');
    }
}
