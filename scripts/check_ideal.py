"""Complete ideal trees with controlled, offline manifest responses."""

from itertools import product
import json
from pathlib import Path
import subprocess
import tempfile

from check_data import json_equal
from test_ports import guard


ORACLE = """
'use strict'
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const assert = require('node:assert/strict')
const pacote = require('pacote')
const pick = require('npm-pick-manifest')
const ssri = require('ssri')
const Arborist = require('@npmcli/arborist')
const input = JSON.parse(fs.readFileSync(0,'utf8'))
const render = tree => Object.fromEntries([...tree.inventory].map(([loc,n]) => [loc,[
  n.name, n.packageName || '', n.version, n.isLink ? n.target.location : null,
  n.resolved || '', n.integrity || '', n.errors.map(e => e.code), !!n.inert,
  [!!n.extraneous,!!n.dev,!!n.optional,!!n.devOptional,!!n.peer,!!n.isWorkspace,!!n.overridden],
  [...n.edgesOut.values()].map(e => [e.type,e.name,e.spec,e.rawSpec,e.to?.location,
    e.error || null,!!e.peerConflicted]),
  ['dependencies','optionalDependencies','peerDependencies','peerDependenciesMeta',
    'devDependencies','bundleDependencies'].map(k => JSON.stringify(n.package[k])),
  JSON.stringify(n.packageExtensionsApplied || null)
]]))
const fail = e => {
  if (!e.code || e.code === 'ERR_ASSERTION') throw e
  const edge = e.edge
  return [e.code, e.message, edge && [edge.type, edge.name, edge.spec], e.pkgid]
}
const run = async d => {
  const root = input.disk ? d.root : path.join(input.base, 'project')
  const previousDirectory = process.cwd()
  const tmp = path.join(input.base, 'cache')
  if (input.disk) process.chdir(root)
  else fs.mkdirSync(root)
  const write = (loc, name, data) => {
    const dir = path.resolve(root,loc)
    assert.ok(dir === root || dir.startsWith(root+'/'))
    fs.mkdirSync(dir,{recursive:true})
    fs.writeFileSync(path.join(dir,name), JSON.stringify(data))
  }
  if (!input.disk) {
    write('', 'package.json', d.pkg)
    for (const [loc,pkg] of Object.entries(d.nodes || {})) write(loc, 'package.json', pkg)
    if (d.lock) write('', 'package-lock.json', d.lock)
  }
  const warnings = []
  const transport = []
  const dropped = []
  const result = (...parts) => input.real ? [parts,transport.join('')] : parts
  const placements = []
  const log = (level,code,message,detail) => {
    if (input.real && level === 'notice' && code === 'patch') dropped.push(message)
    if (d.observeCycle && level === 'silly' && code === 'placeDep') {
      placements.push([message,detail])
      if (placements.length === 400) {
        const last = placements.slice(-100)
        assert.deepEqual([...new Set(last.map(([,id]) => id))].sort(), ['x@1.0.0','x@2.0.0'])
        assert.ok(last.every(([loc,id],i) => loc === 'ROOT' && (!i || id !== last[i-1][1])))
        throw Object.assign(new Error('400 placements, last 100 alternate'), {code:'EOBSERVEDCYCLE'})
      }
    }
    if (level !== 'warn') return
    if (input.real && (code === 'tarball' || code === 'tar')) {
      transport.push('npm warn '+code+' '+message+'\\n')
      return
    }
    if (code === 'EBADENGINE') warnings.push([code,detail.package])
    else if (code === 'idealTree') warnings.push([code,message])
    else if (code === 'workspaces') warnings.push([code,message])
    else if (code === 'packageExtensions') warnings.push([code,message])
    else if (code === 'old lockfile' || code === 'ancient lockfile') {
      warnings.push([code,message+(detail ? ' '+detail.message : '')])
    }
    else if (code === 'ERESOLVE') warnings.push([code,detail.edge.name,detail.edge.spec])
    else throw new Error('unexpected warning '+JSON.stringify([code,message,detail]))
  }
  process.on('log', log)
  const options = {
    path:root, cache:tmp, offline:true, ignoreScripts:true, ignoreExtension:true,
    audit:false, nodeVersion:'v24.3.0', npmVersion:'12.2.3', ...d.options,
  }
  if (input.real) {
    options.nodeVersion = process.version
    if (options.before) options.before = new Date(options.before)
  }
  const manifest = async req => {
    if (req.type === 'alias') req = req.subSpec
    if (req.type === 'directory') {
      assert.ok(req.fetchSpec.startsWith(root+'/'))
      return {...JSON.parse(fs.readFileSync(path.join(req.fetchSpec,'package.json'))),_resolved:'file:'+req.fetchSpec}
    }
    assert.ok(req.registry,req.raw)
    const doc = d.registry[req.name]
    if (d.pinned) assert.ok(doc, d.title + ' needs missing registry fixture ' + req.name)
    if (!doc) throw Object.assign(new Error('missing '+req.name),{code:'E404'})
    const pkg = structuredClone(pick(doc, req.fetchSpec, options))
    if (pkg.dist) {
      pkg._resolved = pkg.dist.tarball
      if (pkg.dist.integrity) pkg._integrity = ssri.parse(pkg.dist.integrity).toString()
      else if (pkg.dist.shasum) pkg._integrity = ssri.fromHex(pkg.dist.shasum,'sha1').toString()
    }
    return pkg
  }
  const previous = pacote.manifest
  if (!input.real) pacote.manifest = manifest
  try {
    const arb = new Arborist(options)
    const tree = await arb.buildIdealTree(d.requests)
    if (input.real) {
      const patches = Object.fromEntries([...tree.inventory].map(([loc,n]) =>
        [loc,[n.patched ? JSON.stringify(n.patched) : null, !!n.patchRemoved]]))
      return result(null,warnings,render(tree),tree.meta.packageExtensionsHash || null,patches,
        JSON.stringify(tree.package.patchedDependencies),dropped)
    }
    return result(null,warnings,render(tree))
  } catch (e) {
    if (input.real && dropped.length) return result(fail(e),warnings,null,dropped)
    return result(fail(e),warnings,null)
  } finally {
    pacote.manifest = previous
    process.off('log',log)
    if (input.disk) process.chdir(previousDirectory)
    else fs.rmSync(root,{recursive:true})
  }
}
;(async () => {
  const result = []
  for (const d of input.cases) result.push(await run(d))
  console.log(JSON.stringify(result))
})().catch(e => { console.error(e);process.exitCode = 1 })
"""


