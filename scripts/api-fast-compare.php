<?php

declare(strict_types=1);

/*
 * What does hydration cost on /api/items, and is the pair worth two routes?
 *
 * The controller reads
 *
 *     Item::query()->orderBy('id','asc')->limit(20)->entities()
 *
 * so it hydrates: every row becomes an `Item` through the identity map, with a
 * load-time snapshot. `/api/items-fast` is the same request one terminal further
 * down, `select()->toArray()`, which is `ResultSet::fetchAllAssoc()` —
 * `PDO::FETCH_ASSOC`, no instantiation, no snapshot.
 *
 * This measures the difference, and checks that the two routes differ in nothing
 * else: same model resolution, same SELECT, same serializer, byte-identical JSON.
 * A control that also changed the work would not be a control.
 *
 * Usage: php scripts/api-fast-compare.php [iterations]
 */

require __DIR__ . '/../vendor/autoload.php';
require __DIR__ . '/../BenchApp.php';

use App\Azera\Models\Item;
use Azera\AppContext;
use Azera\Db\Query;

$n = (int) ($argv[1] ?? 20000);

$app = new BenchApp(__DIR__ . '/../data/bench.sqlite');
$app->bootstrap();

function t(string $label, int $n, callable $fn): float
{
    for ($i = 0; $i < 300; $i++) {
        $fn();
        AppContext::instance()->clearRequestScope();
    }
    $t0 = hrtime(true);
    for ($i = 0; $i < $n; $i++) {
        $fn();
        AppContext::instance()->clearRequestScope();
    }
    $us = (hrtime(true) - $t0) / 1000 / $n;
    printf("%-58s %8.2f us\n", $label, $us);
    return $us;
}

echo "=== the two published routes, and what is left to remove ===\n";
$a = t('/api/items      model -> entities()       [hydrates]', $n, function () {
    Item::query()->orderBy('id', 'asc')->limit(20)->entities();
});
$b = t('/api/items-fast model -> select()->toArray() [no hydration]', $n, function () {
    Item::query()->orderBy('id', 'asc')->limit(20)->select()->toArray();
});
$c = t('raw -> table->orderBy->limit->select()->toArray()', $n, function () {
    Query::raw()->table('items')->orderBy('id', 'asc')->limit(20)->select()->toArray();
});
$d = t('model -> select()->fetchAllAssoc()  [skip ResultSet]', $n, function () {
    Item::query()->orderBy('id', 'asc')->limit(20)->select()->fetchAllAssoc();
});

printf("\n  hydration (a - b):                  %8.2f us  (%.1f%% of /api/items)\n",
    $a - $b, ($a - $b) / $a * 100);
printf("  model resolution left (b - c):      %8.2f us  (%.1f%%)\n", $b - $c, ($b - $c) / $b * 100);
printf("  ResultSet wrapper (b - d):          %8.2f us  (%.1f%%)\n", $b - $d, ($b - $d) / $b * 100);

echo "\n=== byte identity: the pair may differ only in how rows are fetched ===\n";
$hydrated = json_encode(array_map(
    static fn (Item $i): array => [
        'id' => $i->id, 'title' => $i->title, 'created_at' => $i->created_at,
    ],
    Item::query()->orderBy('id', 'asc')->limit(20)->entities(),
));
AppContext::instance()->clearRequestScope();
$assoc = json_encode(Item::query()->orderBy('id', 'asc')->limit(20)->select()->toArray());
AppContext::instance()->clearRequestScope();
$raw = json_encode(Query::raw()->table('items')->orderBy('id', 'asc')->limit(20)->select()->toArray());
AppContext::instance()->clearRequestScope();

printf("  hydrated     %5d bytes  md5 %s\n", strlen($hydrated), md5($hydrated));
printf("  assoc        %5d bytes  md5 %s   %s\n", strlen($assoc), md5($assoc), $assoc === $hydrated ? 'IDENTICAL' : 'DIFFERS');
printf("  raw          %5d bytes  md5 %s   %s\n", strlen($raw), md5($raw), $raw === $assoc ? 'IDENTICAL' : 'DIFFERS');