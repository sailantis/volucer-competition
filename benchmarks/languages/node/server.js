#!/usr/bin/env node
'use strict'

/**
 * The Node.js arm — volucer `upstream` only.
 *
 * There is no Node worker SDK, so this language has no `attach` half and the 3×2 matrix has a
 * hole where that arm would be. The README says so rather than drawing an empty bar.
 *
 *     GET /text  ->  200, text/plain; charset=utf-8, the bytes of ../text.txt
 *
 * The same Fastify application the repository already uses for its Node arm, reduced to the one
 * route this benchmark measures. Three things are deliberate:
 *
 *   `--cluster reuseport`
 *       N independent processes each binding the same port with `SO_REUSEPORT`, so the kernel
 *       places each connection. No master exists and nothing is forwarded, so the data path is
 *       exactly one process — which is what makes this comparable with the forked `attach` arms
 *       and with Puma's shared listener, rather than with an arbiter.
 *
 *   `host: 127.0.0.1`
 *       Listening on `0.0.0.0` adds an interface lookup the other arms do not pay.
 *
 *   `keepAliveTimeout`
 *       Raised explicitly, so no row is decided by a connection closing mid-run.
 *
 * It prints one readiness line on stdout once every worker is listening, which is what the
 * harness waits for rather than guessing with a sleep.
 */

const cluster = require('node:cluster')
const fs = require('node:fs')
const http = require('node:http')
const path = require('node:path')

const argv = process.argv.slice(2)
const opt = (name, fallback) => {
  const i = argv.indexOf(`--${name}`)
  return i === -1 ? fallback : argv[i + 1]
}

const PORT = Number(opt('port', 19000))
const HOST = opt('host', '127.0.0.1')
// Held at parity with every other arm's process count: a comparison between 12 PHP processes
// and 4 Node ones would be a comparison of core usage.
const WORKERS = Number(opt('workers', 1))
// 'none' (single process), 'cluster' (master accepts and distributes), 'reuseport' (the kernel
// places each connection, no master in the data path).
const MODE = opt('cluster', 'none')

if (MODE !== 'none' && MODE !== 'cluster' && MODE !== 'reuseport') {
  console.error(`unknown --cluster value ${JSON.stringify(MODE)}; use none, cluster or reuseport`)
  process.exit(2)
}

/**
 * The payload, read once per process at startup.
 *
 * A `fs.readFileSync` inside the handler would be a cost the PHP, Python and Ruby arms do not
 * pay, and avoiding exactly that kind of second variable is this benchmark's whole point. Kept
 * as a Buffer so nothing re-encodes it: the bytes on the wire are `text.txt`'s bytes.
 */
const TEXT = fs.readFileSync(path.join(__dirname, '..', 'text.txt'))

/** The content type every arm sends, written explicitly so the bytes are identical. */
const CONTENT_TYPE = 'text/plain; charset=utf-8'

/**
 * One Fastify instance with the one route.
 *
 * No response schema: the body is a pre-serialised Buffer, so Fastify's serialiser has nothing
 * to compile and the arm measures the request path rather than a schema compile it would only
 * pay once. The other three arms send a constant string through their framework; so does this.
 *
 * Exported so `smoke.js` can drive the *same* builder through `fastify.inject()` rather than a
 * second copy of the route: a smoke test against a re-implementation would pass while the arm
 * served something else.
 */
function build () {
  // Required lazily so the `require` cost lands in the boot, which is what every other arm's
  // framework load is, and not in the first request.
  const fastify = require('fastify')({
    keepAliveTimeout: 72_000,
    // No per-request logging: no other arm writes a log line per request, and a logger in the
    // hot path would be a cost one arm pays and the others do not.
    logger: { level: 'warn', disableRequestLogging: true },
    // Fastify's own body parsing is irrelevant to a GET with no query, and leaving it on would
    // be a plugin in the path that the other frameworks do not have.
    bodyLimit: 1024,
  })

  fastify.get('/text', function (_req, reply) {
    reply
      .header('Content-Type', CONTENT_TYPE)
      // `send` with a Buffer and an explicit type is the one combination where Fastify neither
      // re-serialises the body nor recomputes a content type.
      .send(TEXT)
  })

  return fastify
}

