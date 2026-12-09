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
     * `array<string, string>` because that is what Azera's `Response::getHeaders()` returns
     * for this framework version (`Http\Response.php` declares `array<string,string>`).
     * `Response::json()` in the same class builds a list of pairs instead, which is why
     * `supervisor.php` normalises rather than trusting one shape: a header map that is a list
     * on one arm and an associative array on another is a bug that only shows up on the arm
     * that happened to use `json()`.
     *
     * @param array<string, string> $headers
     */
    public function __construct(
        public readonly int $status,
        public readonly array $headers,
        public readonly string $body,
    ) {
    }
}
