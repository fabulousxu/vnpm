"""Compare physical children of Arborist.createIsolatedTree, including
workspace-only placeholders, store keys and the order of sibling links."""
from itertools import product
import json

from check_data import check_values
from check_install_diff import cases as diff_cases, node, tree


def declare(pkg, name, field):
    if field in ("meta", "optionalPeer"):
        pkg["peerDependenciesMeta"] = {name: {"optional": True}}
    if field not in ("none", "meta"):
        key = "peerDependencies" if field == "optionalPeer" else field
        pkg[key] = {name: "*"}


def proxy_cases():
    # isolated-reifier.js: optional references always use the external
    # proxy, even if an ordinary edge also reaches the same local node.
    fields = ("peerDependencies", "optionalDependencies", "dependencies", "meta", "optionalPeer")
    both = (False, True)
    for legacy, field, target, source, direct, omit in product(
            both, (*fields, "none"), ("w", "x", "alias"), ("root", "w", "p"), both, ([], ["optional"])):
        deps = {"p": "*", **({"w": "*"} if direct else {}), "x": "*", "alias": "npm:x@1"}
        root = node("app", workspaces=["packages/*"], dependencies=deps)
        w = node("w")
        p = node("p", resolved="https://reg.invalid/p.tgz")
        declare({"root": root, "w": w, "p": p}[source], target, field)
        nodes = {"packages/w": w, "node_modules/x": node("x"), "node_modules/alias": node("x"),
                 "node_modules/p": p}
        yield {"ideal": tree(root, nodes, ws={"w": "/p/packages/w"}, legacy=legacy,
                             links={"node_modules/w": "packages/w"}), "omit": omit}

    roles = ("none", "peer", "optional", "other", "dependency", "cycle")
    for legacy, field, role, direct, omit, patch in product(both, fields, roles, both, ([], ["optional"]), both):
        deps = {"p": "*", **({"w": "*"} if direct else {})}
        root = node("app", workspaces=["pkg/*"], dependencies=deps)
        p = node("p", resolved="https://reg.invalid/p.tgz")
        if patch:
            p["patched"] = {"integrity": "sha512-test==", "path": "p.patch"}
        declare(p, "w", field)
        w = node("w")
        nodes = {"pkg/w": w, "pkg/b": node("b", dependencies={"p": "*"}), "node_modules/p": p}
        if role == "peer":
            declare(w, "w", "peerDependencies")
        if role in ("optional", "other"):
            declare(w, "w" if role == "optional" else "b", "optionalDependencies")
        if role in ("dependency", "cycle"):
            declare(w, "p" if role == "cycle" else "x", "dependencies")
        if role == "dependency":
            nodes["node_modules/x"] = node("x")
        yield {"ideal": tree(root, nodes, ws={"w": "/p/pkg/w", "b": "/p/pkg/b"}, legacy=legacy,
                             links={"node_modules/w": "pkg/w", "node_modules/b": "pkg/b"}), "omit": omit}


