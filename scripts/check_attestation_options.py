"""Offline option and attachment boundaries from test/lib/commands/publish.js."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_publish_provenance import GITLAB, PUBLIC
from reference import ROOT, isolated_env
from test_ports import guard


PACKAGE = {"name": "@npmcli/libnpmpublish-test", "version": "1.0.0"}
TARBALL = "npmcli-libnpmpublish-test-1.0.0.tgz"


def cases(cwd):
    source = str(cwd / "valid-bundle.json")
    explicit = "--provenance-file=" + source
    manifest = {"publishConfig": {"provenance-file": source}}
    auto = {"name": "workspace-auto-provenance", "version": "1.0.0"}
    manual = auto | manifest | {"name": "workspace-file-provenance"}

    def sample(env=PUBLIC, args=(), packages=(PACKAGE,), visibility=True, attachments=False):
        return {"env": env, "args": ["publish", "--loglevel=verbose", *args],
                "packages": packages, "visibility": visibility, "attachments": attachments}

    yield sample()
    yield sample(GITLAB | {"SIGSTORE_ID_TOKEN": "fixture-only"})
    yield sample(GITLAB)
    yield sample(args=["--provenance"])
    yield sample(args=["--no-provenance"])
    yield sample(args=[explicit], attachments=True)
    yield sample(packages=[PACKAGE | manifest], attachments=True)
    other = {"publishConfig": {"provenance-file": str(cwd / "missing.json")}}
    yield sample(args=[explicit], packages=[PACKAGE | other], attachments=True)
    yield sample(packages=[auto, manual])
    yield sample(packages=[manual, auto])
    yield sample(visibility=False)
    yield sample(visibility={"message": "Valid error"})
    yield sample(visibility="Valid error")


# Exercise the pinned config parser, flatten and oidc helper. Only the
# synthetic exchange response and visibility lookup are supplied here.
# No npm publish command, verifier, signer or registry write is invoked.
ORACLE = r"""
const fs = require('node:fs')
const assert = require('node:assert/strict')
const path = require('node:path')
const npmPath = process.argv[1]
const req = require('node:module').createRequire(path.join(npmPath, 'package.json'))
const Config = req('@npmcli/config')
const defs = req('@npmcli/config/lib/definitions')
const access = req('libnpmaccess')
const fetch = req('npm-registry-fetch')
const base = {...process.env}
const inputs = JSON.parse(fs.readFileSync(0, 'utf8'))

// Compare the complete serialization contract to the checked-in file,
// separately from the verification and generation paths.
function attachments (pkg, file) {
  const stem = pkg.name + '-' + pkg.version
  const tarball = fs.readFileSync('npmcli-libnpmpublish-test-1.0.0.tgz')
  const bundle = JSON.parse(fs.readFileSync(file))
  const data = JSON.stringify(bundle)
  return {
    [stem + '.tgz']: { content_type: 'application/octet-stream', data: tarball.toString('base64'), length: tarball.length },
    [stem + '.sigstore']: { content_type: bundle.mediaType, data, length: data.length },
  }
}

