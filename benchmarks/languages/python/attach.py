"""The attach arm — volucer `attach`: boot once, then accept-and-fork.

The server starts no Python in this mode. It dials the relay this process listens on, once per
pool slot, and each accepted connection is served by a child forked from the interpreter the
master had already loaded. The imported modules, the compiled route tree and the payload
therefore exist **once** for the whole pool rather than once per worker — that is the property
`attach` exists for.

    python attach.py                              # relay from VOLUCER_RELAY_SOCKET
    python attach.py unix:/run/relay.sock          # explicit

**Order matters.** `app` is imported and both handlers are built before `supervisor.serve()`,
so the fork happens after the boot and every child inherits it. Nothing that holds an open
connection may be built here: each child would inherit the handle and they would take turns
reading from it. This page opens none.

**Unix only.** `os.fork()` does not exist on Windows, and the supervisor refuses there rather
than silently degrading to one process. That is why this arm runs in WSL2 and on the bench VM,
never on the Windows host the repository is edited on.
"""

from __future__ import annotations

import sys

from volucer_worker import supervisor, wsgi

from app import app

# The relay is the one fact both sides have to know. `None` means "read the environment", which
# is the form a deployment uses; the harness passes it explicitly anyway, because a benchmark's
# arms must be told apart by their own configuration and not by a variable in the operator's
# shell.
relay = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] else None

if __name__ == "__main__":
    # `wsgi.call(app)` is the whole adapter: a Falcon app is a WSGI callable, so it needs no
    # framework-specific bridge. The same call is what `Worker.connect().run()` would take — the
    # only difference between the two models is who owns the process and the socket.
    supervisor.serve(relay, wsgi.call(app))
