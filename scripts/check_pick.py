"""Compare candidate selection and install checks against the bundled npm libraries."""

from itertools import permutations, product
import json

from check_data import check_values


def check_platform(npm, env, binary):
    cases = []
    for os, cpu, libc in [("linux", "x64", "glibc"), ("linux", "arm64", "musl"), ("darwin", "arm64", "")]:
        for key, value in [("os", os), ("cpu", cpu), ("libc", libc or "glibc")]:
            for requirement in [None, "any", value, "!" + value, ["any", "never"], ["never", value],
                                ["!never"], [value, "!" + value], [], ["!never", "any"], ["any"]]:
                for force in [False, True]:
                    cases.append(dict(pkg={key: requirement}, os=os, cpu=cpu, libc=libc, force=force,
                                      npm="12.2.3", node="v24.21.0"))
    for os, requirement in product(("!linux", "!!linux"), (
            ["!linux", "other"], ["!!linux", "other"], ["!linux"], ["!!linux"], ["any"])):
        cases.append(dict(pkg={"os": requirement}, os=os, cpu="x64", libc="", force=False,
                          npm="12.2.3", node="v24.21.0"))
    for node, npm_ver, node_range, npm_range, force in product(
            ["v24.21.0", "v20.0.0-beta.2", ""], ["12.0.0", ""],
            [">=21", ">=20", "^19.0", "*", "bad", "20.0.0-beta.2", ""],
            [None, ">=11", "<10", "^12.1.0", "*"], [False, True]):
        cases.append(dict(pkg=dict(engines=dict(node=node_range, npm=npm_range)), os="linux", cpu="x64",
                          libc="glibc", node=node, npm=npm_ver, force=force))
    check_values(npm, env, binary, "platformChecks", list(map(json.dumps, cases)), """
        const { checkPlatform, checkEngine } = require('npm-install-checks')
        const ok = (fn, code) => {
          try { fn(); return true } catch(e) { if(e.code !== code) throw e; return false }
        }
        console.log(JSON.stringify(inputs.map(text => {
          const d = JSON.parse(text)
          return [ok(() => checkEngine(d.pkg,d.npm,d.node,d.force), 'EBADENGINE'),
            ok(() => checkPlatform(d.pkg,d.force,d), 'EBADPLATFORM')]
        })))
    """)


def catalog():
    def info(v, **extra):
        return dict(name="@scope/a", version=v, **extra)

    versions = {
        "1.0.0": info("1.0.0", bin="bin/cli.js"),
        "1.2.0": info("1.2.0", engines={"node": ">=20"}, bin=["bin/one", "bin/two"]),
        "1.3.1": info("1.3.1", engines={"npm": "^10"}, deprecated="use another"),
        "1.4.0": info("1.4.0", engines={"node": "^19"}),
        "1.5.0": info("1.5.0", deprecated="not recommended"),
        "2.0.0": info("2.0.0", bin={"a": "./bin/app.js"}),
        "2.1.0-rc.1": info("2.1.0-rc.1"),
    }
    dates = {v: f"2024-0{i+1}-01T01:02:03.004Z" for i, v in enumerate(versions)}
    return {"name": "@scope/a", "versions": versions, "time": dates,
            "dist-tags": {"latest": "1.2.0", "future": "2.0.0", "next": "2.1.0-rc.1",
                          "declined": "4.0.0", "canary": "3.0.0", "old": "1.5.0", "absent": "9.0.0"},
            "stagedVersions": {"versions": {"3.0.0": info("3.0.0")}},
            "policyRestrictions": {"versions": {"4.0.0": info("4.0.0")}, "message": "policy reason"}}


