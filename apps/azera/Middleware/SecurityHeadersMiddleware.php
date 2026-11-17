<?php
/**
 * Security headers middleware.
 *
 * Sets common security response headers that real apps apply on every
 * request.  This adds a realistic per-request overhead (header inspection
 * + modification) that all full-stack frameworks pay in their middleware
 * pipeline.
 */

namespace App\Azera\Middleware;

use Azera\AppContext;
use Azera\Core\MiddlewareInterface;
use Azera\Http\Response;

class SecurityHeadersMiddleware implements MiddlewareInterface
{
    private const HEADERS = [
        'X-Frame-Options'                   => 'SAMEORIGIN',
        'X-Content-Type-Options'            => 'nosniff',
        'X-XSS-Protection'                  => '1; mode=block',
        'Referrer-Policy'                   => 'strict-origin-when-cross-origin',
        'X-Permitted-Cross-Domain-Policies' => 'none',
    ];

    /**
     * Whether this Response build still exposes `setHeader($name, $value)`.
     *
     * Azera 0.4.x and the release that restores name-keyed headers have it; the
     * dev line in between kept only `replaceHeader()`, which takes a complete
     * line. Resolved once per instance rather than per header.
     */
    private ?bool $hasSetHeader = null;

    public function process(AppContext $ctx, callable $next): ?Response
    {
        $response = $next();

        if (!$response instanceof Response) {
            return $response;
        }

        if ($this->hasSetHeader ??= method_exists(Response::class, 'setHeader')) {
            foreach (self::HEADERS as $name => $value) {
                $response->setHeader($name, $value);
            }

            return $response;
        }

        foreach (self::HEADERS as $name => $value) {
            $response->replaceHeader($name . ': ' . $value);
        }

        return $response;
    }
}