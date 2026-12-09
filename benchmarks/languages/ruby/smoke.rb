"""The Ruby arm's real logic, without a server or a supervisor.

Drives the same frozen Roda app through a real Rack `call` and asserts what the harness gates
on: the status, that the body is byte-identical to `text.txt`, and the content type. It is the
Ruby counterpart of `php/smoke.php` and `python/smoke.py`, and it runs anywhere Ruby does —
including Windows (`C:\Ruby40-x64`), where `attach.rb` cannot start because `Process.fork` does
not exist.

    ruby benchmarks/languages/ruby/smoke.rb

Exits non-zero with the failing assertions, so it is usable as a gate.
"""

# frozen_string_literal: true

require 'digest'
require 'stringio'

require_relative 'app'

TEXT_FILE = File.expand_path('../text.txt', __dir__)

# One request through the Rack interface, returning [status, headers, body].
def call(path, method)
  env = {
    'REQUEST_METHOD' => method,
    'PATH_INFO' => path,
    'QUERY_STRING' => '',
    'SERVER_NAME' => 'bench.local',
    'SERVER_PORT' => '80',
    'SERVER_PROTOCOL' => 'HTTP/1.1',
    'rack.url_scheme' => 'http',
    'rack.input' => StringIO.new(+''),
    'rack.errors' => $stderr,
    'rack.multithread' => false,
    'rack.multiprocess' => true,
    'rack.run_once' => false
  }

  status, headers, body = App.app.call(env)
  collected = +''
  body.each { |chunk| collected << chunk.to_s }
  body.close if body.respond_to?(:close)

  [status.to_i, headers, collected]
end

want = File.binread(TEXT_FILE)
failures = []

status, headers, body = call('/text', 'GET')

failures << "GET /text -> #{status}, expected 200" unless status == 200

if body != want
  failures << "body is not text.txt (got #{body.bytesize} bytes " \
              "sha256 #{Digest::SHA256.hexdigest(body)[0, 16]}, want #{want.bytesize} bytes " \
              "sha256 #{Digest::SHA256.hexdigest(want)[0, 16]})"
end

content_type = headers.find { |name, _| name.to_s.casecmp('content-type').zero? }&.last
unless content_type == 'text/plain; charset=utf-8'
  failures << "content-type is #{content_type.inspect}, expected 'text/plain; charset=utf-8'"
end

# The negative case, because "the route answers /text" and "the app routes" are different
# claims: an app that answered text.txt for every path would pass the checks above.
miss_status, = call('/no-such-page', 'GET')
failures << "GET /no-such-page -> #{miss_status}, expected 404" unless miss_status == 404

unless failures.empty?
  warn 'SMOKE FAILED'
  failures.each { |failure| warn "  - #{failure}" }
  exit 1
end

puts "SMOKE OK: GET /text -> 200, #{body.bytesize} bytes, " \
     "sha256 #{Digest::SHA256.hexdigest(body)[0, 16]}"
puts '           GET /no-such-page -> 404'