// As in the root publish tests, capture the file at libnpmpublish's
// verification boundary. Compare serialization after that boundary, not
// signature acceptance. The real archived bundle is rejected separately
// by check_sigstore and the installed workspace API (TIMESTAMP_ERROR).
async function wire (pkg, opts) {
  const source = req.resolve('./workspaces/libnpmpublish/lib/publish.js')
  const load = require('node:module').createRequire(source)
  const bytes = fs.readFileSync('npmcli-libnpmpublish-test-1.0.0.tgz')
  const sent = []
  const seen = []
  const captured = Symbol('local request')
  const record = Object.assign(async (path, options) => {
    sent.push([options.method, String(path), JSON.stringify(options.body)])
    throw captured
  }, load('npm-registry-fetch'))
  const boundary = {
    generateProvenance () { throw new Error('unexpected automatic provenance') },
    async verifyProvenance (subject, file) {
      assert.equal(file, path.resolve('valid-bundle.json'))
      const sample = JSON.parse(fs.readFileSync(file))
      const statement = JSON.parse(Buffer.from(sample.dsseEnvelope.payload, 'base64'))
      assert.deepEqual(statement.subject, [subject])
      assert.equal(subject.digest.sha512, require('node:crypto').createHash('sha512').update(bytes).digest('hex'))
      seen.push(file)
      return sample
    },
  }
  const mod = {}
  require('node:vm').compileFunction(fs.readFileSync(source, 'utf8'), ['module', 'require'], {
    filename: source,
  })(mod, id => {
    if (id === 'npm-registry-fetch') return record
    if (id === './provenance') return boundary
    return load(id)
  })
  try {
    await mod.exports(pkg, bytes, { registry: 'https://example.invalid/',
      provenance: opts.provenance, provenanceFile: opts.provenanceFile })
    throw new Error('missing request')
  } catch (e) {
    if (e !== captured) throw e
  }
  assert.deepEqual(seen, [opts.provenanceFile])
  assert.equal(sent.length, 1)
  return sent[0]
}

async function sample ({ env, args, packages, visibility, attachments: include }) {
  process.env = { ...base, ...env }
  delete require.cache[req.resolve('ci-info')]
  delete require.cache[req.resolve('./lib/utils/oidc.js')]
  const config = new Config({ ...defs, npmPath, argv: ['node', 'npm', ...args] })
  await config.load()
  const { oidc } = req('./lib/utils/oidc.js')
  const rows = []
  const cli = config.data.get('cli').raw
  for (const pkg of packages) {
    // Use the same CLI exclusion as Publish.#getManifest before flatten.
    const opts = { ...config.flat }
    const fields = Object.entries(pkg.publishConfig || {}).filter(([key]) => !(key in cli))
    defs.flatten(Object.fromEntries(fields), opts)
    let diagnostic = ''
    let lookups = 0
    let exchanges = 0
    fetch.json = async (url, options) => {
      assert.equal(options.method, 'POST')
      assert(url.pathname.startsWith('/-/npm/v1/oidc/token/exchange/package/'))
      exchanges++
      return { token: 'fixture-grant' }
    }
    access.getVisibility = async name => {
      assert.equal(name, pkg.name)
      lookups++
      if (typeof visibility === 'boolean') {
        return { public: visibility }
      }
      throw typeof visibility === 'string' ? visibility : new Error(visibility.message)
    }
    const record = (level, key, body) => {
      if (key === 'oidc' && body.includes('provenance')) {
        diagnostic += ['npm', level, key, body].join(' ') + '\n'
      }
    }
    process.on('log', record)
    await oidc({ packageName: pkg.name, registry: 'https://example.invalid/', opts, config,
      enableProvenanceAutoConfiguration: true })
    process.off('log', record)
    assert.equal(exchanges, 1)
    rows.push({ name: pkg.name, provenance: opts.provenance, provenanceFile: opts.provenanceFile,
      mode: opts.provenance ? 'generate' : opts.provenanceFile ? 'file' : 'plain',
      default: config.isDefault('provenance'), lookups, diagnostic,
      attachments: include ? attachments(pkg, opts.provenanceFile) : null, wire: include ? await wire(pkg, opts) : null })
  }
  return rows
}

