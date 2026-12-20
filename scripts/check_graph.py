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
