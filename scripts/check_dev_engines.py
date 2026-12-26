"""test/lib/base-cmd.js devEngines checks and npm-install-checks.
Invalid environments must preempt any script or metadata mutation."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_pkg import project
from check_reify import pair as install_pair
from offline_pair import pair


def example(wanted, cmd="run test --json"):
    root = {"name":"app", "version":"1.2.3", "devEngines":wanted, "workspaces":["packages/*"],
            "scripts":{"test":"echo yes > marker","start":"echo ready > marker"}}
    child = {"name":"lib","version":"1.0.0","scripts":{"test":"echo child > marker"}}
    return Case(cmd, files={**project(root),"project/packages/a/package.json":json.dumps(child)})


def cases():
    # Malformed values fail even under --force, even when a previous alternative matched.
    for wanted in [None, False, 1, "bad", [], {"bad":1},{"constructor":{}},
                   *({"runtime":value} for value in [
                       None,False,2,{},"node",[1],{"name":True}, {"bad":False},
                       {"name":"node","version":False},{"name":"node","onFail":42},
                       {"name":"node","onFail":"nope"}, {"name":"other","version":22},
                       [{"name":"node"},None], [[],{}]]),
                   {"cpu":{"name":"x64","version":"*"}}, {"libc":{"name":"glibc","version":"2"}}]:
        for cmd in ["run test", "run --json --force"]:
            yield example(wanted,cmd)
    for engine, name in [("runtime","node"), ("packageManager","npm"), ("os","linux"),
                         ("cpu","x64"), ("libc","glibc")]:
        for target, policy in product([name,"wrong"],[None, "warn", "ignore", "error", "download"]):
            item = {"name":target, **({"onFail":policy} if policy else {})}
            yield example({engine:item})
            yield example({engine:[{"name":"wrong","onFail":"error"},item]}, "prefix --color=always")
        for alternatives in [[], [{"name":name},{"name":"other"}],
                             [{"name":"x","onFail":"ignore"},{"name":"y","onFail":"warn"}]]:
            yield example({engine:alternatives},"run test")
    for engine,name in [("runtime","node"),("packageManager","npm"),("os","linux")]:
        for v in ["1",">=2","<1","<999", "not semver","=12.2.3","^24.0.0 || 12.x","*",""]:
            yield example({engine:{"name":name,"version":v}})
    wrong = {"runtime":{"name":"node","version":"<1"}}
    warn = {"runtime":{"name":"node","version":"<1","onFail":"warn"}}
    multi = {**wrong,"packageManager":{"name":"other","onFail":"warn"},
             "os":{"name":"other","onFail":"warn"},"cpu":{"name":"other"}}
    for engines, cmd in product([wrong,warn,multi], [
            "run test", "test", "start", "stop --if-present", "run test --force",
            "run test --silent --json", "prefix", "prefix --notvalid", "prefix --global",
            "prefix --workspaces", "run -w a", "run -w lib test", "run --workspaces",
            "run --help", "run test --color=always", "run --loglevel=error --json",
            "run --color=always --force", "pkg get name", "pkg set author=Demo",
            "version patch --no-git-tag-version", "version --json", "--version", "not-a-command",
            "install --json --ignore-scripts --no-audit", "ls --json"]):
        yield example(engines,cmd)


def install_cases():
    # test/lib/commands/install.js "devEngines". Keep the real Node and npm
    # versions on both sides instead of injecting JS process globals.
    for name, mode, cpu, force, result in [
            ("node", None, None, False, "ok"),
            ("nondescript", None, None, False, "error"),
            ("nondescript", None, None, True, "warn"),
            ("nondescript", "warn", "warn", False, "warn"),
            ("nondescript", "error", "error", False, "error"),
            ("nondescript", None, "warn", False, "error")]:
        engines = {"runtime": {"name": name}}
        if mode:
            engines["runtime"]["onFail"] = mode
        if cpu:
            engines["cpu"] = {"name": "risv", "onFail": cpu}
        root = {"name": "test-package", "version": "1.0.0", "devEngines": engines}
        yield "install" + (" --force" if force else ""), project(root), result
    child = {"name": "alpha", "devEngines": {"runtime": {"name": "node", "version": "1.0.0"}}}
    for option in ["", " --save-dev", " --global"]:
        pkg = {**child, "engines": {"node": "1.0.0"}} if option == " --global" else child
        data = {**project({"name": "project"}), "project/alpha/package.json": json.dumps(pkg),
                "project/alpha/index.js": 'console.log("this is alpha index")'}
        yield "install ./alpha" + option, data, "engine" if option == " --global" else "ok"
    for dev in [True, False]:
        root = {"name": "alpha", "engines": {"node": "0.0.1"}}
        if dev:
            root["devEngines"] = {"runtime": {"name": "node", "version": "0.0.1", "onFail": "warn"}}
        data = {**project(root), "project/index.js": 'console.log("this is alpha index")'}
        yield "install", data, "warn" if dev else "engine"
    root = {"name": "alpha", "bin": {"alpha": "index.js"},
            "devEngines": {"runtime": {"name": "node", "version": "0.0.1"}}}
    yield "install --global .", {**project(root), "project/index.js": 'console.log("this is alpha index")'}, "ok"
    # The EBADENGINE warning renders an absent _id as an unquoted
    # undefined, and a versioned package as a string. Compare ANSI too.
    for extra in [{}, {"version": "1.2.3"}]:
        root = {"name": "alpha", "engines": {"node": "0.0.1"}, **extra}
        yield "install --color=always", project(root), "engine"


def check_install_engines(npm, binary, isolated_env):
    items = list(install_cases())
    for i, (cmd, data, expected) in enumerate(items):
        for mode in ["", " --json"]:
            case = Case(cmd + " --no-fund --no-audit" + mode, files=data)
            a, b = install_pair(npm, binary, isolated_env, case, f"dev-engines-{i}")
            code, stdout, stderr, tree = a
            if a != b or code != int(expected == "error"):
                raise AssertionError((i, case, a, b))
            if ((b"EBADDEVENGINES" in stdout + stderr) != (expected in {"warn", "error"}) or
                    (b"EBADENGINE" in stdout + stderr) != (expected == "engine") or
                    (expected == "warn" and b"warn EBADDEVENGINES" not in stderr) or
                    (expected == "error" and b"error code EBADDEVENGINES" not in stderr)):
                raise AssertionError(("engine diagnostic", i, case, a))
            if code and (any("node_modules" in k or k.endswith("/package-lock.json") for k in tree)
                         or any(tree[k][2] != v.encode() for k, v in data.items())):
                raise AssertionError(("engine rejection after mutation", i, case, a))
    print(f"Install engines: {len(items) * 2} CLI cases match in text and JSON modes.")


def check_dev_engines(npm,binary,isolated_env):
    local = list(cases())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,i)
        if a!=b:
            raise AssertionError((i,c,a,b))
        if b"npm error code EBADDEVENGINES" in a[2]:
            if (a[0]!=1 or any(k.endswith("/marker") or "node_modules" in k for k in a[3])
                    or any(a[3][k][2]!=v.encode() for k,v in c.files.items())):
                raise AssertionError(("engine check after mutation", c, a))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
    print(f"Dev engines: {len(local)} CLI cases match (errors, warnings, output and files).")
    check_install_engines(npm, binary, isolated_env)