async function run () {
  for (const input of inputs) {
    console.log(JSON.stringify(await sample(input)))
  }
}
run().catch(e => { console.error(e); process.exitCode = 1 })
"""


def check_workspace_selection(samples, observed, cwd):
    # test/lib/commands/publish.js "automatic provenance does not leak
    # between workspace publishes". Check both orders and the original
    # expected fields independently of the differential comparison.
    manual = ("workspace-file-provenance", False, str(cwd / "valid-bundle.json"), 0, "file", "")
    auto = ("workspace-auto-provenance", True, None, 1, "generate",
            "npm verbose oidc Enabling provenance\n")
    found = []
    diagnostics = []
    for sample, rows in zip(samples, observed, strict=True):
        if len(sample["packages"]) > 1:
            if not all(row["default"] is True for row in rows):
                raise AssertionError("inferred provenance changed shared configuration")
            found.append([(r["name"], r["provenance"], r["provenanceFile"], r["lookups"],
                           r["mode"], r["diagnostic"]) for r in rows])
        if type(sample["visibility"]) is not bool:
            item, = rows
            if (item["lookups"] != 1 or item["mode"] != "plain" or item["provenance"] is not False
                    or item["provenanceFile"] is not None or item["default"] is not True):
                raise AssertionError(("unexpected fallback after optional visibility failure", item))
            diagnostics.append(item["diagnostic"])
    if found != [[auto, manual], [manual, auto]]:
        raise AssertionError(("workspace provenance selection", found))
    # The original throws an Error and a string with identical text.
    prefix = "npm verbose oidc Failed to set provenance with message: "
    if diagnostics != [prefix + "Valid error\n", prefix + "Unknown error\n"]:
        raise AssertionError(("visibility diagnostic", diagnostics))


def check_attestation_options(npm, env):
    source = npm / "workspaces/libnpmpublish/test/fixtures"
    lib, sysroot = subprocess.check_output(["lake", "env", "printenv", "LEAN_PATH", "LEAN_SYSROOT"],
                                          cwd=ROOT, text=True).splitlines()
    with tempfile.TemporaryDirectory(prefix="proof-options-", dir=npm.parent) as tmp:
        local = isolated_env(Path(tmp)) | {"PATH": env["PATH"]}
        cwd = Path(tmp) / "project"
        for name in ("valid-bundle.json", TARBALL):
            shutil.copyfile(source / name, cwd / name)
        version = subprocess.check_output(guard([], ["node", "-p", "process.versions.node"]),
                                          cwd=cwd, env=local, text=True, timeout=20).strip()
        samples = [s | {"nodeVersion": version} for s in cases(cwd)]
        node = ["node", "--no-global-search-paths", "-e", ORACLE, npm]
        lean = [Path(sysroot) / "bin/lean", "--run", ROOT / "Tests/AttestationProbe.lean"]
        rows = []
        for cmd, stdin, extra in [(node, json.dumps(samples), {}),
                                  (lean, "".join(json.dumps(s) + "\n" for s in samples), {"LEAN_PATH": lib})]:
            result = subprocess.run(guard([], cmd), cwd=cwd, env=local | extra, input=stdin.encode(),
                                    capture_output=True, timeout=60)
            if result.returncode or result.stderr:
                raise AssertionError((cmd[0], result.returncode, result.stderr))
            rows.append([json.loads(line) for line in result.stdout.splitlines()])
        for observed in rows:
            check_workspace_selection(samples, observed, cwd)
        files = 0
        for index, (sample, expected, actual) in enumerate(zip(samples, *rows, strict=True)):
            if (expected != actual or len(actual) != len(sample["packages"]) or
                    json.dumps(expected, sort_keys=True) != json.dumps(actual, sort_keys=True)):
                raise AssertionError(("provenance options or attachments", index))
            if sample["attachments"]:
                item, = actual
                bundle = item["attachments"]["@npmcli/libnpmpublish-test-1.0.0.sigstore"]
                if (item["lookups"] or item["mode"] != "file" or
                        json.loads(bundle["data"]) != json.loads((source / "valid-bundle.json").read_bytes())):
                    raise AssertionError(("supplied provenance file was not preserved", index))
                method, path, data = item["wire"]
                if ((method, path) != ("PUT", "@npmcli%2flibnpmpublish-test") or
                        json.loads(data)["_attachments"] != item["attachments"]):
                    raise AssertionError(("file attachment changed in request", index))
                files += 1
        if len(samples) != 13 or files != 3:
            raise AssertionError(("incomplete option checks", len(samples), files))
        print(f"Publish provenance: {len(samples)} offline option cases match, including {files} file attachments and requests.")
