'use strict'

const assert = require('node:assert/strict')
const { mkdir, lstat, readdir, rename, symlink, writeFile, readFile, chmod } = require('node:fs/promises')
const { resolve, join } = require('node:path')
const { homedir } = require('node:os')
const { send } = require('../../workspaces/binary.cjs')
const { workspace, settings } = require('../../workspaces/pack-git-prepare.cjs')

const main = async () => {
  const [ref, path] = process.argv.slice(2)
  const cache = resolve('cache')
  const tmp = join(cache, 'tmp')
  await mkdir(tmp, { recursive: true })
  const trusted = { allowScripts: { [ref]: true }, offline: true }
  const packet = (opts, cwd) => {
    const policy = { preparation: settings(opts, '') }
    const args = [[process.cwd(), homedir(), ref, policy, false], cache, '', {}]
    return send('pack.gitStore', args, undefined, cwd)
  }
  const denied = { code: 'EPACKUNSAFE' }
  for (const opts of [
    Object.create(trusted), { allowScripts: Object.create(trusted.allowScripts) },
    { allowScripts: { [ref]: { toJSON: () => true } } },
    Object.create({ dangerouslyAllowAllScripts: true }),
    { dangerouslyAllowAllScripts: true, ignoreScripts: 'false' },
  ]) {
    const { metadata, body } = await packet(opts, process.cwd())
    assert.deepEqual(metadata, [])
    assert.ok(body.length > 0)
  }
  await assert.rejects(packet(trusted, process.cwd()), denied)
  await workspace(cache, async ({ dir }) => {
    await chmod(dir, 0o755)
    await assert.rejects(packet(trusted, dir), denied)
    await chmod(dir, 0o700)
    await writeFile(join(dir, 'sentinel'), 'original')
    await assert.rejects(packet(trusted, dir), denied)
    assert.deepEqual(await readdir(dir), ['sentinel'])
    assert.equal(await readFile(join(dir, 'sentinel'), 'utf8'), 'original')
  })
  const stage = await workspace(cache, async ({ dir }) => {
    const { metadata, body } = await packet(trusted, dir)
    assert.equal(body.length, 0)
    assert.equal(metadata.resolved, ref)
    assert.equal(metadata.history, ref)
    assert.ok(metadata.args.includes('--offline=true'))
    assert.deepEqual(await readdir(dir), ['package.json'])
    assert.deepEqual(await readFile(join(dir, 'package.json')), await readFile(join(path, 'package.json')))
    return dir
  })
  await assert.rejects(lstat(stage), { code: 'ENOENT' })
  const outside = resolve('outside')
  await mkdir(outside)
  await writeFile(join(outside, 'sentinel'), 'untouched')
  await symlink(cache, 'indirect')
  await assert.rejects(workspace(resolve('indirect'), async () => assert.fail()), denied)
  // Neither a replacement link nor a replacement regular directory
  // may be visited by recursive cleanup.
  for (const kind of ['link', 'directory']) {
    let temp
    await assert.rejects(workspace(cache, async ({ dir }) => {
      temp = dir
      await rename(dir, resolve('moved-' + kind))
      if (kind === 'link') {
        await symlink(outside, dir)
      } else {
        await mkdir(dir)
        await writeFile(join(dir, 'sentinel'), 'untouched')
      }
    }), denied)
    assert.equal((await lstat(temp)).isSymbolicLink(), kind === 'link')
    assert.equal(await readFile(join(temp, 'sentinel'), 'utf8'), 'untouched')
  }
  assert.equal(await readFile(join(outside, 'sentinel'), 'utf8'), 'untouched')
  await assert.rejects(lstat(join(homedir(), 'actions')), { code: 'ENOENT' })
  console.log('5 passive frames, 1 authorized stage, 6 path refusals')
}

main().catch(e => { console.error(e); process.exitCode = 1 })
