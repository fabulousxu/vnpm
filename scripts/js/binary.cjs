'use strict'

const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { spawnSync } = require('node:child_process')
const { send, decode, header, capacity } = require('../../workspaces/binary.cjs')
const { binary, maxBuffer } = require('../../workspaces/bridge.cjs')
const { gzipSync } = require('node:zlib')

const digest = (body, algo) => algo + '-' + createHash(algo).update(body).digest('base64')
const error = code => ({ code })
let accepted = 0
let refused = 0
let invalid = 0
const check = async (body, claim, expected) => {
  const packet = await send('archive.verify', claim, body)
  assert.deepStrictEqual(packet.body, body)
  assert.equal(packet.metadata, digest(body, expected))
  ++accepted
}

const envelope = Buffer.from('["vnpm/1","archive.verify",null]')
const raw = (code, ...parts) => {
  const input = Buffer.concat(parts)
  const child = spawnSync(binary, ['--binary'], { input })
  assert.equal(child.signal, null)
  assert.equal(child.status, 0)
  assert.equal(child.stderr.length, 0)
  assert.equal(child.stdout.readUInt32BE(4), 0)
  assert.equal(child.stdout.readUInt32BE() + 8, child.stdout.length)
  assert.throws(() => decode(child.stdout), error(code))
  ++invalid
}

const main = async () => {
  const short = Buffer.from([0, 1, 128, 255, 10, 13, 0])
  for (const length of [0, 1, 7, 255, 256, 4096, 65535, 65536, 65537, 2 ** 20, 2 ** 24 + 1]) {
    const data = Buffer.alloc(length, short)
    await check(data, null, 'sha512')
    for (const algo of ['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512']) {
      const sri = digest(data, algo)
      await check(data, sri, algo)
      await check(data, sri + '?cache', algo)
      await check(data, algo + '-wrong ' + sri, algo)
      if (algo !== 'sha512') {
        await check(data, sri + ' ' + digest(data, 'sha512'), 'sha512')
        await assert.rejects(send('archive.verify', sri + ' sha512-wrong', data), error('EINTEGRITY'))
        refused++
      }
      await assert.rejects(send('archive.verify', digest(Buffer.concat([data, short]), algo), data),
        error('EINTEGRITY'))
      refused++
    }
  }
  for (const claim of ['', 'unknown-xyz', 'sha512-', '123', 'sha384']) {
    await assert.rejects(send('archive.verify', claim, short), error('EINTEGRITY'))
    refused++
  }
  for (const body of [short, Buffer.from('not a tarball'), gzipSync(short), gzipSync(short).subarray(0, -2)]) {
    await assert.rejects(send('archive.manifest', null, body), error('TAR_BAD_ARCHIVE'))
    refused++
  }
  for (let len = 0; len < 8; len++) {
    raw('EAPIPROTOCOL', Buffer.alloc(len))
  }
  for (const [size, length] of [[0, 0], [envelope.length + 1, 0], [envelope.length, 8],
    [envelope.length, 6], [envelope.length - 1, 7], [envelope.length + 1, 6]]) {
    raw('EAPIPROTOCOL', header(size, length), envelope, short)
  }
  raw('EAPIPROTOCOL', header(1, 0), Buffer.from([255]))
  raw('EAPISIZE', Buffer.from('0400000100000000', 'hex'))
  raw('EAPISIZE', Buffer.from('0000000120000001', 'hex'))
  for (const [size, length] of [[0, 0], [1, 255], [65536, 65537], [maxBuffer, capacity]]) {
    const bytes = header(size, length)
    assert.equal(bytes.readUInt32BE(), size)
    assert.equal(bytes.readUInt32BE(4), length)
  }
  const path = require('node:path')
  const fs = require('node:fs')
  const pacote = require(path.resolve(process.argv[2], 'node_modules/pacote'))
  let manifests = 0
  for (const suffix of ['tar', 'tgz']) {
    for (let i = 0; i < 3; ++i) {
      const file = path.resolve(i + '.' + suffix)
      const expected = await pacote.manifest('file:' + file, { ignoreScripts: true, offline: true })
      const reply = await send('archive.manifest', null, fs.readFileSync(file))
      assert.equal(reply.body.length, 0)
      for (const key of ['_id', 'name', 'version', 'bin', 'custom']) {
        assert.deepStrictEqual(reply.metadata[key], expected[key])
      }
      manifests++
    }
  }
  console.log(JSON.stringify({ accepted, refused, invalid, manifests }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
