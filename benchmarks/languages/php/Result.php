<?php

declare(strict_types=1);

namespace App\Languages;

/**
 * One response, as a value.
 *
 * The three attach arms reach their server through three different SDKs, and this is the
 * one thing the application itself produces. Keeping it a plain readonly value rather than
 * any server's own type is what lets `supervisor.php` and `smoke.php` share the application
 * without either of them knowing about the other.
 */
final class Result
{
    /**
     * Azera's `Response::getHeaders()` shape: `array<string, list<string>>`, a PSR-7 map, because a
     * field such as `Set-Cookie` repeats. It is handed to each SDK unchanged — volucer's decoder
     * accepts a map directly and unfolds it into the wire's `Vec<(String, String)>`, so no
     * application in this benchmark converts headers.
     *
     * @param array<string, list<string>> $headers
     */
    public function __construct(
        public readonly int $status,
        public readonly array $headers,
        public readonly string $body,
    ) {
    }
}