def package(name, versions):
    return {"name": name, "dist-tags": {"latest": list(versions)[-1]},
            "versions": {v: {"name": name, "version": v, **pkg} for v, pkg in versions.items()}}


def example(deps, docs, *, extra=None, options=None, **kw):
    pkg = {"name": "app", "version": "1.0.0", "dependencies": deps, **(extra or {})}
    return dict(pkg=pkg, registry={k: package(k, v) for k, v in docs.items()}, options=options or {}, **kw)


def basics():
    yield example({}, {})
    yield example({"missing": "1"}, {})
    yield example({"missing": "1"}, {"missing": {"2.0.0": {}}})
    yield example({"alias": "npm:foo@1"}, {"foo": {"1.1.0": {}}})
    yield example({"a": "1"}, {"a": {"1.0.0": {"dependencies": {"a": "1"}}}})
    yield example({}, {}, extra={"optionalDependencies": {"missing": "*"}})
    for engine, strict, force, optional in product(
            [{"engines": {"node": "<10"}}, {"engines": {"npm": "<2"}},
             {"os": ["!linux"]}, {"cpu": ["powerpc"]}], [False, True], [False, True], [False, True]):
        yield example({} if optional else {"a": "*"}, {"a": {"1.0.0": engine}},
                      extra={"optionalDependencies": {"a": "*"}} if optional else {},
                      options=dict(engineStrict=strict, force=force))
    for req, parent, strategy, dedupe in product(
            ["1", "2", "*", None], ["1", "2", "*"], ["shallow", "nested", "hoisted"], [False, True]):
        yield example({"a": "1", **({"b": req} if req else {})}, {
            "a": {"1.0.0": {"dependencies": {"p": "*"}}},
            "p": {"1.0.0": {"dependencies": {"b": parent}}},
            "b": {"1.0.0": {}, "2.0.0": {}},
        }, options=dict(installStrategy=strategy, preferDedupe=dedupe))