def cases():
    unique = set()
    for spec in diff_cases():
        case = {k:v for k,v in spec.items() if k in ("ideal","inert","omit")}
        text = json.dumps(case)
        if text not in unique:
            unique.add(text)
            yield case
    for name,sub,version,patch in product(["p","@scope/p","alias"],["q","@s/q"],["1.0.0","1.0.0+build"],[0,1,2]):
        dep = "p" if name=="alias" else name
        root = node("app",dependencies={name:"npm:p@*" if name=="alias" else "*"})
        p = node(dep,version,dependencies={sub:"*"},resolved="https://registry.invalid/p.tgz")
        q = node(sub,dependencies={name:"*"},resolved="file:q.tgz")
        if patch:
            (p if patch==1 else q)["patched"]={"path":"fix.patch","integrity":"sha512-test=="}
        yield {"ideal":tree(root,{"node_modules/"+name:p,"node_modules/"+sub:q})}
    for legacy,kind,omitted in product([False,True],range(7),[[],["optional"],["peer"],["dev"]]):
        root = node("app",dependencies={"p":"*","q":"*"},devDependencies={"r":"*"})
        p = node("p",peerDependencies={"q":"*"})
        if kind==1:
            p = node("p",peerDependenciesMeta={"q":{"optional":True}})
        if kind==2:
            p["peerDependenciesMeta"] = {"q":{"optional":True}}
        if kind==3:
            p = node("p",optionalDependencies={"q":"*","r":"*"})
        if kind==4:
            p = node("p",peerDependencies={"q":"*","r":"*"},peerDependenciesMeta={"q":{"optional":True}})
        if kind==5:
            p = node("p",dependencies={"q":"*","r":"*"})
        if kind==6:
            p = node("p",dependencies={"q":"*"},optionalDependencies={"r":"*"})
        nodes = {"node_modules/p":p,"node_modules/q":node("q",dependencies={"r":"*"}),"node_modules/r":node("r")}
        yield {"ideal":tree(root,nodes,legacy=legacy),"omit":omitted}
    for field,dep,extra in product(["dependencies","devDependencies","optionalDependencies",None],
                                   ["*","file:pkgs/w"],[{},{"omit":["dev"]},{"omit":["optional"]}]):
        root = node("app",workspaces=["pkgs/*"])
        if field:
            root[field]={"w":dep}
        nodes = {"pkgs/w":node("w",dependencies={"x":"*"}),"node_modules/x":node("x")}
        ideal = tree(root,nodes,ws={"w":"/p/pkgs/w"},links={"node_modules/w":"pkgs/w"})
        yield {"ideal":ideal,**extra}
    for name,folder in product(["q","@s/q"],["q","source","packages/q"]):
        root = node("app",dependencies={"a":"*",name:"file:"+folder})
        nodes = {folder:node(name),"node_modules/a":node("a",dependencies={name:"*"})}
        yield {"ideal":tree(root,nodes,links={"node_modules/"+name:folder})}
    # Repeated transitive dependencies, cycles, optional branches, shared
    # aliases and workspace-to-store edges. Fixed seed for each graph.
    import random
    for seed in range(96):
        rng = random.Random(seed)
        names = ["a","b","c","@s/d","e","f"]
        nodes = {}
        for i,name in enumerate(names):
            pkg = node(name,resolved="https://mock.invalid/"+name+"/pkg.tgz")
            for other in names:
                if other==name or rng.randrange(4)!=0:
                    continue
                kind = rng.choice(["dependencies","dependencies","peerDependencies","optionalDependencies"])
                pkg.setdefault(kind,{})[other] = "*"
            if seed%11==i:
                pkg["patched"]={"path":"patch.diff","integrity":"sha512-"+str(seed)}
            nodes["node_modules/"+name] = pkg
        root = node("root",dependencies={"a":"*","b":"*"},devDependencies={"c":"*"},
                    optionalDependencies={"e":"1"})
        yield dict(ideal=tree(root,nodes,legacy=seed%4==0),
                   omit=[[],["dev"],["optional"],["peer"]][seed%4])
    for name in ["w","@s/w"]:
        for field,version in product(["dependencies","devDependencies","optionalDependencies"],["1.0.0","2.0.0"]):
            root = node("app",workspaces=["pkg/*"],dependencies={"x":"*"})
            nodes = {"pkg/w":node(name,**{field:{"x":"2","y":"*"}}),
                     "node_modules/x":node("x",dependencies={name:"*"}),
                     "pkg/w/node_modules/x":node("x",version,dependencies={"y":"*"}),
                     "node_modules/y":node("y",dependencies={name:"*"})}
            yield {"ideal":tree(root,nodes,ws={name:"/p/pkg/w"},links={"node_modules/"+name:"pkg/w"})}
    proxies = {}
    for case in proxy_cases():
        proxies[json.dumps(case)] = case
    yield from proxies.values()


ORACLE = """
const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
const Arb = require('@npmcli/arborist')
const { Node, Link } = Arb
const run = async raw => {
  const {ideal:{nodes,ws,links,legacy},omit=[],inert=[]} = JSON.parse(raw)
  const opts = {path:'/p',installStrategy:'linked',omit,legacyPeerDeps:!!legacy}
  const arb = new Arb(opts)
  const root = new Node({...opts,pkg:nodes['']})
  if (ws) root.workspaces = new Map(Object.entries(ws))
  for (const [loc,pkg] of Object.entries(nodes)) {
    if (!loc) continue
    const n = new Node({root,path:'/p/'+loc,pkg,integrity:pkg.integrity,resolved:pkg.resolved,
                        legacyPeerDeps:!!legacy})
    if (pkg.patched) n.patched = pkg.patched
    if (inert.includes(loc)) n.inert = true
  }
  for (const [loc,dest] of Object.entries(links || {})) {
    const target = root.inventory.get(dest)
    new Link({path:'/p/'+loc,target,pkg:target.package})
  }
  calcDepFlags(root)
  arb.idealTree = root
  const isolated = await arb.createIsolatedTree()
  return [...isolated.children.values()].map(n=>{
    const kind = n.isStoreLink ? 'link' : n.isUndeclaredWorkspaceLink ? 'undeclared'
      : n.isLink ? 'member' : n.isInStore ? 'store' : 'bundled'
    return [kind,n.location,n.name,n.isLink ? n.target.location : null,n.resolved || '',n.optional]
  })
}
Promise.all(inputs.map(run)).then(results=>console.log(JSON.stringify(results)))
"""


def check_isolated(npm,env,binary):
    data = [json.dumps(case) for case in cases()]
    check_values(npm,env,binary,"isolated",data,ORACLE)
