# frozen_string_literal: true

# The attach arm — volucer `attach`: boot once, then accept-and-fork.
#
# The server starts no Ruby in this mode. It dials the relay this process listens on, once per
# pool slot, and each accepted connection is served by a child forked from the interpreter the
# master had already loaded. The required files, the compiled Roda route tree and the payload
# therefore exist **once** for the whole pool rather than once per worker — that is the property
# `attach` exists for.
#
#     bundle exec ruby attach.rb                              # relay from VOLUCER_RELAY_SOCKET
#     bundle exec ruby attach.rb unix:/run/relay.sock          # explicit
#
# **Order matters.** `App` is required and frozen before `Volucer::Supervisor.serve`, so the
# fork happens after the boot and every child inherits it. Nothing that holds an open
# connection may be built here: each child would inherit the handle and they would take turns
# reading from it. This page opens none.
#
# **Unix only.** `Process.fork` does not exist on Windows (and JRuby disables it), and the
# supervisor raises there rather than silently degrading to one process. That is why this arm
# runs in WSL2 and on the bench VM, never on the Windows host the repository is edited on.

require 'volucer'

require_relative 'app'

# Roda compiles the route block when the class is defined, and `freeze` then makes the tree
# immutable — which is what a forked pool needs, and what Roda's own deployment guidance
# recommends. Doing it here rather than in `app.rb` keeps `config.ru` free to make the same
# choice for the upstream model.
App.freeze

relay = ARGV[0]
relay = nil if relay.nil? || relay.empty?

# `Volucer::Rack.handler(App)` is the whole adapter: a frozen Roda app is an ordinary Rack app,
# so it needs no framework-specific bridge. The same object is what `config.ru` serves over HTTP
# — the only difference between the two models is who owns the process and the socket.
Volucer::Supervisor.serve(relay, Volucer::Rack.handler(App))
