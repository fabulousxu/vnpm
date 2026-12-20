"""Arborist add-rm-pkg-deps and reify save range policy."""

from itertools import product
import json

from check_data import check_values


def edits():
    for fields, kind, bundle, steps in product(
            range(16), [None, "dev", "prod", "optional", "peer", "peerOptional"], [True, False],
            [([], [("a", "*")]), ([], [("a", "^2"), ("b", "*"), ("@z/p", "file:../p.tgz")]),
             (["a", "z"], []), (["a", "b", "c"], [("a", "3.0.0")]), ([], [("c", "npm:p@1")])]):
        pkg = {"name": "app", "version": "1.0.0", "bundleDependencies": ["c", "a", "a", "Z"]}
        for i, field in enumerate(["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"]):
            if fields & (1 << i):
                pkg[field] = {"a": "^" + str(i + 1), "c": "file:c"} if fields & 2 else {"a": "1"}
        if fields & 8:
            pkg["peerDependenciesMeta"] = {"a": {"optional": bool(fields & 4), "other": True}}
        rm, add = steps
        yield dict(pkg=pkg, saveType=kind, saveBundle=bundle, rm=rm, add=add)


def ranges():
    for save, installed, raw in product(
            ["^", "~", "", ">="], ["0.0.1", "0.1.2", "1.2.3", "1.2.3-beta.1", "2.0.0", ""],
            ["*", "1.2.3", ">=1", "1", "1.x <1.2.6", "^1.2.0", "<=1.2", "1.1 || 1.3", "latest",
             "~1.2", "^0.0.1", "0.1.x", "1.0.0 - 1.2.3", "1.2.3-beta.1", "^1.2.3-beta.1"]):
        yield dict(save=save, installed=installed, raw=raw)


def check_dependencies(npm, env, binary):
    check_values(npm, env, binary, "dependencyEdits", list(map(json.dumps, edits())), """
      const edit = require('./workspaces/arborist/lib/add-rm-pkg-deps.js')
      const npa = require('npm-package-arg')
      const warnings = []
      process.on('log', (level,...args) => { if (level === 'warn') warnings.push(args) })
      console.log(JSON.stringify(inputs.map(text => {
        const {pkg,saveType,saveBundle,rm,add} = JSON.parse(text)
        if (rm.length) edit.rm(pkg,rm)
        edit.add({pkg,saveType,saveBundle,add:add.map(([name,spec]) => npa.resolve(name,spec,'/p'))})
        return [JSON.stringify(pkg),warnings.splice(0)]
      })))
    """)
    check_values(npm, env, binary, "savedRanges", list(map(json.dumps, ranges())), """
      const npa = require('npm-package-arg')
      const {subset} = require('semver')
      console.log(JSON.stringify(inputs.map(text => {
        const {save, installed, raw} = JSON.parse(text)
        const proposed = installed ? save + installed : '*'
        const range = npa.resolve('pkg',raw).type === 'range'
        return !range || raw === '*' || subset(proposed,raw,{loose:true}) ? proposed : raw
      })))
    """)


def requests():
    from check_ideal import example

    docs = {
        "a": {"1.0.0": {"dependencies": {"c": "*"}}, "2.0.0": {}},
        "b": {"1.0.0": {}}, "c": {"1.0.0": {}},
    }
    for field, save, arg, bundle in product(
            ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies", None],
            [None, "prod", "dev", "optional", "peer", "peerOptional"],
            ["a", "a@2", "a@latest"], [True, False]):
        extra = {field: {"a": "^1"}} if field else {}
        request = {"add": [arg, "b"], "saveBundle": bundle}
        if save:
            request["saveType"] = save
        yield example({}, docs, extra=extra, requests=request)
    for args in [
        {"rm": ["a"]}, {"rm": ["a", "b"], "add": ["a@2"]}, {"rm": ["a@1"]},
        {"update": ["a@1"]}, {"update": ["../dir"]}, {"rm": ["../dir"]},
        {"update": ["a"]}, {"update": True}, {"add": ["alias@npm:a@1"]},
        {"add": ["missing@latest"]}, {"add": ["a@next"]}, {"add": ["a@^4"]},
    ]:
        yield example({"a": "1", "b": "^1"}, docs, requests=args)
