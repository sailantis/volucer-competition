# frozen_string_literal: true

# The benchmark's one route, as a frozen Roda app.
#
# `GET /text` answers the exact bytes of `benchmarks/languages/text.txt` as
# `text/plain; charset=utf-8`. Every other language's arm answers the same bytes from the same
# file, so a difference between two arms is never the response.
#
# **Why Roda.** It is the fastest Rack router: the route block is compiled into a method on the
# app class at class-definition time, so a request is a method call and a hash lookup rather
# than a linear match. It is also an ordinary Rack app, which is what lets the *same* app object
# be served both by `attach.rb` through `Volucer::Rack.handler` and by an HTTP server through
# `config.ru`.
#
# The payload is read once, at load, not per request: a `File.binread` on the request path would
# be a cost the PHP and Python arms do not pay, and avoiding exactly that kind of second
# variable is this benchmark's whole point.

require 'roda'

#: The payload, loaded at load time so no request pays for it. `attach.rb` requires this file
#: before calling `Volucer::Supervisor.serve`, so the read happens once in the master and the
#: forked children inherit the string.
TEXT = File.binread(File.expand_path('../text.txt', __dir__)).freeze

#: The content type every arm sends, written explicitly so the bytes on the wire are identical
#: across the four frameworks.
CONTENT_TYPE = 'text/plain; charset=utf-8'

#: `freeze` on the route class is what makes Roda's compiled dispatch safe to share across a
#: forked pool: every child inherits the same immutable route tree, and nothing can add a route
#: afterwards. It is the Ruby equivalent of the PHP arm never touching `router()` after boot.
#: `freeze` is applied by whichever entry point loads this file, because freezing in the class
#: body would run before the route block is compiled.
class App < Roda
  route do |r|
    # Only one path is a route. A fallthrough answers Roda's 404, which is a different claim
    # from "the app answers /text" and is what the smoke tests assert.
    r.is 'text' do
      r.get do
        response['Content-Type'] = CONTENT_TYPE
        TEXT
      end
    end
  end
end