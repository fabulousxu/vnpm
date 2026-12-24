"""Compare graph construction with the fixed @npmcli/arborist export."""

from itertools import product
import json

from check_data import check_values
from check_nfkd import check_nfkd


def check_declarations(npm, env, binary):
    check_nfkd(npm, env, binary)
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
    check_values(npm, env, binary, "declarations", inputs, DECLARATION_ORACLE)


DECLARATION_ORACLE = """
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
    """


def check_validity(npm, env, binary):
    url = "https://registry.local/dep-1.2.3.tgz"
    inputs = []
    for spec, version, resolved, accept in product(
            ["", "*", " * ", "1.2.3", "v1.2.3", ">=1.0.0", "1.2", "2.x", "1.2.3-beta",
             "1 || 2", "npm:other@1", "npm:other@*", "npm:@s/name", "npm:other@latest",
             "latest", "bad tag", "foo://host/a", "npm:other@file:./a", url],
            ["", "1.2.3", "1.2.3+build", "01.02.03", "1.2.3-beta", "2.1.4", "bad"],
            [None, url, "git+https://host/project.git"], [None, "2.x", "bad tag", "*"]):
        inputs.append(dict(spec=spec, version=version, resolved=resolved, accept=accept))
    for spec, path, link, ws, install, source in product(
            ["file:sub", "./sub", "file:/p/x/sub", "../sub", "file:./s%75b"],
            ["/p/x/sub", "/p/sub", "/p/x/../x/sub", "/a/sub"],
            [True, False], [True, False], [True, False], [None, "file:/a/lib.tgz"]):
        inputs.append(dict(spec=spec, path=path, link=link, ws=ws, install=install, source=source))
    for spec, resolved, saved, link in product(
            ["./dep.tgz", "file:/p/x/dep.tgz", "file:../dep.tgz", "/p/x/dep.tar.gz"],
            [None, "file:/p/x/dep.tgz", "file:/p/dep.tgz", r"file:\p\x\dep.tgz"],
            [None, "file:dep.tgz", "file:/p/x/dep.tgz"], [True, False]):
        inputs.append(dict(spec=spec, resolved=resolved, link=link, saved=saved))
    sha = "ab" * 20
    for base, ref, lock, result in product(
            ["github:user/repo", "git+ssh://git@github.com/user/repo.git", "git://host/repo"],
            ["", "#main", "#next", "#semver:1.x", "#semver:2.x", "#" + sha,
             "#" + sha + "A" * 24, "#" + sha[:-1]],
            [None, "1.2.3", "github:user/repo#next", "git://host/repo#main",
             "git://host/repo", "bad tag"],
            ["git+ssh://git@github.com/user/repo.git#" + sha,
             "git+https://github.com/user/repo.git#" + sha + "A" * 24,
             "git://host/repo#main", "git://host/repo#" + sha, "github:other/repo", None]):
        inputs.append(dict(spec=base + ref, version="1.2.3", resolved=result, lock=lock))
    check_values(npm, env, binary, "depValid", list(map(json.dumps, inputs)), """
        const valid = require('./workspaces/arborist/lib/dep-valid.js')
        console.log(JSON.stringify(inputs.map(text => {
          const d = JSON.parse(text)
          const req = {realpath:'/p/x', resolved:d.source, installLinks:d.install, location:'',
            errors:[], edgesOut:new Map(), root:{meta:{data:{packages:{'':{dependencies:{dep:d.lock}}}}}}}
          const child = {name:'dep', resolved:d.resolved, realpath:d.path || '/p/x/sub',
            isLink:d.link, isWorkspace:d.ws, version:d.version,
            package:{version:d.version, _requested:d.saved ? {saveSpec:d.saved} : undefined}}
          const result = valid(child, d.spec, d.accept, req)
          return [result, req.errors.map(e => [e.requested,e.code || '',e.message])]
        })))
    """)


RENDER = """
    const render = (root, flags = false, includePackage = false, actual = false) => [...root.inventory.values()].map(n => [
      n.location, n.name, n.packageName || '', n.version, n.pkgid, n.parent?.location,
      n.fsParent?.location, n.target.location, n.resolved || '', n.integrity || '', !!n.isWorkspace,
      [...n.edgesOut.values()].map(e =>
        [e.name, e.type, e.spec, e.rawSpec, e.accept, e.to?.location, e.error]),
      [...n.edgesIn].map(e => e.from.location + '|' + e.name).sort(),
      flags ? [n.extraneous, n.dev, n.optional, n.devOptional, n.peer] : [],
      includePackage ? JSON.stringify(n.package) : null,
      actual ? n.errors.map(e => [e.code || '',e.message]) : null,
      actual ? [!!n.dummy, !!n.isInStore] : null,
    ])
"""


