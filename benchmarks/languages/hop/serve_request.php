<?php

declare(strict_types=1);

/**
 * The `serve` arm's per-request script — the entry point `volucer-php-host --serve` executes
 * through its embed SAPI, one execution per request, in a child forked from one booted master.
 *
 * # Why this file is not `supervisor.php`
 *
 * The `attach` arm's master is `supervisor.php`, which is a *supervisor*: it boots the application
 * once and calls `Volucer\Supervisor::serve()`, which accepts connections and forks. That shape
 * only works when the supervisor owns the relay and answers the worker protocol itself.
 *
 * `volucer-php-host --serve` already owns the relay and forks. So it cannot use a supervisor as its
 * script: it needs a script that answers **one** request and returns, because the host calls
 * `Thread::execute(script)` per request through the engine. Giving it `supervisor.php` produced a
 * pool that connected, logged 239 requests, and answered none of them — the failure `run-hop.sh`
 * reports as "serve never answered 200", which is the correct diagnosis and not an arm that is
 * merely slow.
 *
 * # What is deliberately the same as every other arm
 *
 * The route, the controller, the headers and the 59-byte body all come from `../php/App.php`, the
 * same class the `attach`, `worker` and `embedded` arms boot. The only thing this file adds to the
 * comparison is the process model: an embedded NTS engine, booted once, forked per connection.
 *
 * # What is deliberately different
 *
 * The application is booted **per request** here, not per process. That is not a choice this file
 * makes — see the measurement below, which shows no PHP state survives a request in this mode — and
 * it is the arm's single largest cost. It is charged to the arm rather than hidden, because the
 * alternative is a row that silently measures a different design.
 *
 * `../php/bootstrap.php` is required rather than assumed: the embed SAPI runs with whatever INI
 * the host was given, and the autoloader is a property of the application, not of the SAPI.
 */

require_once __DIR__ . '/../php/bootstrap.php';
require_once __DIR__ . '/../php/App.php';

use App\Languages\App;

/*
 * **The boot cannot be hoisted, and that was measured rather than assumed.**
 *
 * `--serve` exists for "one boot shared by every child", so the first version of this file tried to
 * memoise the application in a function `static` and `require_once`. It changed nothing (54,700 vs
 * 56,240 rps), and the reason is that the embed SAPI gives the script **no state that outlives one
 * request**. Probed directly with a script that increments a global, defines a function guarded by
 * `function_exists`, and bumps a class static, every one of the three reset on every request:
 *
 *     globals=1 func_defined_now=yes static=1 classstatic=1
 *     globals=1 func_defined_now=yes static=1 classstatic=1      (second request, same child)
 *
 * So the boot is paid **per request** here. That is not a defect of this harness and not something a
 * script can fix; it is the difference between the two shapes, and it is what the row measures:
 *
 *     serve + null script (no PHP work)   90,140 rps   <- the transport's ceiling
 *     serve + this app (boot per request) 54,700 rps   <- ceiling minus one boot per request
 *     attach + this app (boot inherited)  92,179 rps   <- ceiling, boot paid once in the master
 *
 * `attach` boots in the master before forking, so its children inherit the built container; `--serve`
 * forks from a master that never ran this script, so each execution starts from nothing. The engine
 * and the OPcache segment *are* shared — the `php 8.5.13` banner and the 2.41 µs dispatch are real —
 * but the application's own bootstrap is not.
 */

$app = new App();
$app->bootstrap();

$path = (string) parse_url((string) ($_SERVER['REQUEST_URI'] ?? '/text'), PHP_URL_PATH);
$result = $app->dispatch(
    (string) ($_SERVER['REQUEST_METHOD'] ?? 'GET'),
    $path === '' ? '/text' : $path,
);

// Per request, not per process: the next request may name a different route, and the state this one
// touched must not reach it — the same rule the `worker` and `embedded_language` arms follow.
$app->cleanup();

foreach ($result->headers as $name => $values) {
    foreach ((array) $values as $value) {
        header($name . ': ' . $value, false);
    }
}

http_response_code($result->status);
echo $result->body;
