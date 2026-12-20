"""lib/utils/update-workspaces.js and test/lib/commands/{version,init}.js.

Run template writes, member version changes and Arborist reification together.
Each comparison includes project files, hidden locks, modes and link targets.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json
from pathlib import Path
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_init import workspace_init_cases
from check_install_registry import route
from check_ls import files
from check_patch_cycle import sequence
from check_pkg import workspaces
from check_registry_cli import check_registry_cases
from check_reify import pair


def command(args, data, *, text=False, cwd="project", **kw):
    extra = " --no-git-tag-version" if args.startswith("version") else ""
    return Case(args + extra + ("" if text else " --json"), cwd=cwd, files=data,
                env={"UV_THREADPOOL_SIZE":"1"}, **kw)


def sample(root=None, a=None, b=None):
    return files({
        "": {"name": "app", "version": "1.2.3", "workspaces": ["pkg/*"], **(root or {})},
        "pkg/a": {"name": "a", "version": "1.0.0", **(a or {})},
        "pkg/b": {"name": "b", "version": "2.0.0", **(b or {})},
    })


def versions():
    for arg, flag in product(["patch -w aa", "major --workspaces", "2.0.0 -w pkgs", "prerelease -w @scope/b",
                              "minor -w xx -w aa -w xx", "patch -w aa --include-workspace-root"],
                             ["", "--save", "--no-save", "--package-lock-only", "--no-package-lock",
                              "--dry-run", "--lockfile-version=2", "--ignore-scripts", "--install-strategy=linked"]):
        yield command("version " + arg + " " + flag, workspaces())
    for arg in ["patch -w aa", "minor --workspaces", "1.0.1 -w aa", "patch -w aa -w @scope/b --silent",
                "patch -w none", "nope -w aa", "minor -w aa --tag-version-prefix=release-"]:
        yield command("version " + arg, workspaces(), text=True)
    for verb in ["patch", "minor --save", "1.2.3 --include-workspace-root", "patch --no-save"]:
        yield command("version "+verb, workspaces(), cwd="project/pkgs/a")
    for spec, flag in product(["*", "^1", "1.0.0", "file:../a", ">=1.0.0 <2.0.0"],
                              ["", "--save", "--no-save", "--save-exact --save"]):
        data = sample(b={"dependencies":{"a":spec}})
        yield command("version patch -w a " + flag, data)
    for data in [
        sample(a={"version":"bad"}),
        sample(a={"funding":"https://example.invalid"}),
        sample(b={"version":"1.0.1"}),
        sample(root={"dependencies":{"junk":"file:missing.tgz"}}),
        sample(root={"dependencies":{"junk":"1"}}),
        {**sample(), "project/package-lock.json":"invalid"},
        {**sample(), "project/pkg/a/package-lock.json":'{"version":"1.0.0","packages":{"":{}}}'},
        {**sample(), "project/node_modules/unused/package.json":'{"name":"unused","version":"1.0.0"}'},
    ]:
        for arg in ["1.0.1 --workspaces", "patch -w a --save", "invalid -w a"]:
            yield command("version "+arg, data)
    # The version hooks are controlled local scripts. Their records must survive
    # reification and failures must stop the command before any install.
    for evt, script in product(["preversion","version","postversion"],["true", "exit 9", "echo ok > hook"]):
        yield command("version patch --workspaces", sample(a={"scripts":{evt:script}}))


def templates():
    for c in workspace_init_cases():
        if "--no-workspaces-update" in c.args:
            cmd = c.args.replace("--no-workspaces-update", "--workspaces-update")
            yield replace(c, args=cmd+("" if "--json" in cmd else " --json"),
                          env={**c.env, "UV_THREADPOOL_SIZE":"1"})
    for directory, flag in product(["pkg/c", "pkg/a", "new", "library -w pkg/b", "pkg/a -w pkg/c"],
                                   ["", "--save", "--no-save", "--no-package-lock", "--dry-run",
                                    "--include-workspace-root", "--package-lock-only", "--init-private",
                                    "--scope=example", "--install-strategy=linked"]):
        yield command("init -y -w "+directory+" "+flag, sample())
    for args in ["-w pkg/a", "-w pkg/b -w two", "-w x --silent", "-w pkg/c --include-workspace-root"]:
        yield command("init -y "+args, sample(), text=True)


def policies():
    for args, source, mode in product(["init -y -w pkg/c", "version patch -w a"], ["cli","env"], [
        "", "--strict-allow-scripts", "--strict-allow-scripts --ignore-scripts",
        "--strict-allow-scripts --include-workspace-root", "--strict-allow-scripts --no-workspaces-update",
        "--strict-allow-scripts --dangerously-allow-all-scripts"]):
        c = command(args+" "+mode, sample())
        if source == "cli":
            yield replace(c, args=c.args+" --allow-scripts=native")
        else:
            yield replace(c, env={**c.env,"npm_config_allow_scripts":"native"})


def cases():
    yield from versions()
    yield from templates()
    yield from policies()
    for args, source, root in product(["init -y -w pkg/c", "version patch -w a"], ["cli","env"], [True,False]):
        flags = " --strict-allow-scripts" + (" --include-workspace-root" if root else "")
        c = command(args+flags, sample(), text=True)
        if source == "cli":
            yield replace(c, args=c.args+" --allow-scripts=native")
        else:
            yield replace(c, env={**c.env,"npm_config_allow_scripts":"native"})


def registry():
    for args, flag in product(["version patch -w a", "version minor --workspaces", "init -y -w pkg/c"],
                              ["", "--no-fund", "--dry-run", "--package-lock-only", "--save", "--no-save"]):
        for data in [sample(root={"dependencies":{"p":"^1"}}), sample(b={"devDependencies":{"p":"^1"}})]:
            yield command(args+" "+flag+" --ignore-scripts", data), route()


def repeated():
    for flag in ["", "--save", "--no-save", "--lockfile-version=2"]:
        initial = command("init", sample(b={"dependencies":{"a":"^1"}}))
        commands = ["i", "version patch -w a --no-git-tag-version", "init -y -w pkg/c",
                    "version patch --workspaces --no-git-tag-version", "ci", "i"]
        yield route(), initial, [(c+" "+flag,None) for c in commands]


def check_workspace_update(npm,binary,isolated_env):
    local = list(cases())
    cycles = list(repeated())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"workspace-update-"+str(i))
        if a != b:
            raise AssertionError((i,c,a,b))
        if b"EALLOWSCRIPTS" in a[2]:
            reason = ('--allow-scripts is not allowed in project-scoped installs. '
                      'Add the entries to the "allowScripts" field in package.json, or to .npmrc, instead.')
            error = {"error":{"code":"EALLOWSCRIPTS","summary":reason,"detail":""}}
            output = (json.dumps(error,indent=2)+"\n").encode() if "--json" in c.args else b""
            with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                fixture(c,Path(td),isolated_env)
                before = snapshot(Path(td))
            if a[0] != 1 or a[1] != output or before != a[3] or "project/pkg/c" in a[3] or any(
                    a[3][path][2]!=v.encode() for path,v in c.files.items()):
                raise AssertionError(("policy checked after mutation", c, a))
            return True
        return False

    def repeat(item):
        i,(serve,initial,steps) = item
        obs = sequence(npm,binary,isolated_env,"ws-"+str(i),serve,initial,steps)
        for _,_,_,state,_ in obs[3:]:
            for path,version in [("pkg/a","1.0.2"),("pkg/b","2.0.1"),("pkg/c","1.0.1")]:
                if json.loads(state["project/"+path+"/package.json"][2])["version"] != version:
                    raise AssertionError(("version lost",path,state))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        rejected = list(pool.map(compare,enumerate(local)))
        if sum(rejected)!=17:
            raise AssertionError(("expected 9 JSON and 8 plain policy refusals",sum(rejected)))
        list(pool.map(repeat,enumerate(cycles)))
    print(f"Workspace updates: {len(local)} local cases and {sum(len(s) for _,_,s in cycles)} repeat steps match.")
    check_registry_cases("workspace_update", list(registry()), npm, binary, isolated_env)
