"""Isolated reifier, rebuild and load-actual. All programs, including
the node-gyp stand-in, are authored fixtures. See test/arborist/reify.js
and test/arborist/rebuild.js in the Arborist workspace."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from check_reify import pair
from script_sequence import sequence
from check_dependency_scripts import dcase, ALLOW, DENY, META, TRACE, pkg, EVENTS, registry_cases
from check_registry_cli import check_registry_cases

STRATEGY = " --install-strategy=linked"


def linked_cmd(cmd, policy=None, **kw):
    return dcase(cmd + STRATEGY, policy, **kw)


def cases():
    for kw in [{}, {"link": True}, {"workspace": True}, {"workspace": True, "r": {"dependencies": {"p": "*"}}},
               {"locked": True}, {"link": True, "locked": True}]:
        for cmd, policy in product([
                "i", "i --foreground-scripts", "i --ignore-scripts", "i --strict-allow-scripts",
                "i --dry-run", "i --package-lock-only", "i --dangerously-allow-all-scripts",
                "ci --foreground-scripts", "up", "dedupe", "prune"],
                [None, {"p": True}, ALLOW, DENY]):
            yield linked_cmd(cmd, policy, **kw)
        for script in [META + '; echo "$NODE_PATH" >> meta', TRACE]:
            for flags in ["", " --foreground-scripts", " --ignore-scripts"]:
                yield linked_cmd("i" + flags, ALLOW, scripts={k: script for k in EVENTS}, **kw)
    for cmd, dep, action in product(["i", "i --foreground-scripts", "i --ignore-scripts", "i --strict-allow-scripts"],
                                    ["dependencies", "devDependencies", "optionalDependencies"],
                                    [META, "echo error >&2; exit 14", TRACE]):
        yield linked_cmd(cmd, ALLOW, dependency=dep, scripts={"install": action})
    for kw in [{}, {"link": True}, {"workspace": True}]:
        for flags, policy in product(["", " --foreground-scripts", " --no-bin-links", " --ignore-scripts"], [None, ALLOW]):
            child = pkg("p", bin={"demo": "tool"})
            script = ('test -L "$INIT_CWD/node_modules/.bin/demo" && echo present >> calls || echo missing >> calls')
            key = "tool" if kw else "package/tool"
            yield linked_cmd("i"+flags, policy, p=child, scripts={k: script for k in EVENTS},
                             extra={key: "#!/bin/sh\r\nexit 4\n"}, **kw)


def linked_root():
    events = (*EVENTS, "predependencies", "dependencies", "postdependencies")
    for cmd in ("i", "up", "prune", "ci", "dedupe"):
        for options in ("", "--foreground-scripts", "--ignore-scripts", "--package-lock-only",
                        "--dry-run", "--no-bin-links", "--strict-allow-scripts"):
            for shape in ({}, {"workspace": True}, {"link": True}):
                yield dcase(f"{cmd} --install-strategy=linked --dangerously-allow-all-scripts {options}",
                            r={"scripts": {k: META for k in events}}, scripts={}, locked=cmd == "ci", **shape)


def gyp_and_workspace():
    for flags, policy in product(["", " --foreground-scripts", " --ignore-scripts", " --strict-allow-scripts"],
                                 [None, ALLOW, DENY]):
        for kw in [{}, {"link": True}, {"workspace": True}, {"workspace": True,"r":{"dependencies":{"p":"*"}}}]:
            real = bool(kw)
            fake = "node_modules/.bin/node-gyp"
            yield linked_cmd("i"+flags, policy, scripts={},
                             extra={("binding.gyp" if real else "package/binding.gyp"): "{}"},
                             data={fake: '#!/bin/sh\necho "$1:$npm_lifecycle_event" > calls\n'},
                             executable=(fake,), **kw)
    for dependency,cmd in product([None,"dependencies","devDependencies","peerDependencies","optionalDependencies"],
                                   ["ls","ls --long","ls -w p","query ':root > *'","query ':workspace'","explain p","dedupe",
                                    "dedupe --package-lock-only","install-scripts ls"]):
        yield linked_cmd(cmd, workspace=True, r={dependency:{"p":"*"}} if dependency else {})
    for cmd, policy in product(["i", "i --foreground-scripts", "i --ignore-scripts","i --strict-allow-scripts"],
                                [None, ALLOW, DENY]):
        for flags in ["", " --omit=dev", " --omit=optional"]:
            yield linked_cmd(cmd+flags, policy, dependency="optionalDependencies",scripts={"install":META})


def gyp_sources():
    for kw in [{}, {"link": True}, {"workspace": True}, {"workspace": True, "r": {"dependencies": {"p":"*"}}}]:
        for scripts, disabled in product([None, {}, {"test": "exit 0"}], [True, False]):
            child = {"name": "p", "version": "1.0.0", "gypfile": not disabled}
            fake = "node_modules/.bin/node-gyp"
            yield linked_cmd("i", ALLOW, p=child, scripts=scripts, extra={("binding.gyp" if kw else "package/binding.gyp"): "{}"},
                             data={fake: '#!/bin/sh\necho "gyp $1" > calls\n'}, executable=(fake,), **kw)


def extra_queries():
    for cmd, kw in product(["explain p", "explain p@1", "explain node_modules/p", "explain ./p",
                            "ls --all", "query ':link'", "query ':root > *'", "query '*'"],
                           [{}, {"links": {"project/node_modules/p": "../p"}}, {"r": {"dependencies": {"p":"*"}}}]):
        yield linked_cmd(cmd, workspace=True, **kw)


def groups():
    for policy,cmd in product([None, {"file:p": True}, {"file:p": False}, ALLOW],
                              ["i", "i --foreground-scripts", "i --ignore-scripts", "i --dry-run",
                               "i --strict-allow-scripts", "i --dangerously-allow-all-scripts"]):
        for r in [{"workspaces": ["p", "q"]},
                  {"workspaces": ["p", "q"], "dependencies": {"p": "*", "q": "*"}},
                  {"workspaces": ["q"], "dependencies": {"p": "file:p.tgz"}}]:
            same = "p" in r["workspaces"]
            yield linked_cmd(cmd, policy, r=r, workspace=same, data=files({"q":pkg("q")}))


def marker_cases():
    for cmd, marked, policy in product(["i", "i --foreground-scripts", "ci", "ci --foreground-scripts",
                                       "i --ignore-scripts", "i --strict-allow-scripts"], [False,True], [None, ALLOW, DENY]):
        yield linked_cmd(cmd, policy, locked=True, custom={"hasInstallScript": marked})


def registry_markers():
    from check_install_registry import package, route, lock
    for cmd, marker, grant in product(["i", "ci", "i --foreground-scripts", "i --strict-allow-scripts", "i --ignore-scripts"],
                                      [True, False, None], [None, True, False]):
        child = package(scripts={"install":TRACE, "prepare":META})
        data = lock(pkg=child, deps={"p":"^1"})
        key = "project/package-lock.json"
        doc = json.loads(data[key])
        entry = doc["packages"]["node_modules/p"]
        entry.pop("scripts")
        if marker is not None:
            entry["hasInstallScript"] = marker
        data[key] = json.dumps(doc)
        app = {"name":"app","version":"1.0.0","dependencies":{"p":"^1"}}
        if grant is not None:
            app["allowScripts"] = {"p":grant}
        data.update(files({"":app}))
        yield Case(cmd+STRATEGY+" --json --no-audit", files=data), route(child)


def rounds(npm, binary, isolated_env):
    forms = [{}, {"link": True}, {"workspace": True}, {"workspace": True, "r": {"dependencies": {"p": "*"}}}]
    steps = ["i", "i --foreground-scripts", "i", "i --ignore-scripts", "i --strict-allow-scripts", "ci", "i"]
    count = 0
    for i, (strategy, kw) in enumerate(product(["", STRATEGY], forms)):
        runs = sequence(npm, binary, isolated_env, f"reinstall-{i}", dcase("i", ALLOW, **kw),
                        [cmd+strategy for cmd in steps])
        # Tarball writes live under node_modules and are replaced during ci.
        # Local sources keep their log between installs. The compatibility
        # link of an undeclared workspace also gets a prepare event.
        hooks = 3 if strategy and ("r" in kw or kw.get("link")) else 4
        events = EVENTS if hooks == 4 and kw else ("preinstall", "install", "postinstall")
        one = "".join(f"p:{event}\n" for event in events).encode()
        for expected, (_, _, _, state) in zip([1, 2, 3, 3, 4, 5, 6], runs, strict=True):
            logs = [v[2] for k, v in state.items() if k.endswith("/calls")]
            if logs != [one * (expected if kw else 1)]:
                raise AssertionError(("wrong reinstall hooks", strategy, kw, logs))
        count += len(runs)
    commands = ["i", "ls", "ls --all", "ls --long", "query '*'", "query ':root > *'", "explain p",
                "dedupe", "ci", "query '*'"]
    for i, kw in enumerate(forms[2:]):
        runs = sequence(npm, binary, isolated_env, f"inventory-{i}", dcase("i", ALLOW, **kw),
                        [cmd+STRATEGY for cmd in commands])
        for _, _, _, state in runs:
            if ("project/node_modules/p" in state) != bool(i):
                raise AssertionError(("incorrect physical workspace link", kw, state))
        for _, out, _, _ in [runs[4], runs[5], runs[9]]:
            if "p" not in {node["name"] for node in json.loads(out)}:
                raise AssertionError(("workspace absent from inventory", kw, out))
        count += len(runs)
    print(f"Repeat installs: {count} steps match, including retained links, ignored scripts and ci.")


def check_linked_scripts(npm, binary, isolated_env):
    data = [*cases(), *gyp_and_workspace(), *gyp_sources(), *extra_queries(), *groups(), *marker_cases(),
            *linked_root()]

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, f"linked-scripts-{i}")
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(data)))
    print(f"Linked lifecycle and workspace inventory: {len(data)} offline CLI cases match.")
    routes = [(replace(c, args=c.args+STRATEGY), route) for c, route in registry_cases()]
    routes.extend(registry_markers())
    check_registry_cases("linked_scripts", routes, npm, binary, isolated_env)
    rounds(npm, binary, isolated_env)
