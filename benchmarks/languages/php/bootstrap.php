<?php

declare(strict_types=1);

/**
 * The payload, and the classes that use it.
 *
 * `TEXT` is loaded once, here, before any request is served: it is the same file every other
 * language's arm reads, so no arm is measured on bytes another one does not send. Reading it
 * per request would put a `file_get_contents` on the measured path that the Python and Ruby
 * arms do not have, which is exactly the kind of second variable this benchmark exists to
 * avoid.
 *
 * A `define()` rather than a class constant because a constant is compiled, and a file's
 * contents are not available at compile time. The alternative — a static property filled in
 * by a constructor — would move the read from boot to the first request, which is a
 * difference a reader would have to know about to discount.
 */

require __DIR__ . '/../../../vendor/autoload.php';
require __DIR__ . '/Result.php';
require __DIR__ . '/TextController.php';

$text = @file_get_contents(dirname(__DIR__) . '/text.txt');

if ($text === false) {
    fwrite(STDERR, "languages: cannot read " . dirname(__DIR__) . "/text.txt\n");
    exit(1);
}

define('App\Languages\TEXT', $text);