module.exports = { build, TEXT, CONTENT_TYPE }

async function start (fastify) {
  const listenOptions = { port: PORT, host: HOST }
  if (MODE === 'reuseport') {
    // Node >= 23. It throws ENOTSUP on a kernel without SO_REUSEPORT, which is reported rather
    // than swallowed — a silent fallback would make this a `none` arm with a `reuseport` label.
    listenOptions.reusePort = true
  }

  await fastify.listen(listenOptions)
}

/** One process: build the app, listen, and stay up. */
function serveOne () {
  const fastify = build()

  return start(fastify)
    .then(() => {
      // One line per process, so the harness can count the pool it actually got instead of
      // trusting the number it asked for.
      console.log(`languages/node: pid ${process.pid} listening on http://${HOST}:${PORT} (${MODE})`)
    })
    .catch((err) => {
      console.error(`languages/node: listen failed on ${HOST}:${PORT}: ${err.message}`)
      process.exit(1)
    })
}

let shuttingDown = false

/**
 * `reuseport` uses `cluster` only as a process manager: `setupPrimary({ exec: __filename })`
 * re-runs this same file with `LANGUAGES_SERVE=1`, which is Node's own way of saying "this is
 * a worker" without a third source of truth about the process role.
 */
function startReusePort () {
  cluster.setupPrimary({ exec: __filename })

  for (let i = 0; i < WORKERS; i++) {
    cluster.fork({ LANGUAGES_SERVE: '1' })
  }

  cluster.on('exit', (worker, code, signal) => {
    console.error(`languages/node: worker ${worker.process.pid} exited (${signal || code})`)
    // The harness stops the pool with a signal to the process group, so an exit after that is
    // expected. Anything else is replaced rather than left to quietly shrink the pool mid-run.
    if (!shuttingDown) {
      cluster.fork({ LANGUAGES_SERVE: '1' })
    }
  })

  console.log(`languages/node: ${WORKERS} reuseport workers started on http://${HOST}:${PORT}`)
}

const IS_REUSEPORT_WORKER = MODE === 'reuseport' && process.env.LANGUAGES_SERVE === '1'

/**
 * Start the process in the role its mode and environment give it.
 *
 * Split out and guarded by `require.main === module` so `smoke.js` can require this file for
 * `build()` without accidentally starting a listener on the benchmark's port.
 */
function main () {
  if (MODE === 'cluster' && cluster.isPrimary) {
    // Node's default scheduling policy hands each accepted connection to a worker round-robin,
    // so this master IS in the data path — the shape gunicorn's arbiter has and the reason the
    // sweep's table records which servers put a master there.
    for (let i = 0; i < WORKERS; i++) {
      cluster.fork()
    }

    cluster.on('exit', (worker, code, signal) => {
      console.error(`languages/node: worker ${worker.process.pid} exited (${signal || code})`)
      if (!shuttingDown) {
        cluster.fork()
      }
    })

    console.log(`languages/node: ${WORKERS} cluster workers listening on http://${HOST}:${PORT}`)
  } else if (MODE === 'reuseport' && !IS_REUSEPORT_WORKER) {
    startReusePort()
  } else {
    // A `reuseport` worker, a `cluster` worker, or the single-process mode. All three are one
    // Fastify instance on one socket; only the ownership of the port differs.
    serveOne()
  }
}

/**
 * Stop cleanly.
 *
 * `SO_REUSEPORT` sockets are independent, so a signal to the group closes every one of them;
 * the harness sends `SIGTERM` to the process group for that reason. A cluster master also has
 * to stop the forked workers it owns.
 */
function shutdown (signal) {
  if (shuttingDown) return
  shuttingDown = true

  for (const worker of Object.values(cluster.workers || {})) {
    if (worker) worker.kill(signal)
  }

  process.exit(0)
}

process.on('SIGTERM', () => shutdown('SIGTERM'))
process.on('SIGINT', () => shutdown('SIGINT'))

// Only act when run as a program. `smoke.js` requires this file for `build()` and must not get
// a listener on the benchmark's port as a side effect.
if (require.main === module) {
  main()
}
