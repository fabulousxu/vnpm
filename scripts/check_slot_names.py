"""Check the same string-key semantics at graph, workspace and CLI boundaries."""

import json

from check_cli import Case
from check_data import check_values


def equivalent_names():
    return [
        ("abc", "AbC"), ("@Scope/Pkg", "@scope/pkg"), ("a", "Ａ"), ("x", "Ⓧ"),
        ("Z", "𝐙"), ("k", "K"), ("é", "e\u0301"), ("Å", "a\u030a"),
        ("Á\u0327", "a\u0327\u0301"), ("ﬀ", "ff"), ("Ω", "ω"), ("π", "Π"),
        ("ø", "Ø"), ("ΤΣ", "τς"), ("İΣ", "i\u0307ς"), ("𐐀", "𐐨"),
        ("각", "각"), ("㎏", "kg"), ("@Ｆoo/Ｃ", "@foo/c"), ("@X/Ｚ", "@x/z"),
    ]


def distinct_names():
    return [
        ("AΣ", "aσ"), ("ß", "SS"), ("İ", "i"), ("𝑨Σ", "aσ"), ("K", "κ"),
        ("a\u0300\u0301", "a\u0301\u0300"), ("a\u0301b", "ab\u0301"), ("aé", "ae"),
        ("가", "각"), ("ﬁ", "fl"), ("@ａ/x", "@b/x"), ("É", "e"),
    ]


def names():
    return equivalent_names() + distinct_names()


def spellings():
    for left, right in names():
        yield left, right
        yield right, left


def graph_rows():
    for req, child in spellings():
        dep = {"name": child, "version": "1.0.0"}
        root = {"name": "app", "version": "1.0.0", "dependencies": {req: "*"}}
        loc = "node_modules/" + child
        yield dict(nodes={"": root, loc: dep})
        yield dict(nodes={"": {**root, "dependencies": {req: "^2", "z": "2", child: "*"}}, loc: dep})
        yield dict(nodes={"": {**root, "optionalDependencies": {child: "*"}}, loc: dep})
        yield dict(nodes={"": {}, "node_modules/p": root, loc: dep})
        yield dict(nodes={"": {}, "node_modules/p": root, "node_modules/p/" + loc: dep})
        yield dict(nodes={"": root, "libs/mod": dep}, links={loc: "libs/mod"})
        for label in (req, child):
            yield dict(nodes={"": root, "libs/mod": dep}, links={loc: "libs/mod"}, ws={label: "/p/libs/mod"})
        yield dict(nodes={"": root, loc: dep}, ws={req: "/p/" + loc})
        yield dict(nodes={"": root, loc: dep}, ws={req: "/p/first", child: "/p/second"})


def declaration_rows():
    for a, b in spellings():
        pkg = {"dependencies": {a: "*", "z": "^2", b: "1"}, "devDependencies": {a: "latest"}}
        both = {a: "/p/first", "z": "/p/other", b: "/p/last"}
        for ws in (None, {a: "/p/one"}, both, {**both, a: "/p/bad.tgz"}, {**both, b: "/p/bad.tgz"}):
            yield dict(pkg=pkg, ws=ws)
        yield dict(pkg={"dependencies": {a: False}}, ws={**both, b: "/p/bad.tgz"})


def check_slot_names(npm, env, binary, declaration_oracle, node_oracle):
    cases = [json.dumps([a, b, i < len(equivalent_names())]) for i, (a, b) in enumerate(names())]
    check_values(npm, env, binary, "slotPair", cases, """
      const CIMap = require('./workspaces/arborist/lib/case-insensitive-map.js')
      console.log(JSON.stringify(inputs.map(text => {
        const [a,b,same] = JSON.parse(text)
        const map = new CIMap([[a,'file:/p/one'], ['spacer','file:/p/two'], [b,'file:/p/three']])
        if ((map.get(a) === 'file:/p/three') !== same) throw new Error('bad spelling pair: ' + text)
        return [map.get(a),map.get(b),[...map.keys()]]
      })))
    """, deny_tcp=True)
    entries = list(map(json.dumps, declaration_rows()))
    graphs = list(map(json.dumps, graph_rows()))
    if (len(cases), len(entries), len(graphs)) != (32, 384, 640):
        raise AssertionError("incomplete slot matrix")
    check_values(npm, env, binary, "declarations", entries, declaration_oracle, deny_tcp=True)
    for mode, flag in (("tree", "false"), ("flags", "true")):
        check_values(npm, env, binary, mode, graphs, f"const withFlags = {flag}\n" + node_oracle, deny_tcp=True)


def slot_cli():
    for need, name in spellings():
        root = {"name": "app", "version": "1.0.0", "dependencies": {need: "*"}}
        dep = {"name": name, "version": "1.0.0"}
        loc = "node_modules/" + name
        files = {"project/package.json": json.dumps(root), f"project/{loc}/package.json": json.dumps(dep)}
        for args in (["ls", "--json", "--all"], ["ls", "--all"], ["explain", name, "--json"],
                     ["query", "*", "--json"]):
            yield Case(args, files=files)
        lock = {**root, "lockfileVersion": 3, "packages": {"": root, loc: dep}}
        locked = {"project/package.json": files["project/package.json"],
                  "project/package-lock.json": json.dumps(lock)}
        for args in (["ls", "--json", "--all"], ["query", "*", "--json"]):
            yield Case([*args, "--package-lock-only"], files=locked)
