"""The Python arm's real logic, without a server or a supervisor.

Drives the same `falcon.App` through a real WSGI call and asserts what the harness gates on:
the status, that the body is byte-identical to `text.txt`, and the content type. It is the
Python counterpart of `php/smoke.php` and the check that runs anywhere — including Windows,
where `attach.py` cannot start because there is no `os.fork()`.

    python benchmarks/languages/python/smoke.py

Exits non-zero with the failing assertion on the first mismatch, so it is usable as a gate.
"""

from __future__ import annotations

import hashlib
import io
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from app import app  # noqa: E402 - the path has to be set first

TEXT_FILE = HERE.parent / "text.txt"


def call(path: str, method: str):
    """One request through the WSGI interface, returning (status, headers, body)."""
    captured: dict = {}

    def start_response(status: str, headers: list[tuple[str, str]]):
        captured["status"] = int(status.split(" ", 1)[0])
        captured["headers"] = dict(headers)

    environ = {
        "REQUEST_METHOD": method,
        "PATH_INFO": path,
        "QUERY_STRING": "",
        "SERVER_NAME": "bench.local",
        "SERVER_PORT": "80",
        "SERVER_PROTOCOL": "HTTP/1.1",
        "wsgi.version": (1, 0),
        "wsgi.url_scheme": "http",
        "wsgi.input": io.BytesIO(b""),
        "wsgi.errors": sys.stderr,
        "wsgi.multithread": False,
        "wsgi.multiprocess": True,
        "wsgi.run_once": False,
    }

    body = b"".join(app(environ, start_response))
    return captured["status"], captured["headers"], body


def main() -> int:
    want = TEXT_FILE.read_bytes()
    failures: list[str] = []

    status, headers, body = call("/text", "GET")

    if status != 200:
        failures.append(f"GET /text -> {status}, expected 200")

    if body != want:
        failures.append(
            "body is not text.txt "
            f"(got {len(body)} bytes sha256 {hashlib.sha256(body).hexdigest()[:16]}, "
            f"want {len(want)} bytes sha256 {hashlib.sha256(want).hexdigest()[:16]})"
        )

    content_type = headers.get("content-type") or headers.get("Content-Type")
    if content_type != "text/plain; charset=utf-8":
        failures.append(
            f"content-type is {content_type!r}, expected 'text/plain; charset=utf-8'"
        )

    # The negative case, because "the route answers /text" and "the app routes" are different
    # claims: an app that answered text.txt for every path would pass the checks above.
    miss_status, _, _ = call("/no-such-page", "GET")
    if miss_status != 404:
        failures.append(f"GET /no-such-page -> {miss_status}, expected 404")

    if failures:
        print("SMOKE FAILED", file=sys.stderr)
        for failure in failures:
            print(f"  - {failure}", file=sys.stderr)
        return 1

    print(
        f"SMOKE OK: GET /text -> 200, {len(body)} bytes, "
        f"sha256 {hashlib.sha256(body).hexdigest()[:16]}"
    )
    print("           GET /no-such-page -> 404")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
