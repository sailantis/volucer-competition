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
 * **Three shapes arrive here, and only the first was handled before this was fixed.**
 * Measured on PHP 8.5.11 with `Azera\Http\Response`:
 *
 *   1. `array<string, string>`                 — `Response::text()` / `::html()`. The common case.
 *   2. `array<string, list<string>>`           — a repeated field such as `Set-Cookie`, which is
 *                                                `getHeaders()`'s declared return type and what
 *                                                `setHeaders()` / the constructor produce.
 *   3. `list<array{0: string, 1: string}>`     — already pairs. `Response::json()` used to build
 *                                                this.
 *
 * Shape 2 used to be coerced with `(string) $value`, which is a PHP "Array to string conversion"
 * warning and yields the literal string `Array` — so a response that set two cookies sent
 * `Set-Cookie: Array` once and the gate would have caught it, while a response with **one** cookie
 * sent `Array` and looked plausible. Shape 3 was returned as-is without the per-value unwrapping
 * that shape 2 needs, so the two cannot share a branch.
 *
 * The framework is not returning the wrong thing: `getHeaders()` is the PSR-7 shape, list-of-values
 * per name, and that is correct. The conversion to the SDK's ordered pair list is this function's
 * job, and it has to handle a list of values.
 *
 * @param array<int|string, mixed> $headers
 * @return list<array{0: string, 1: string}>
 */
function header_pairs(array $headers): array
{
    // The list form: already pairs, possibly repeated (a `Set-Cookie` per value).
    if (array_is_list($headers)) {
        $pairs = [];
        foreach ($headers as $pair) {
            if (is_array($pair) && count($pair) >= 2) {
                $pairs[] = [(string) $pair[0], (string) $pair[1]];
            }
        }

        return $pairs;
    }

    // The map form, with one value or a list of them per name. Every value gets its own pair, so
    // a repeated field keeps every line rather than collapsing to one.
    $pairs = [];
    foreach ($headers as $name => $values) {
        foreach (is_array($values) ? $values : [$values] as $value) {
            $pairs[] = [(string) $name, (string) $value];
        }
    }

    return $pairs;
}
