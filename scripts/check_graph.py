"""Compare graph construction with the fixed @npmcli/arborist export."""

from itertools import product
import json

from check_data import check_values


def check_declarations(npm, env, binary):
    groups = ["peerDependencies", "dependencies", "optionalDependencies", "devDependencies"]
    packages = []
    for mask in range(16):
        pkg = {k: {"x": str(i), k: "*", "z": "~1"} for i, k in enumerate(groups) if mask & (1 << i)}
        pkg.update(peerDependenciesMeta={"x": {"optional": True}},
                   acceptDependencies={"z": "", "x": "2.x"})
        packages.append(pkg)
    for k, value in product(groups, [1, False, None, ["*"], {"x": False}, {"x": 2}]):
        packages.append({k: value})
    packages.extend([
        {"dependencies": {"a": False}, "optionalDependencies": {"a": "*"}},
        {"dependencies": {"a": "x"}, "acceptDependencies": {"a": None}},
        {"peerDependencies": {"q": "1", "z": "2", "p": "*", "n": "^4"},
         "peerDependenciesMeta": {"q": {"optional": "no"}, "p": {"optional": True}}},
        {"dependencies": {"@s/name": "", "2": "*", "A": "2", "a": "1"}},
        {"devDependencies": {"a": "1"}, "acceptDependencies": {"a": 42}},
    ])
    inputs = [json.dumps(dict(pkg=pkg, nested=nested, store=store, legacy=legacy, ws=ws))
              for pkg, (nested, store), legacy, ws in product(
                  packages, [(False, False), (True, False), (False, True)], [True, False],
                  [None, {}, {"x": "/a/x", "a": "/a/a"}, {"z": "/a/z.tgz"}])]
    check_values(npm, env, binary, "declarations", inputs, """
        const {Node} = require('@npmcli/arborist')
        console.log(JSON.stringify(inputs.map(text => {
          const {pkg,nested,store,legacy,ws} = JSON.parse(text)
          try {
            const place = nested ? {parent:new Node({path:'/p'}), name:'child'} : {path:'/p'}
            const node = new Node({...place,pkg,isInStore:store,legacyPeerDeps:legacy})
            if (ws) node.workspaces = new Map(Object.entries(ws))
            return [...node.edgesOut.values()].map(e =>
              [e.name, e.type, e.rawSpec, e.accept, e.peer, e.optional])
          } catch (e) { return e.message }
        })))
    """)
