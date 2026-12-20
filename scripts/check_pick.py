"""Compare candidate selection and install checks against the bundled npm libraries."""

from itertools import product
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


def check_pick(npm, env, binary):
    check_values(npm, env | {"TZ": "UTC"}, binary, "pick", list(map(json.dumps, inputs())), """
        const pick = require('npm-pick-manifest')
        console.log(JSON.stringify(inputs.map(text => {
          const {doc,wanted,opts} = JSON.parse(text)
          try { return ['ok', JSON.stringify(pick(doc,wanted,opts))] }
          catch (e) { return [e.code || '', e.message, e.type ?? null] }
        })))
    """)
