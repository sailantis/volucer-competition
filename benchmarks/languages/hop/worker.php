<?php

declare(strict_types=1);

/**
 * The `worker` arm's entry point: volucer spawns this process once per slot and talks to it over a
 * pipe, so the framework boots here and every request reuses the container it built.
 *
 * This is one of the two *missing* arms the hop measurement needed. The language grid in `../` has
 * `php-attach` and `php-upstream`, but neither is volucer's `worker` backend, and there was no
 * `embedded_language` arm at all — so nothing in this repository could answer "what does the hop
 * cost" against the numbers `docs/02-BACKENDS.md` quotes.
 *
 * **Same application, same route, same constant body as every other arm.** It requires
 * `../php/bootstrap.php` and `../php/App.php` rather than defining a second app, because the whole
 * premise of a comparison is that a difference between two arms is not the application. Reading a
 * different `text.txt` or routing a different path here would silently make this a measurement of
 * the page.
 *
 *     volucer `worker` backend -> php hop/worker.php
 */

// `bootstrap.php` loads the autoloader itself, so requiring one here too would be a second
// `require` of the same file — and the path that would be obvious from this directory (`../vendor`)
// does not exist, because the vendor tree lives at the repository root.
require __DIR__ . '/../php/bootstrap.php';
require __DIR__ . '/../php/App.php';

use App\Languages\App;
use Volucer\Request;
use Volucer\Response;
use Volucer\Worker;

$app = new App();
// The boot every request reuses. Moving this into the handler would turn the arm into a
// per-request boot and make it `per_request` wearing this arm's name.
$app->bootstrap();

$worker = Worker::connect();

$worker->run(static function (Request $request) use ($app): Response {
    $path = (string) parse_url($request->uri, PHP_URL_PATH);
    $result = $app->dispatch($request->method, $path === '' ? '/text' : $path);

    // Drop this request's scope before the next one. In a resident worker the request-scoped heap
    // would otherwise survive, which shows up as memory and latency climbing across a run rather
    // than as an error.
    $app->cleanup();

    return new Response($result->status, $result->headers, $result->body);
});
