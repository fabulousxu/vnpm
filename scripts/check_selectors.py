"""Arborist query-selector-all local selectors, exercised on independent graphs."""

import json
import re

from check_data import check_values
from check_explain import example
from check_ls import installed


def selectors(npm):
    source = (npm / "workspaces/arborist/test/query-selector-all.js").read_text()
    upstream = re.findall(r"^    \['([^']*)',", source, re.M)
    local = [q for q in upstream if ":outdated" not in q and ":vuln" not in q]
    if len(upstream) != 181 or len(local) != 158:
        raise ValueError("review selector inventory at the pinned revision")
    grouping = [":is", ":is()", ":has", ":has()", ":not", ":not()", ":has(:scope)",
                ":has(#none, > #foo)", "#none, ", "#none,", ",#none", "#none, > #foo",
                "#none,#foo", ":root, > *", ":root, :scope", ":not(:is())", "> #foo"]
    return local + grouping + ["", " ", ":scope ~ *", ":scope #a", ":root > *:not(#a, #foo)", ":has(:scope > #a)",
        ":is(:root)", ":not(:root)", ":is(:scope)", ".dev.optional", ".prod.dev", "#alias", "#bee",
        "#@org/c", "#foo@2", "#foo@2.2.2", "#a + #b", "#a ~ #b", ":attr(engines,[node])",
        ":semver([version],1.2.3,lt)", ":semver(>=2,[version],intersects)",
        ":semver(1.2.3,[version],invalid)", ":semver(foo)", ":semver([a],[b])",
        ":semver(1,[version],[bad])", ":semver(1,2)", ":attr(foo)", ":path(**/node_modules/**)",
        ":has(:missing)", ":has(> :missing)", ":link:has(:missing)", ":root:has(> :missing)",
        ":missing, :missing", ":missing:not(:missing)", ":missing:has(:root)", ":missing:has(:type(registry))",
        ":missing:has(:type(directory))", ":missing:is(:scope)", ":missing ~ :missing", ":missing,#foo,#foo",
        ":missing[name=missing]", "missing", "[name", ".unknown", ":something", "#a,:bad",
        ":type(directory)", ":type(version)", "[name=BAR i]", "[name|=dash]", "[keywords=alpha]",
        "[keywords*=ta]", "[private]", "[size=12]", "[size=0]", "[scripts]", "[name!=foo]"]


def models():
    yield dict(nodes=example())
    yield dict(nodes=installed())
    nodes = {
        "": {"name": "app", "version": "1.0.0", "dependencies": {"bar": "2", "missing": "^2"},
             "devDependencies": {"foo": "2.2.2", "moo": "3"}, "bundleDependencies": ["bar"],
             "overrides": {"lorem": "1.0.0"}, "scripts": {"test": "unused"}},
        "node_modules/@npmcli/abbrev": {"name": "@npmcli/abbrev", "version": "2.0.0-beta.45"},
        "node_modules/foo": {"name": "foo", "version": "2.2.2", "description": "The best-ever thing",
                             "dependencies": {"bar": "1", "dash-separated-pkg": "*"},
                             "keywords": ["alpha", "beta"], "size": 12, "license": "ISC"},
        "node_modules/foo/node_modules/bar": {"name": "bar", "version": "1.4.0", "size": 0,
                                             "dependencies": {"lorem": "2"}},
        "node_modules/foo/node_modules/dash-separated-pkg": {"name": "dash-separated-pkg", "version": "1.0.0"},
        "node_modules/bar": {"name": "bar", "version": "2.0.0", "dependencies": {"moo": "^3"},
                             "engines": {"node": ">=16.0.0"}},
        "node_modules/moo": {"name": "moo", "version": "3.0.0", "peerDependencies": {"bar": "1"}},
        "node_modules/lorem": {"name": "lorem", "version": "1.0.0"},
        "packages/a": {"name": "a", "version": "1.0.0", "optionalDependencies": {"baz": "1"}},
        "packages/b": {"name": "b", "version": "1.0.0", "private": True,
                       "devDependencies": {"a": "2", "bar": "2"}},
        "packages/a/node_modules/baz": {"name": "baz", "version": "1.0.0", "dependencies": {"lorem": "1"}},
    }
    for scope in ["", "packages/a", "node_modules/bar"]:
        yield dict(nodes=nodes, scope=scope, ws={k: f"/p/packages/{k}" for k in ["a", "b"]},
                   links={f"node_modules/{k}": f"packages/{k}" for k in ["a", "b"]})


def check_selectors(npm, env, binary):
    local = selectors(npm)
    inputs = [json.dumps(dict(selector=q, **model)) for model in models() for q in local]
    check_values(npm, env, binary, "selectors", inputs, """
        const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
        const {Node, Link} = require('@npmcli/arborist')
        const query = require('./workspaces/arborist/lib/query-selector-all.js')
        const trees = new Map()
        const execute = async text => {
          const {selector, scope, nodes, ws, links} = JSON.parse(text)
          const key = JSON.stringify([nodes, ws, links])
          if (!trees.has(key)) {
            const root = new Node({loadOverrides:true, path:'/p', pkg:nodes['']})
            if (ws) root.workspaces = new Map(Object.entries(ws))
            for (const [loc, pkg] of Object.entries(nodes)) {
              if (loc) new Node({root, path:'/p/'+loc, pkg})
            }
            for (const [loc,dest] of Object.entries(links || {})) {
              const target = root.inventory.get(dest)
              new Link({path:'/p/'+loc, target, pkg:target.package})
            }
            root.assertRootOverrides()
            calcDepFlags(root)
            trees.set(key,root)
          }
          const target = trees.get(key).inventory.get(scope || '')
          if (!target) throw new Error('missing scope')
          try {
            const selected = await query(target, selector)
            return ['ok',selected.map(n => n.queryContext.missing ? n.pkgid : n.location)]
          } catch(e) { return ['error',[e.code || '',e.message]] }
        }
        Promise.all(inputs.map(execute)).then(results => console.log(JSON.stringify(results)))
    """)
