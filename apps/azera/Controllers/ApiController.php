<?php
/**
 * Azera REST API controller.
 *
 * Implements a minimal JSON REST API over the shared `items` table.
 * These endpoints are the "REST API" competition category — every
 * framework implements the same routes so the JSON serialization +
 * routing + controller overhead is compared apples-to-apples.
 *
 * Endpoints:
 *   GET    /api/items       — list items (JSON array, hydrated)
 *   GET    /api/items-fast  — list items (JSON array, not hydrated)
 *   GET    /api/items/{id}  — fetch a single item (JSON object)
 *   POST   /api/items       — create an item (JSON with new id)
 */

namespace App\Azera\Controllers;

use App\Azera\Models\Item;
use Azera\Core\Controller;
use Azera\Http\Response;

class ApiController extends Controller
{
    /**
     * GET /api/items — list items as a JSON array (hydrated entities).
     *
     * Hydration is the point of this route, not an accident of it: the six
     * applications in the comparison all hydrate on their JSON list endpoint, so
     * this route does too. The earlier version called `select()->toArray()`, whose
     * `fetchAllAssoc()` is `PDO::FETCH_ASSOC`, and handed the serializer associative
     * arrays without ever building a model — a measurement of a different amount of
     * work under the same name, which is not a comparison.
     *
     * {@see indexFastAction()} is the unhydrated counterpart, and the only thing
     * separating the two routes is that difference.
     */
    public function indexAction(): Response
    {
        $items = Item::query()->orderBy('id', 'asc')->limit(20)->entities();

        return Response::json(array_map($this->serialize(...), $items));
    }

    /**
     * GET /api/items-fast — the same JSON as {@see indexAction()}, without hydration.
     *
     * The JSON counterpart of `/items-fast`, and a single-variable control: same
     * model, same `source()` resolution, same builder, same SELECT, same serializer.
     * Only the terminal differs — `select()->toArray()` fetches with
     * `PDO::FETCH_ASSOC`, so no entity is instantiated, no identity-map entry is
     * created and no load-time snapshot is taken.
     *
     * It also preserves what this route measured before the pair existed: from the
     * commit the published `matrix-jit-5r` grid was measured at, `/api/items` ran
     * exactly this call. Those rows are therefore published under the name of this
     * route, which is what keeps the number and the work it describes together.
     *
     * Verified byte-identical JSON against {@see indexAction()}.
     *
     * `toArray()` is handed to `Response::json()` directly rather than mapped
     * through {@see serialize()}: the rows are associative arrays, not entities,
     * and `PDO::FETCH_ASSOC` already yields exactly the three columns the
     * serializer emits, in the same order. Mapping them would be a no-op that
     * costs a `array_map` and a closure call per row — and it was a fatal
     * `TypeError`, because `serialize()` declares an `Item` parameter and an
     * unhydrated row is an array.
     */
    public function indexFastAction(): Response
    {
        $items = Item::query()->orderBy('id', 'asc')->limit(20)->select();

        return Response::json($items->toArray());
    }

    /**
     * GET /api/items/{id} — fetch a single item as a JSON object.
     */
    public function showAction(int $id): Response
    {
        $item = Item::find($id);
        if ($item === null) {
            return Response::json(['error' => 'Not Found'], 404);
        }
        return Response::json($this->serialize($item));
    }

    /**
     * POST /api/items — create an item and return its id as JSON.
     */
    public function createAction(): Response
    {
        $item = Item::upsert([
            'id'         => 999998,
            'title'      => 'API Item ' . date('Y-m-d H:i:s'),
            'created_at' => date('Y-m-d H:i:s'),
        ]);

        return Response::json(['id' => $item->id]);
    }

    /**
     * Serialize a model to a plain array for JSON output.
     *
     * The Item model exposes public properties (id, title, created_at);
     * we read them directly to avoid coupling the API to any internal
     * attribute storage.
     */
    private function serialize(Item $item): array
    {
        return [
            'id'         => $item->id,
            'title'      => $item->title,
            'created_at' => $item->created_at,
        ];
    }
}