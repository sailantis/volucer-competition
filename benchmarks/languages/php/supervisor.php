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

        return new Volucer\Response($result->status, header_pairs($result->headers), $result->body);
    },
);

/**
 * Azera's header map as the SDK's ordered list of pairs.
 *
 * Azera's shape is not guaranteed across response builders in one version: `getHeaders()`
 * declares `array<string,string>`, while `Response::json()` constructs a list of pairs. Both
 * are accepted here, because a route that switched from `text()` to `json()` would otherwise
 * send a header map the SDK serialises as `["0" => "Content-Type", "1" => "..."]`.
 *
 * @param array<int|string, mixed> $headers
 * @return list<array{0: string, 1: string}>
 */
function header_pairs(array $headers): array
{
    // The associative form: one value per name.
    if (!array_is_list($headers)) {
        $pairs = [];
        foreach ($headers as $name => $value) {
            $pairs[] = [(string) $name, (string) $value];
        }

        return $pairs;
    }

    // The list form: already pairs, possibly repeated (a `Set-Cookie` per value).
    $pairs = [];
    foreach ($headers as $pair) {
        if (is_array($pair) && count($pair) >= 2) {
            $pairs[] = [(string) $pair[0], (string) $pair[1]];
        }
    }

    return $pairs;
}
