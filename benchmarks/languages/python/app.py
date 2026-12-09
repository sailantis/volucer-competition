"""The benchmark's one route, as a Falcon app.

`GET /text` answers the exact bytes of `benchmarks/languages/text.txt` as
`text/plain; charset=utf-8`. Every other language's arm answers the same bytes from the same
file, so a difference between two arms is never the response.

**Why Falcon.** The worker SDK is WSGI-only — `volucer_worker/wsgi.py` states that ASGI is not
a small extension — so an ASGI framework (FastAPI, Starlette) could not have an `attach` arm at
all. Of the frameworks that are a plain WSGI callable, Falcon is the fastest with a real
router, and being a WSGI callable is what lets the *same* `app` object be served both by
`attach.py` through `wsgi.call(app)` and by an HTTP server through `config.wsgi`.

The body is read once at import, not per request: a `Path.read_bytes()` on the request path
would be a cost the PHP and Ruby arms do not pay, and this benchmark exists to avoid exactly
that kind of second variable.
"""

from __future__ import annotations

from pathlib import Path

from falcon import App, Request, Response

#: The payload, loaded at import so no request pays for it. `attach.py` imports this module
#: before calling `supervisor.serve()`, so the read happens once in the master and the forked
#: children inherit the bytes.
TEXT: bytes = (Path(__file__).resolve().parent.parent / "text.txt").read_bytes()

#: The content type every arm sends. Set explicitly rather than left to Falcon's default so
#: the bytes on the wire are identical across the four frameworks.
CONTENT_TYPE = "text/plain; charset=utf-8"


class TextResource:
    """The whole application: one route, one constant body."""

    def on_get(self, req: Request, resp: Response) -> None:  # noqa: ARG002 - Falcon's signature
        # `resp.data` rather than `resp.text`: raw bytes with the content type set explicitly is
        # the one combination where no media handler can re-encode the payload or append a
        # charset of its own choosing. The other three arms send the same bytes and the same
        # header, so the response is not the difference being measured.
        resp.content_type = CONTENT_TYPE
        resp.data = TEXT


#: The module-level app, which is both the WSGI callable (`app(environ, start_response)`) and
#: the object a server resolves by `module:app`. One object, two models — nothing here knows
#: which one is running it.
app = App()
app.add_route("/text", TextResource())

# A route that is *not* `/text`, so "the app routes" is a different claim from "the app answers
# `/text`". Falcon answers a 404 with its own body, which the harness never measures.
