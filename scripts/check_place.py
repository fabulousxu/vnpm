"""PlaceDep mutations and conflict outcomes from the pinned Arborist suite."""

from check_placement import collect, definitions, probe


CASES = """
  const PlaceDep = require('./workspaces/arborist/lib/place-dep.js')
  const OverrideSet = require('./workspaces/arborist/lib/override-set.js')
  const t = {equal:assert.equal, strictSame:assert.deepStrictEqual, ok:assert.ok}
  const render = tree => Object.fromEntries([...tree.inventory].map(([loc,n]) =>
    [loc,[n.name, n.packageName, n.version, n.isLink ? n.target.location : null,
      n.resolved || '', n.integrity || '', n.errors.length,
      [...n.edgesOut.values()].map(e => [e.type, e.name, e.spec, e.to?.location,
        e.error || null, !!e.peerConflicted])]]))
  const placement = p => {
    if (p.canPlace?.canPlace === KEEP) assert.equal(p.placed, null)
    return [p.parent?.name, p.edge.from.location, p.edge.type, p.edge.name, p.edge.spec,
      p.dep.version, p.placed?.location, p.canPlace?.target.location, p.canPlace?.canPlace.description,
      p.canPlaceSelf?.canPlaceSelf.description, [...p.needEvaluation].map(n => [n.location,n.version]),
      [...p.checks].map(([n,p]) => [n.location, p.canPlace.description, p.canPlaceSelf.description])]
  }
  const conflict = er => [er.code, er.isMine, er.force, er.strictPeerDeps, er.edge.from?.location,
    er.edge.name, er.edge.type, er.edge.spec, er.dep.name, er.dep.version]
  const runTest = (desc, options) => {
    const {tree,nodeLoc,dep,peerSet,test,error=false,preferDedupe=false,force=false,
      explicitRequest,updateNames=[],auditReport=null,strictPeerDeps=false,
      legacyPeerDeps=false,installStrategy='hoisted'} = options
    const node = tree.inventory.get(nodeLoc)
    const edge = node.edgesOut.get(dep.name)
    if (!dep.satisfies(edge)) edge.peerConflicted = true
    const vr = new Node({sourceReference:node,path:node.path,pkg:{...node.package},children:peerSet})
    dep.parent = vr
    for (const child of vr.children.values()) {
      for (const e of child.edgesIn) if (e.invalid) e.peerConflicted = true
    }
    const opts = {edge,dep,preferDedupe,force,explicitRequest,updateNames,auditReport,
      strictPeerDeps,legacyPeerDeps,installStrategy}
    const input = {...scenario(tree,vr,opts,desc), force, strictPeerDeps, updateNames, legacyPeerDeps,
      installStrategy, conflicts:[...tree.inventory.values()].flatMap(
        n => [...n.edgesOut.values()].filter(e => e.peerConflicted).map(e => [n.location,e.name]))}
    const before = JSON.stringify(tree.toJSON())
    const warnings = []
    const onlog = (level, ...args) => {
      if (level !== 'warn') return
      assert.deepEqual(args.slice(0,2), ['ERESOLVE','overriding peer dependency'])
      warnings.push(conflict(args[2]))
    }
    process.on('log', onlog)
    let pd, failure
    try {
      pd = new PlaceDep(opts)
    } catch (er) {
      if (er.code !== 'ERESOLVE') throw er
      failure = er
    } finally {
      process.off('log', onlog)
    }
    if (error !== null) assert.equal(!!failure, !!error, desc)
    if (failure) assert.equal(JSON.stringify(tree.toJSON()), before, desc)
    if (test && !failure) test(t, tree, pd)
    const placements = pd ? [pd,...pd.allChildren].map(placement) : []
    results.push([input, [failure ? conflict(failure) : null, warnings, placements, render(tree)]])
    if (error) {
      runTest(desc+', force', {...options,error:false,force:true,legacyPeerDeps:false})
      if (!edge.peer && !legacyPeerDeps) {
        runTest(desc+', legacyPeerDeps', {...options,error:false,force:false,legacyPeerDeps:true,peerSet:[]})
      }
    }
  }
"""


def samples(npm, env):
    body = definitions("place-dep", "  runTest('basic placement", "\n  t.end()\n})")
    out = collect(npm, env, CASES + body)
    if len(out) != 75 or body.count("  runTest(") != 64:
        raise AssertionError("incomplete place-dep declarations or conflict retries")
    return out


def check_place(npm, env, binary):
    probe(npm, env, binary, "place", samples(npm, env))
    probe(npm, env, binary, "place", matrix(npm, env))


def matrix(npm, env):
    body = """
      for (const rootSpec of [null,'*','^1'])
      for (const installed of [null,'1.0.0','2.0.0'])
      for (const b of [null,'1.0.0','2.0.0'])
      for (const fromRoot of [true,false])
      for (const preferDedupe of [true,false])
      for (const installStrategy of ['hoisted','nested','shallow'])
      for (const mode of ['default','strict','force'])
      for (const explicitRequest of [true,false]) {
        const direct = fromRoot ? {a:'*'} : rootSpec ? {a:rootSpec} : {}
        const pkg = {name:'app', dependencies:{p:'*', b:'^1', shared:'*', ...direct}}
        const children = [
          {pkg:{name:'p',version:'1.0.0',dependencies:{q:'*'}}},
          {pkg:{name:'q',version:'1.0.0',dependencies:{a:'*'}}},
          {pkg:{name:'shared',version:'1.0.0'}},
        ]
        if (installed) children.push(
          {pkg:{name:'a', version:installed, peerDependencies:{b:'^1'},
                dependencies:{stale:'*', shared:'*'}}},
          {pkg:{name:'stale',version:'1.0.0',dependencies:{shared:'*'}}})
        if (b) children.push({pkg:{name:'b',version:b}})
        const tree = new Node({path, pkg, children})
        const dep = new Node({pkg:{name:'a',version:'2.1.0',peerDependencies:{b:'^2'}}})
        const desc = [rootSpec,installed,b,fromRoot,preferDedupe,installStrategy,mode,explicitRequest].join('|')
        runTest(desc,{tree,dep,peerSet:[{pkg:{name:'b',version:'2.0.0'}}],
          nodeLoc:fromRoot ? '' : 'node_modules/q', error:null, preferDedupe, explicitRequest,
          installStrategy, force:mode === 'force', strictPeerDeps:mode === 'strict'})
      }
    """
    out = collect(npm, env, CASES + body)
    if len(out) != 1944:
        raise AssertionError("incomplete placement mutation matrix")
    return out
