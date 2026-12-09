<?php

declare(strict_types=1);

namespace App\Languages;

use Azera\Core\Controller;
use Azera\Http\Response;

/**
 * The benchmark's one route.
 *
 * `GET /text` answers the exact bytes of `benchmarks/languages/text.txt` as
 * `text/plain; charset=utf-8`. Every other language's arm answers the same bytes from the
 * same file, so a difference between two arms is never the response.
 *
 * `Response::text()` rather than `Response::json()` on purpose: this arm is meant to be the
 * cheapest thing a framework can be asked to do — route, dispatch, and hand back a constant
 * — and JSON serialisation would add a cost the other three arms do not pay.
 */
final class TextController extends Controller
{
    public function indexAction(): Response
    {
        return Response::text(TEXT);
    }
}
