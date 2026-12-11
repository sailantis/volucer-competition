<?php

declare(strict_types=1);

/**
 * The attach arm — volucer `attach`: boot once, then accept-and-fork.
 *
 * The server starts no PHP in this mode. It dials the relay this process listens on, once per
 * pool slot, and each accepted connection is served by a child forked from the heap the master
 * built. The interpreter, the loaded classes and the OPcache segment therefore exist **once**
 * for the whole pool rather than once per worker — that is the property `attach` exists for,
 * and the reason a constant page is a fair place to measure it: there is no framework boot left
 * to amortise, so the arm is priced on its transport and its process model alone.
 *
 *     php supervisor.php                              # relay from VOLUCER_RELAY_SOCKET
 *     php supervisor.php unix:/run/relay.sock          # explicit
 *
 * **Order matters.** The application boots before `Supervisor::serve()`, so the fork happens
 * after the boot and every child inherits it. Nothing that holds an open connection may be
 * built here: each child would inherit the handle and they would take turns reading from it.
 * This page opens none.
 */

require __DIR__ . '/bootstrap.php';
require __DIR__ . '/App.php';

use App\Languages\App;

$relay = ($argv[1] ?? '') === '' ? null : (string) $argv[1];

if (!class_exists(Volucer\Supervisor::class)) {
    fwrite(
        STDERR,
        "languages/php: this volucer-worker build has no Volucer\\Supervisor; raise the "
            . "sailantis/volucer-worker pin and run `composer update`\n",
    );
    exit(1);
}

$app = new App();

// The boot every child inherits. Moving this inside the handler would turn the arm into a
// per-connection boot and make it a different measurement.
$app->bootstrap();

Volucer\Supervisor::serve(
    $relay,
    static function (Volucer\Request $request) use ($app): Volucer\Response {
        $path = (string) parse_url($request->uri, PHP_URL_PATH);
        $result = $app->dispatch($request->method, $path === '' ? '/text' : $path);

        // Drop this request's scope before the next one is read. In a supervisor it matters
        // more than in a reused process: the next request may arrive on a *different* child,
        // which inherited none of this state.
        $app->cleanup();

        // `Response::getHeaders()` is handed to the SDK **as it is**. It is a PSR-7 map of name =>
        // list of values, and volucer's decoder accepts that shape directly: the wire carries a
        // `Vec<(String, String)>`, and unfolding a map into it is a property of the protocol rather
        // than of this application. Converting here would put a per-request loop — and a decision
        // about repeated fields — in every application that ever answers a request.
        return new Volucer\Response($result->status, $result->headers, $result->body);
    },
);
