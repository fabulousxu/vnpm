'use strict'

// Use only the HTTP response fixtures from npm's mock-registry. Exercise
// the pinned signer's real input handling and ephemeral signing, with no
// external connection, account, trusted certificate or log entry.
const assert = require('node:assert/strict')
const { verify } = require('node:crypto')
const { readFileSync, writeFileSync } = require('node:fs')
const { createRequire } = require('node:module')
const { join } = require('node:path')
const { compileFunction } = require('node:vm')

function fixtures (source) {
  const replies = {}
  const globals = {}
  const imports = {
    '@npmcli/mock-globals': (_t, values) => Object.assign(globals, values['process.env']),
    nock: origin => {
      const route = {
        get (path) {
          this.path = path
          return this
        },
        post (path) {
          this.path = path
          return this
        },
        query (values) {
          assert.deepEqual(values, { audience: 'sigstore' })
          return this
        },
        matchHeader (name, value) {
          const headers = { authorization: 'Bearer fixture-request', accept: 'application/json' }
          assert.equal(value, headers[name])
          return this
        },
        reply (status, body) {
          const url = origin + this.path
          assert(!Object.hasOwn(replies, url))
          replies[url] = { status, body }
        },
      }
      return route
    },
  }
  const mod = {}
  const load = name => {
    assert(Object.hasOwn(imports, name))
    return imports[name]
  }
  compileFunction(readFileSync(source, 'utf8'), ['module', 'require'])(mod, load)
  const url = 'http://127.0.0.1/identity'
  mod.exports.mockProvenance({}, {
    oidcURL: url, requestToken: 'fixture-request',
    workflowPath: '.github/workflows/publish.yml', repository: 'github/foo',
    serverUrl: 'https://github.com', ref: 'refs/tags/pkg@1.0.0', sha: 'deadbeef',
    runID: '123456', runAttempt: '1', runnerEnv: 'github-hosted',
  })
  const identity = replies[url].body.value
  assert.equal(identity, mod.exports.sigstoreIdToken())
  delete replies[url]
  assert.deepEqual(Object.keys(replies), [
    'https://fulcio.sigstore.dev/api/v2/signingCert',
    'https://rekor.sigstore.dev/api/v1/log/entries',
  ])
  return { replies, identity, globals }
}

function transport (runtime, receipt, fixture) {
  const { replies, identity } = fixture
  const req = createRequire(join(runtime, 'package.json'))
  const sign = createRequire(req.resolve('@sigstore/sign'))
  const key = sign.resolve('make-fetch-happen')
  const original = sign('make-fetch-happen')
  let publicKey
  let completed = false
  const calls = []
  // Only the external service responses are local fixtures. The identity
  // lookup and registry traffic must still go to the private loopback port.
  require.cache[key].exports = new Proxy(original, {
    apply (target, self, args) {
      const [url, options] = args
      if (!Object.hasOwn(replies, url)) {
        const endpoint = new URL(url)
        assert.equal(endpoint.hostname, '127.0.0.1')
        return Reflect.apply(target, self, args)
      }
      assert.equal(options.method, 'POST')
      assert(!completed)
      const { body, status } = replies[url]
      const request = JSON.parse(options.body)
      calls.push(url)
      if (!publicKey) {
        assert.equal(status, 200)
        assert.deepEqual(request.credentials, { oidcIdentityToken: identity })
        const { publicKey: key, proofOfPossession } = request.publicKeyRequest
        assert.equal(key.algorithm, 'ECDSA')
        publicKey = key.content
        const { email } = JSON.parse(Buffer.from(identity.split('.')[1], 'base64'))
        assert(verify('sha256', Buffer.from(email), publicKey, Buffer.from(proofOfPossession, 'base64')))
      } else {
        assert.equal(status, 201)
        assert.equal(request.kind, 'dsse')
        assert.equal(request.apiVersion, '0.0.1')
        const { envelope, verifiers } = request.spec.proposedContent
        const leaf = replies[calls[0]].body.signedCertificateEmbeddedSct.chain.certificates[0]
        assert.deepEqual(verifiers, [Buffer.from(leaf).toString('base64')])
        const { payload, payloadType, signatures } = JSON.parse(envelope)
        assert.equal(payloadType, 'application/vnd.in-toto+json')
        assert.equal(signatures.length, 1)
        const bytes = Buffer.from(payload, 'base64')
        const prefix = 'DSSEv1 ' + Buffer.byteLength(payloadType) + ' ' + payloadType + ' ' + bytes.length + ' '
        const data = Buffer.concat([Buffer.from(prefix), bytes])
        assert(verify('sha256', data, publicKey, Buffer.from(signatures[0].sig, 'base64')))
        assert.deepEqual(calls, Object.keys(replies))
        writeFileSync(receipt, JSON.stringify({ calls, envelope, publicKey }), { flag: 'wx', mode: 0o600 })
        completed = true
      }
      return Promise.resolve(new Response(JSON.stringify(body), { status }))
    },
  })
}

module.exports = { fixtures, transport }