def layouts():
    for nested, shared, back, req, legacy in product(
            [None, "0.9.0", "1.2.0"], [None, "1.1.0", "2.2.0"], [False, True],
            ["dependencies", "peerDependencies", "optionalDependencies", "devDependencies"],
            [False, True]):
        nodes = {"": {"name": "app", "dependencies": {"a": "*", "@s/c": "*", "a2": "npm:a@^1"}},
                 "node_modules/a": {"name": "a", "version": "1.2.0", req: {"b": "^1"}},
                 "node_modules/@s/c": {"name": "@s/c", "version": "1.0.0", req: {"b": "^2"}},
                 "node_modules/a2": {"name": "a", "version": "1.0.1", "integrity": "sha512-abc",
                                     "resolved": "https://example.org/a-1.0.1.tgz"}}
        for loc, version in [("node_modules/b", shared), ("node_modules/a/node_modules/b", nested)]:
            if version:
                nodes[loc] = dict(name="b", version=version, dependencies={"a": "*"} if back else {})
        yield dict(nodes=nodes, legacy=legacy)
    for base, workspace, link, install, version in product(
            ["packages/x", "../external", "other/x"], [False, True], [False, True],
            [False, True], ["0.9.0", "1.2.3"]):
        nodes = {"": {"name": "app", "dependencies": {"a": "*", "x": "file:" + base}},
                 "node_modules/a": {"name": "a", "version": "1.1.0", "dependencies": {"x": "^1"}},
                 base: {"name": "x", "version": version, "devDependencies": {"a": "*", "x": "*"}}}
        ws = {"x": "/p/" + base} if workspace else {}
        yield dict(nodes=nodes, ws=ws, links={"node_modules/x": base} if link else {}, install=install)
    for name, spec, dep, local in product(["a", "A"], ["1", "2", "bad tag", "*"],
                                           ["peerDependencies", "dependencies"], [True, False]):
        nodes = {"": {"dependencies": {"p": "1", name: spec}},
                 "node_modules/p": {"version": "1.0.0", dep: {name: spec},
                                    "peerDependenciesMeta": {name: {"optional": True}}},
                 "node_modules/a": {"version": "1.1.0"}}
        if local:
            nodes["node_modules/p/node_modules/a"] = {"version": "2.0.0"}
        yield dict(nodes=nodes)


NODE_ORACLE = RENDER + """
        const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
        const {Node, Link} = require('@npmcli/arborist')
        console.log(JSON.stringify(inputs.map(text => {
          const {nodes,ws,links,legacy,install,loadOverrides} = JSON.parse(text)
          try {
          const opts = {legacyPeerDeps:legacy, installLinks:install}
          const root = new Node({...opts, loadOverrides,path:'/p',pkg:nodes['']})
          if (ws) root.workspaces = new Map(Object.entries(ws))
          for (const [loc,pkg] of Object.entries(nodes)) {
            if (loc) new Node({...opts, root,path:'/p/'+loc,pkg,
              integrity:pkg.integrity, resolved:pkg.resolved})
          }
          for (const [loc,dest] of Object.entries(links || {})) {
            const target = root.inventory.get(dest)
            new Link({...opts,path:'/p/'+loc, target, pkg:target.package})
          }
          if (loadOverrides) root.assertRootOverrides()
          if (withFlags) calcDepFlags(root)
          return render(root,withFlags)
          } catch (e) {
            if (!loadOverrides) throw e
            return [e.code || '',e.message]
          }
        })))
    """


def check_tree(npm, env, binary):
    inputs = list(map(json.dumps, layouts()))
    check_values(npm, env, binary, "tree", inputs, "const withFlags = false\n" + NODE_ORACLE)


def flag_layouts():
    yield from layouts()
    kinds = ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies", None]
    for a, b, child, peer_opt, links in product(kinds, kinds,
            ["dependencies", "optionalDependencies", "peerDependencies"], [True, False], [True, False]):
        root = {"name": "root"}
        for name, k in [("a", a), ("b", b)]:
            if k:
                root.setdefault(k, {})[name] = "*"
        if peer_opt:
            root["peerDependenciesMeta"] = {name: {"optional": True} for name in ["a", "b"]}
        nodes = {"": root, "node_modules/unrelated": {"name": "unrelated"},
                 "node_modules/c": {"name": "c", "dependencies": {"a": "*", "d": "*"}},
                 "node_modules/d": {"name": "d", child: {"b": "*"}}}
        if links:
            nodes["libs/shared"] = {"name": "shared", child: {"c": "*"}}
            yield dict(nodes=nodes, links={"node_modules/a": "libs/shared", "node_modules/b": "libs/shared"})
        else:
            nodes.update({"node_modules/a": {"name": "a", child: {"c": "*"}},
                          "node_modules/b": {"name": "b", "dependencies": {"c": "*"}}})
            yield dict(nodes=nodes)


def check_flags(npm, env, binary):
    inputs = list(map(json.dumps, flag_layouts()))
    check_values(npm, env, binary, "flags", inputs, "const withFlags = true\n" + NODE_ORACLE)


def check_overrides(npm, env, binary):
    inputs = []
    for spec, direct, installed, parent in product(
            ["", "*", "1", "^2", "2.2.0", "$ref", "$local", "$absent", {".": "2.0.0"}],
            [None, "1", "^2"], [None, "1.0.0", "2.2.0"], [True, False]):
        deps = {"app": "*"} if parent else {}
        if direct:
            deps["b"] = direct
        pkg = {"dependencies": deps, "overrides": {"b": spec}, "devDependencies": {"ref": "^2"}}
        nodes = {"": pkg, "node_modules/app": {"name": "app", "version": "1.0.0",
                                              "dependencies": {"b": "1", "local": "1"}}}
        if installed:
            nodes["node_modules/b"] = {"name": "b", "version": installed}
        inputs.append(json.dumps(dict(nodes=nodes, loadOverrides=True)))
    check_values(npm, env, binary, "overrides", inputs, "const withFlags = false\n" + NODE_ORACLE)
