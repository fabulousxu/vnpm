"""bin/license, bin/funding and test/inventory.js in the pinned Arborist."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import json
from pathlib import Path
import random
import tempfile

from check_arborist_cli import DOC, LOCK, TREE, LINKS, SIMPLE, WORK, pkg, manifest, virtual_trees
from check_cli import Case, worker_count
from check_data import check_values
from reference import BIN
from tree_doctor import Measured, compare, pair

URL = "https://example.invalid/fund"
APP = pkg("app", funding=URL, license="MIT", description="The app",
          dependencies={"a": "*", "b": "*", "c": "*", "d": "*"})
LABELS = {
    "a": pkg("a", license="ISC", description="first", funding={"type": "private", "url": URL}),
    "b": pkg("b", license="ISC", description="second", funding=[{"url": URL}, URL]),
    "c": pkg("c", licence="Zlib", funding=URL, description="third"),
    "d": pkg("d", licenses=[{"type": "MIT"}, {"type": "BSD"}], funding={"url": URL}),
    "e": pkg("e", licences=["Apache-2.0", "GPL-2.0"]),
    "x": pkg("y", license={"type": "MIT"}, description="separate"),
    "@s/f": pkg("@s/f", license="ISC", funding="https://example.invalid/f"),
    "z": pkg("z"),
}


def actual(data=LABELS):
    files = manifest(APP)
    for k, v in data.items():
        files.update(manifest(v, "node_modules/" + k + "/"))
    return files


def virtual(data=LABELS):
    packages = {"": APP, **{"node_modules/" + k: v for k, v in data.items()}}
    return {"project/package-lock.json": json.dumps({**DOC, "packages": packages})}


def cases():
    # Passing two values is the unmodified CLI's only route to options._ as
    # an Array. Its own shift() consumes the first one. Also exercise the
    # documented positional spelling in separate command pairs.
    for cmd, queries in (("license", ["", "MIT", "ISC", "Zlib", "undefined", "Apache-2.0", "missing"]),
                         ("funding", ["", "a", "b", "c", "@s/f", "project", "x", "y", "missing"])):
        for files, links in [(SIMPLE, {}), (TREE, {}), (LOCK, {}), (WORK, LINKS), (actual(), {}),
                             (virtual(), {}), ({**actual(), **virtual({"b": LABELS["b"]})}, {})]:
            for arg in queries:
                for flag in ("--quiet", "--loglevel=info", "--colors --loglevel=info", "--loglevel=silent"):
                    yield Case([cmd, "--_="+arg, "--_=rest", "--timing=always", *flag.split()],
                               files=files, links=links, env={"UV_THREADPOOL_SIZE": "1"})
        for files in virtual_trees():
            for arg in ("", "undefined", "foo", "MIT"):
                yield Case([cmd, "--_="+arg, "--_=tail", "--loglevel=info"], files=files,
                           env={"UV_THREADPOOL_SIZE": "1"})
        for q in ["null", "false", "true", "1", "foo", "undefined"]:
            yield Case([cmd, "--_="+q, "--_=rest", "--loglevel=info"], files=virtual())


def inspect_case(item, npm, root):
    i, case = item
    a, b = pair(npm, case, root / str(i))
    expected, actual_values = Measured(a).normalize(), Measured(b).normalize()
    issues = compare(expected, actual_values)
    return i, case, issues, expected, actual_values


def collect(npm, root, samples):
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return list(pool.map(lambda item: inspect_case(item, npm, root), enumerate(samples)))


INVENTORY = """
const Inventory = require('./workspaces/arborist/lib/inventory.js')
console.log(JSON.stringify(inputs.map(s => {
  const idx = new Inventory()
  if (idx.primaryKey !== 'location') throw Error(idx.primaryKey)
  const rows = JSON.parse(s)
  for (const { location, package: p } of rows) {
    const n = { location, name: location.slice(location.lastIndexOf('node_modules/')+13),
      realpath: '/tmp/inventory/'+location, packageName: p.name, package: p }
    idx.add(n)
    idx.add(n)
    if (!idx.has(n) || idx.get(location) !== n) throw Error(location)
  }
  if (idx.size !== rows.length) throw Error('inventory size')
  return JSON.stringify(Object.fromEntries(idx.indexes.map(k => [k,
    [...idx.query(k)].map(v => [v === undefined ? [] : [v], [...idx.query(k, v)].map(n=>n.location)])
  ])))
})))
"""


def inputs():
    def encode(items):
        return json.dumps([{"location": "node_modules/"+name, "package": data} for name, data in items],
                          separators=(",", ":"))
    yield encode([])
    yield encode(LABELS.items())
    yield encode([("x", {"licence": "MIT", "funding": "foo"}),
                  ("y", {"license": {"type": "MIT"}, "funding": {"url": "foo"}}),
                  ("a", {"licenses": ["BSD", "MIT"]}), ("z", {})])
    values = [None, False, True, "", "ISC", "undefined", "MIT", [], {}, ["BSD", "MIT"],
              {"type": "C", "url": "a"}, [{"type": "old"}, "new"], [{"type": "MIT"}]]
    for value in values:
        for name in ("license", "licence", "licenses", "licences", "funding"):
            yield encode([("x", {name: value, "name": "y"}), ("y", {"licences": ["Y"]}), ("z", {})])
    rng = random.Random(11314)
    for _ in range(768):
        rows = []
        for i in range(rng.randint(1, 20)):
            item = {k: rng.choice(values) for k in ("license", "licence", "licenses", "licences", "funding")
                    if rng.randrange(3)}
            if i % 2:
                item["name"] = f"real-{rng.randrange(5)}"
            rows.append((f"p{i}/node_modules/@s/c{i%4}", item))
        yield encode(rows)


def fallback(npm, case, original, lean):
    x = b"\x1b[35merror\x1b[39m" if "--colors" in case.args else b"error"
    lead = b"<pid> " + x + b" "
    title = lead + b"loading actual tree Error: loadVirtual requires existing package-lock.json file"
    extra = f"    at Arborist.loadVirtual ({npm}/workspaces/arborist/lib/arborist/load-virtual.js:42:18)".encode()
    code = b"\x1b[32m'ENOLOCK'\x1b[39m" if "--colors" in case.args else b"'ENOLOCK'"
    detail = b" {\n" + lead + b"  code: " + code + b"\n" + lead + b"}\n"
    a, b = original[2], lean[2]
    if b.count(title + detail) != 1 or a.count(title + b"\n" + lead + extra + detail) != 1:
        raise AssertionError((a, b))
    full = b.replace(title+detail, title+b"\n"+lead+extra+detail)
    if original != (lean[0], lean[1], full, lean[3]):
        raise AssertionError((original, lean))


def check_positionals(npm, root):
    from tree_doctor import run
    count = 0
    for cmd, args in (("license", ["", "MIT", "ISC", "undefined", "missing"]),
                      ("funding", ["", "project", "a", "@s/f", "missing"])):
        for files in (actual(), virtual()):
            for arg in args:
                words = [cmd, ".", *([arg] if arg else []), "--quiet"]
                case = Case(words, files=files, env={"UV_THREADPOOL_SIZE": "1"})
                dest = root / f"pos-{count}"
                a, b = pair(npm, case, dest)
                cause = b"TypeError: Cannot read properties of undefined (reading 'shift')"
                if a.status != 1 or a.out or a.err.count(cause) != 1 or b.status or a.files != b.files:
                    raise AssertionError((case, a, b))
                # Preserve the top-level crash as a divergence. Ask the
                # original query command for the same operand via the option
                # array and compare the positional Lean result independently.
                js = ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]
                with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                    direct = run(replace(case, args=[cmd, "--_="+arg, "--_=tail", "--quiet"]),
                                 Path(td)/"fixture", js)
                    direct.archive(dest / "array")
                x, y = Measured(direct).normalize(), Measured(b).normalize()
                if cmd == "license" and "project/package-lock.json" not in files:
                    fallback(npm, case, x, y)
                elif x != y:
                    raise AssertionError((case, x, y))
                count += 1
    return count


def check_queries(npm, env):
    check_values(npm, env, BIN/"dataProbe", "arboristInventory", list(inputs()), INVENTORY, deny_tcp=True)
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="queries-", dir=dest))
    tests = collect(npm, root, list(cases()))
    stacks = 0
    for i, case, issues, js, lean in tests:
        if (case.args[0] == "license" and "project/package-lock.json" not in case.files
                and "--loglevel=silent" not in case.args):
            fallback(npm, case, js, lean)
            stacks += 1
        elif issues:
            raise AssertionError((i, case, issues, root))
        if js[0] or lean[0]:
            raise AssertionError((i, js, lean))
    positional = check_positionals(npm, root)
    print(f"Arborist queries: {len(tests)-stacks} CLI matches, {stacks} JS stack traces "
          f"and {positional} positional operand differences independently checked. Raw logs at {root}.")