def inputs():
    doc = catalog()
    versions = list(doc["versions"])
    wants = ["", "*", "^1", "1.0", "~1.3", ">=1", "1.x || 2", "2.x", "1.4.0 || 1.5.0", ">=3",
             "4.0.0", "3.0.0", "v1.0.0", "=2.0.0+build", "0.9", "beta", "5.0.0", "6", "git:foo",
             "file:./local", "npm:other@1", "bad name", *doc["dist-tags"], *versions]
    common = dict(npmVersion="12.2.3", nodeVersion="v24.21.0")
    for wanted, tag, staged, option in product(wants, ["latest", "old", "next", "absent"], [False, True],
            [{}, {"before": "2024-02-01T01:02:03.004Z"}, {"before": "2024-02-01T01:02:03.003Z"},
             {"before": "2023-12-01"}, {"before": "2024-05-01T06:00:00+03:00"},
             {"avoid": "1.2.x"}, {"avoid": "1.x", "avoidStrict": True}, {"avoid": "*", "avoidStrict": True},
             {"avoid": ">=1.2.0 <=1.4.0"}, {"npmVersion": "10.1.2", "nodeVersion": "v19.0.0"}]):
        yield dict(wanted=wanted, opts=common | dict(defaultTag=tag, includeStaged=staged) | option, doc=doc)
    for wanted, data in product(wants, [{"name": "p"}, {"name": "p", "versions": {}},
            {"name": "p", "versions": {"1.0.0": {"name": "p", "version": "1.0.0"}}},
            {"name": "p", "versions": {"bad": {}, "2.0.0-rc": {"name": "p", "version": "2.0.0-rc"}}}]):
        yield dict(wanted=wanted, opts=common, doc=data)

    # Equal precedence with distinct spellings, noncanonical prereleases,
    # and numeric identifiers around the JavaScript precision boundary.
    for group in [
        ("1.0.0+build.1", "1.0.0+build.2", "v1.0.0"),
        ("1.0.0-1", "1.0.0-01", "1.0.0-001"),
        ("1.0.0-9007199254740991", "1.0.0-9007199254740992", "1.0.0-9007199254740993"),
        ("1.0.0-9007199254740994", "1.0.0-9007199254740995", "1.0.0-9007199254740996"),
        ("1.0.0-9007199254740992.1", "1.0.0-9007199254740993.2", "1.0.0-9007199254740992.3"),
        ("1.0.0-a.2", "1.0.0-a.9", "1.0.0-a.10"),
        ("1.0.0", "1.0.9", "1.1.0"),
    ]:
        for order, tag, avoid, condition in product(permutations(group),
                [None, group[0], group[2]], ["", group[0], group[2], "*"],
                [{}, {"deprecated": "moved"}, {"engines": {"node": "<10"}},
                 {"deprecated": "moved", "engines": {"node": "<10"}}]):
            data = {"name": "p", "versions": {v: {"name": "p", "version": v,
                    "description": "candidate " + v, **(condition if v == group[2] else {})}
                    for v in order}}
            if tag:
                data["dist-tags"] = {"latest": tag}
            yield dict(wanted=">=1.0.0-0", opts=common | {"avoid": avoid}, doc=data)

    yield from large_catalogs([8, 32, 63, 64, 65, 99, 128, 256], 32)
    yield from large_catalogs([66, 80, 96, 127, 129, 130, 255, 512], 32)
    yield from large_catalogs([193, 200, 256, 321, 888, 1024, 2048], 10)


def large_catalogs(sizes, seeds):
    import random
    for size in sizes:
        for seed in range(seeds):
            rng = random.Random(seed)
            numbers = list(range(size))
            rng.shuffle(numbers)
            versions = {}
            for i in numbers:
                prefix = 9007199254740992 + rng.randrange(2)
                key = f"1.0.0-{prefix}.{i}"
                versions[key] = {"name": "p", "version": key}
            doc = {"name": "p", "versions": versions}
            yield dict(doc=doc, wanted=">=1.0.0-0", opts=dict(nodeVersion="v24.21.0", npmVersion="12.2.3"))


def sort_inputs():
    yield []
    for n in (1, 2, 3, 16, 32, 61, 62, 63, 64, 65, 110, 127, 128, 129, 256, 341, 565):
        raw = ["1.0.0-" + str(i) for i in range(n)]
        yield raw
        yield raw[::-1]
        yield ["1.0.0+duplicate"] * n
        yield raw[::2] + raw[1::2]
        yield ["1.0.0-" + str((i * 7) % 13) + "+id." + str(i) for i in range(n)]
    for sample in large_catalogs([8, 32, 63, 64, 65, 66, 80, 96, 99, 127, 128, 129, 130,
                                  193, 200, 255, 256, 321, 512], 32):
        yield list(sample["doc"]["versions"])
    for sample in large_catalogs([888, 1024, 2048], 10):
        yield list(sample["doc"]["versions"])


def check_pick(npm, env, binary):
    check_values(npm, env | {"TZ": "UTC"}, binary, "pick", list(map(json.dumps, inputs())), """
        const pick = require('npm-pick-manifest')
        console.log(JSON.stringify(inputs.map(text => {
          const {doc,wanted,opts} = JSON.parse(text)
          try { return ['ok', JSON.stringify(pick(doc,wanted,opts))] }
          catch (e) { return [e.code || '', e.message, e.type ?? null] }
        })))
    """)
    check_values(npm, env, binary, "pickOrder", list(map(json.dumps, sort_inputs())), """
        const semver = require('semver')
        console.log(JSON.stringify(inputs.map(text => {
          const keys = JSON.parse(text)
          return Object.keys(keys).sort((a,b) => semver.rcompare(keys[a],keys[b],{ loose: true }))
        })))
    """)
