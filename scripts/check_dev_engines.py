"""test/lib/base-cmd.js devEngines checks and npm-install-checks.
Invalid environments must preempt any script or metadata mutation."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_pkg import project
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
