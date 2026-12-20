"""Common package-json normalization shared by init, Arborist and scripts."""

from itertools import product
import json

from check_data import check_values


def check_normalize(npm, env, binary):
    packages = []
    for identity, scripts, bundle, deps in product(
            [{}, {"name": "@org/app", "version": "1.2.3"}, {"name": "foo", "version": 42},
             {"name": "foo", "_id": "stale", "_private": True, "__proto__": "meta"}],
            [{}, {"scripts": None}, {"scripts": "bad"}, {"scripts": [False, "x"]},
             {"scripts": {"bad": False, "n": 7, "test": "./node_modules/.bin/tap", "empty": ""}}],
            [{}, {"bundledDependencies": True}, {"bundleDependencies": False},
             {"bundleDependencies": ["a"], "bundledDependencies": ["b"]},
             {"bundleDependencies": {"aa": "1.0", "b": 42}}, {"bundleDependencies": "invalid"}],
            [{}, {"dependencies": {"a": "1", "b": "2"}, "optionalDependencies": {"b": "3"}},
             {"dependencies": {"a": "1"}, "optionalDependencies": {"a": "1"}}, {"dependencies": {}}]):
        packages.append({**identity, **scripts, **bundle, **deps, "custom": [1, 2]})
    for name, bins, overrides, funding in product(
            ["", "app", "@foo/app"],
            ["bin/cli.js", None, {}, {"foo/bar": "../bin/foo", "other": 42, "x": ""},
             ["bin/a", "bin/b", "tools/a"], {"tool": r"..\bin\cli.js", "@scope/x": "/a/b"}],
            [None, {}, [], {"x": "1"}, "bad"], ["https://example.test", "", {"url": "a"}, False]):
        packages.append({"name": name, "bin": bins, "overrides": overrides, "funding": funding})
    check_values(npm, env, binary, "normalize", [json.dumps(p) for p in packages], """
      const PackageJson = require('@npmcli/package-json')
      const check = async text => {
        const a = new PackageJson().fromJSON(text).syncNormalize()
        const b = await new PackageJson().fromJSON(text).normalize()
        return [JSON.stringify(a.content), JSON.stringify(b.content)]
      }
      Promise.all(inputs.map(check)).then(out => console.log(JSON.stringify(out)))
    """)