def peers():
    for direct, needed, peer, mode, optional, nested in product(
            [None, "1", "2", "*"], ["1", "2", "*"], ["1", "2", "*"],
            [{}, {"strictPeerDeps": True}, {"force": True}, {"legacyPeerDeps": True}],
            [True, False], [True, False]):
        plugin = {"peerDependencies": {"b": peer}}
        if optional:
            plugin.update(peerDependenciesMeta={"b": {"optional": True}})
        deps = {"p": "*"} if nested else {"x": "*"}
        if direct:
            deps["b"] = direct
        yield example(deps, {
            "p": {"1.0.0": {"dependencies": {"x": "*", "b": needed}}},
            "x": {"1.0.0": plugin},
            "b": {"1.0.0": {}, "2.0.0": {}},
        }, options=mode)


def collect(npm, env, binary, cases):
    with tempfile.TemporaryDirectory(dir=env["TMPDIR"]) as td:
        with tempfile.TemporaryFile(dir=td) as data:
            data.write(json.dumps({"base": td, "cases": cases}).encode())
            data.seek(0)
            expected = subprocess.check_output(guard([], ["node", "--no-global-search-paths", "-e", ORACLE]),
                                               cwd=npm, env=env, stdin=data, timeout=100)
        root = str(Path(td) / "project")
        inputs = json.dumps([json.dumps(dict(d, root=root)) for d in cases]).encode()
        actual = subprocess.check_output([binary, "ideal"], cwd=npm, env=env, input=inputs, timeout=100)
        return list(zip(cases, json.loads(expected), json.loads(actual), strict=True))


def check_ideal(npm, env, binary):
    from check_dependencies import requests

    for scenarios, count in [(basics, 110), (peers, 576), (pinned, 96), (constraints, 110), (requests, 192)]:
        cases = list(scenarios())
        if len(cases) != count:
            raise AssertionError((scenarios.__name__, count, len(cases)))
        for d, expected, got in collect(npm, env, binary, cases):
            if not json_equal(expected, got):
                raise AssertionError((d, expected, got))
        print(f"Ideal {scenarios.__name__}: {len(cases)} isolated Arborist trees match.")


ROOTS = (
    "dedupe-tests", "dedupe-tests-2", "peer-dep-cycle", "peer-dep-cycle-nested",
    "testing-peer-deps", "testing-peer-deps-nested", "testing-peer-deps-unresolvable",
    "testing-peer-dep-nesting/simple", "testing-peer-dep-nesting/multi",
    "testing-transitive-conflicted-peer/root", "test-peer-looser-than-dev",
    "test-conflicted-optional-peer-dep/omit-peer-optional",
    "test-conflicted-optional-peer-dep/nest-peer-optional",
    "testing-peer-dep-conflict-chain", "testing-peer-dep-conflict-chain/override-dep",
    "testing-peer-dep-conflict-chain/override-peer-dep",
)


