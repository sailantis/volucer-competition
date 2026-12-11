<?php

declare(strict_types=1);

namespace App\Languages;

use Azera\AppContext;
use Azera\Http\Request;
use RuntimeException;

/**
 * The benchmark application, booted once and then dispatched per request.
 *
 * Deliberately the same shape as `apps/hello/HelloApp.php` — a `bootstrap()` that builds the
 * container, a `dispatch()` that turns one request into one response, and a `cleanup()` the
 * worker calls between requests — so the only thing this arm adds to a comparison is the
 * page, not a second way of wiring an application.
 *
 * The route table is registered once, at boot, and the router and dispatcher are reused for
 * every request. That is the whole premise of the warm model: the boot is paid here and never
 * again. The framework is Azera, the same one every published number in this repository
 * measures, because Fastify and Roda are frameworks too and an arm with no router to pay for
 * would be the odd one out.
 */
final class App
{
    /**
     * The one header every arm sends, in Azera's `name => list<string>` shape.
     *
     * A list rather than a bare string because that is the shape every Azera ≥ 0.5 response
     * holds, so this map could be handed to an SDK unchanged. That keeps the header from being
     * a difference between this arm and the ones that predate the multi-value model.
     *
     * @var array<string, list<string>>
     */
    public const HEADERS = ['Content-Type' => ['text/plain; charset=utf-8']];

    private ?AppContext $ctx = null;

    /**
     * Boot the application. Called before the fork, so every child inherits the booted
     * container instead of building one of its own.
     */
    public function bootstrap(): void
    {
        AppContext::setInstance(new AppContext());
        $ctx = AppContext::instance();

        $ctx->router()->get('/text', TextController::class . '::indexAction');

        // The dispatcher resolves the controller name relative to this namespace, so the
        // route above names a class rather than a path.
        $ctx->dispatcher()->setBaseNamespace(__NAMESPACE__);

        $this->ctx = $ctx;
    }

    /**
     * Dispatch one request and return its status, headers and body.
     *
     * The URI is the path alone: this page takes no query, and letting one through would only
     * add work the other arms do not do.
     *
     * **The framework's response headers are not read.** Falcon is told `resp.content_type` and
     * Roda assigns `response['Content-Type']`: both *name* the field rather than asking the
     * framework what it decided, and both send the same constant this application sends. Reading
     * `getHeaders()` here would therefore be work no other arm does, and its only possible effect
     * is to disagree with a gate that already pins the value. It also keeps the arms comparable
     * across a shape the others do not have — Azera ≥ 0.5 returns `array<string, list<string>>`,
     * earlier versions returned a flat map.
     */
    public function dispatch(string $method, string $uri): Result
    {
        $ctx = $this->ctx ?? throw new RuntimeException('dispatch() before bootstrap()');

        // A synthetic `$_SERVER` rather than the real one. The arms differ in whether PHP's
        // SAPI populated it at all, and letting that leak into the comparison would charge one
        // arm for a superglobal it never read.
        $request = new Request([
            'REQUEST_URI' => $uri,
            'REQUEST_METHOD' => $method,
            'SERVER_PROTOCOL' => 'HTTP/1.1',
            'HTTP_HOST' => 'bench.local',
            'SCRIPT_NAME' => '/index.php',
        ]);
        $ctx->set(Request::class, $request);

        $route = $ctx->router()->match($request->path(), $request->method());
        if ($route === null) {
            return new Result(404, self::HEADERS, 'Not Found');
        }

        $response = $ctx->dispatcher()->dispatch($route);

        return new Result(
            $response->getStatus(),
            self::HEADERS,
            $response->getBody(),
        );
    }

    /**
     * The resident-worker contract: drop this request's state before the next one.
     *
     * A forked child serves its connection until the server closes it, so it answers many
     * requests. Without this the request-scoped heap survives into the next one, which shows up
     * as memory and latency climbing across a run rather than as an error.
     */
    public function cleanup(): void
    {
        $this->ctx?->clearRequestScope();
    }
}
