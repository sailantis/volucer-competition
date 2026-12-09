#!/usr/bin/env node
'use strict'

/**
 * The Node arm's real logic, without the cluster.
 *
 * Drives the *same* Fastify application `server.js` serves through `fastify.inject()` — Fastify's
 * own in-process request, so no socket, no port and nothing to tear down — and asserts what the
 * harness gates on: the status, that the body is byte-identical to `text.txt`, and the content
 * type.
 *
 *     node benchmarks/languages/node/smoke.js
 *
 * Exits non-zero with the failing assertions, so it is usable as a gate. It is the Node
 * counterpart of `php/smoke.php`, `python/smoke.py` and `ruby/smoke.rb`, and it imports
 * `server.js`'s `build()` rather than re-implementing the route: a check against a second copy
 * would pass while the arm served something else.
 */

const path = require('node:path')
const fs = require('node:fs')
const crypto = require('node:crypto')

const { build, TEXT, CONTENT_TYPE } = require('./server')

const TEXT_FILE = path.join(__dirname, '..', 'text.txt')
const sha = (buf) => crypto.createHash('sha256').update(buf).digest('hex').slice(0, 16)

async function main () {
  const want = fs.readFileSync(TEXT_FILE)
  const failures = []

  // The arm and the payload file must agree before a request is made, or the request below is
  // checking one of them against itself.
  if (!TEXT.equals(want)) {
    failures.push('server.js TEXT does not match text.txt — the payload is stale')
  }

  const app = build()
  const res = await app.inject({ method: 'GET', url: '/text' })

  if (res.statusCode !== 200) {
    failures.push(`GET /text -> ${res.statusCode}, expected 200`)
  }

  const body = res.rawPayload
  if (!body.equals(want)) {
    failures.push(
      `body is not text.txt (got ${body.length} bytes sha256 ${sha(body)}, ` +
        `want ${want.length} bytes sha256 ${sha(want)})`
    )
  }

  const contentType = res.headers['content-type']
  if (contentType !== CONTENT_TYPE) {
    failures.push(`content-type is ${JSON.stringify(contentType)}, expected ${JSON.stringify(CONTENT_TYPE)}`)
  }

  // The negative case, because "the route answers /text" and "the app routes" are different
  // claims: an app that answered text.txt for every path would pass the checks above.
  const miss = await app.inject({ method: 'GET', url: '/no-such-page' })
  if (miss.statusCode !== 404) {
    failures.push(`GET /no-such-page -> ${miss.statusCode}, expected 404`)
  }

  await app.close()

  if (failures.length) {
    console.error('SMOKE FAILED')
    for (const failure of failures) console.error(`  - ${failure}`)
    process.exit(1)
  }

  console.log(`SMOKE OK: GET /text -> 200, ${body.length} bytes, sha256 ${sha(body)}`)
  console.log('           GET /no-such-page -> 404')
}

main().catch((err) => {
  console.error(`SMOKE FAILED: ${err.stack || err.message}`)
  process.exit(1)
})