def pinned():
    import io
    import tarfile
    from reference import REVISION, SOURCE

    base = "workspaces/arborist/test/fixtures/"
    folder = base + "registry-mocks/content/isaacs/"
    local = "testing-peer-dep-conflict-chain/override-peer"
    raw = subprocess.check_output(["git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--",
                                   ":(glob)" + folder + "*.json",
                                   *[base + p + "/package.json" for p in (*ROOTS, local)]])
    registry = {}
    packages = {}
    with tarfile.open(fileobj=io.BytesIO(raw)) as files:
        for entry in files:
            if not entry.isfile() or entry.name.endswith(".min.json"):
                continue
            doc = json.load(files.extractfile(entry))
            if entry.name.startswith(folder):
                registry[doc["name"]] = doc
            else:
                packages[entry.name.removeprefix(base).removesuffix("/package.json")] = doc

    # Upstream supplies this package as a local fixture only. Wrap its
    # exact manifest in a one-version packument for both resolvers.
    item = packages[local]
    assert item["name"] not in registry
    registry[item["name"]] = package(item["name"], {item["version"]: item})

    def dependencies(pkg):
        return [key for field in ["dependencies", "optionalDependencies", "peerDependencies"]
                for key in pkg.get(field, {})]

    for title in ROOTS:
        pkg = packages[title]
        wanted = dependencies(pkg) + list(pkg.get("devDependencies", {}))
        docs = {}
        while wanted:
            name = wanted.pop()
            # Older unselected versions may reference nonexistent fixtures.
            # The oracle must have a document for every actual fetch above.
            if name in docs or name not in registry:
                continue
            doc = docs[name] = registry[name]
            for v in doc["versions"].values():
                wanted.extend(dependencies(v))
        for options in [{}, {"strictPeerDeps": True}, {"force": True}, {"legacyPeerDeps": True},
                        {"installStrategy": "nested"}, {"preferDedupe": True}]:
            yield dict(pinned=True, title=title, pkg=pkg, options=options, registry=docs)


def constraints():
    for rule, raw, strict in product(
            [{"a": {"x@1": "2.0.0"}}, {"x@2": "1.0.0"}, {"a@1": {"x": "$ref"}},
             {"a": {"x": {".": "2", "p": "2"}}}, {"x": {"p": "2"}},
             {"q": {"x": "1"}}, {"a": "2"}], ["*", "1", "2"], [True, False]):
        yield example({"a": "1", "ref": "2.0.0"}, {
            "a": {"1.0.0": {"dependencies": {"x": raw}}},
            "ref": {"2.0.0": {}},
            "x": {"1.0.0": {"dependencies": {"p": "1"}}, "2.0.0": {"dependencies": {"p": "1"}}},
            "p": {"1.0.0": {}, "2.0.0": {}},
        }, extra={"overrides": rule}, options={"strictPeerDeps": strict})
    for fail, via, shared, forced in product(
            ["peer", "missing", "engines", "platform"], ["optionalDependencies", "dependencies"],
            [False, True], [False, True]):
        opts = dict(engineStrict=True, force=forced)
        docs = {
            "p": {"1.0.0": {"dependencies": {"x": "*", "shared": "*"}}},
            "shared": {"1.0.0": {}},
        }
        if fail != "missing":
            bad = {"peer": {"peerDependencies": {"absent": "1"}}, "engines": {"engines": {"node": "<10"}},
                   "platform": {"os": ["!linux"]}}[fail]
            docs["x"] = {"1.0.0": bad}
        extra = {via: {"p": "*"}}
        if shared:
            extra.setdefault("dependencies", {})["shared"] = "*"
        yield example({}, docs, extra=extra, options=opts)
    for a, b, bundled, legacy in product(
            ["1", "2", "*"], ["1", "2", "*"], [True, False], [True, False]):
        yield example({"a": "1", "b": b}, {
            "a": {"1.0.0": {"dependencies": {"b": a}, "bundleDependencies": ["b"] if bundled else []}},
            "b": {"1.0.0": {"dependencies": {"a": "1"}}, "2.0.0": {}},
        }, options={"legacyPeerDeps": legacy})
