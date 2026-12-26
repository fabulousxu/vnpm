"""lib/utils/update-workspaces.js and test/lib/commands/{version,init}.js.

Run template writes, member version changes and Arborist reification together.
Each comparison includes project files, hidden locks, modes and link targets.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_init import workspace_init_cases
from check_install_registry import route
from check_ls import files
from check_patch_cycle import sequence
from check_pkg import workspaces
from check_prompt import dialogue
from check_registry_cli import check_registry_cases
from check_reify import pair
from reference import REVISION, SOURCE, reference_command
from script_sequence import sequence as offline_sequence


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


def check_workspace_versions(npm, binary, isolated_env):
    # test/lib/commands/version.js checks the first four output lines and
    # the complete lockfile, both with and without root dependencies.
    path = "tap-snapshots/test/lib/commands/version.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
    # Each TAP template literal adds an outer newline on each side of
    # the file. Preserve the lockfile's own final newline.
    entries = re.findall(
        rb"^exports\[`test/lib/commands/version\.js TAP empty versions workspaces "
        rb"with one arg, all workspaces([^`]*) > must match snapshot 1`\] = `\n([^`]+)\n`$", raw, re.M)
    if [title for title, _ in entries] != [b"", b", saves package.json"]:
        raise AssertionError(("unexpected workspace version snapshots", entries))
    members = ["workspace-a", "workspace-b"]
    for title, lock in entries:
        root = {"name": "workspaces-test", "version": "1.0.0", "workspaces": members}
        if title:
            root["dependencies"] = {name: "^1.0.0" for name in members}
        data = files({name: {"name": name, "version": "1.0.0"} for name in members})
        data["project/package.json"] = json.dumps(root, indent=2)
        c = command("version major --workspaces" + (" --save" if title else ""), data, text=True)
        a, b = pair(npm, binary, isolated_env, c, "workspace-major-" + str(bool(title)))
        if title:
            root["dependencies"] = {name: "^2.0.0" for name in members}
        if (a != b or a[0] or not a[1].startswith(b"workspace-a\nv2.0.0\nworkspace-b\nv2.0.0\n")
                or a[3]["project/package-lock.json"][2] != lock
                or json.loads(a[3]["project/package.json"][2]) != root):
            raise AssertionError(("workspace version", title, a, b))
    print("Workspace version: both upstream lockfile snapshots and CLI outputs match.")


def check_installed_init(npm, binary, isolated_env):
    # Install the local initializer via a workspace link before invoking it
    # from fresh directories. Both scripts are controlled by this fixture.
    create = {"version": "1.0.0", "name": "@npmcli/create", "bin": {"init-create": "index.js"}}
    marker = """#!/usr/bin/env node
require('fs').writeFileSync('npm-init-test-success', '')
console.log('init-create ran')
"""
    partial = """#!/usr/bin/env node
const fs = require('fs')
fs.writeFileSync('attempt', '')
if (require('path').basename(process.cwd()) === 'c') fs.writeFileSync('package.json', '{"name":"c"}')
"""
    for ws, args, program in [("test/workspace-init-a", "-w test/workspace-init-b", marker),
                              ("b", "-w a -w c", partial)]:
        root = {"name": "init-ws-test", "dependencies": {"@npmcli/create": "1.0.0"}, "workspaces": [ws]}
        data = files({"": root, ws: create})
        data[f"project/{ws}/index.js"] = program
        installed, initialized = offline_sequence(
            npm, binary, isolated_env, "workspace-init-" + Path(ws).name, command("init", data),
            ["install", "init @npmcli " + args])
        if installed[3]["project/node_modules/.bin/init-create"] != ("link", "../@npmcli/create/index.js"):
            raise AssertionError(("missing workspace initializer", installed))
        state = initialized[3]
        if program == marker:
            if (initialized[1] != b"init-create ran\n"
                    or state["project/test/workspace-init-b/npm-init-test-success"][0] != "file"):
                raise AssertionError(("initializer did not run in new workspace", initialized))
        else:
            # The external initializer branch registers only directories
            # containing a manifest. Classic init additionally reifies them.
            if (any(state[f"project/{name}/attempt"][0] != "file" for name in ["a", "c"])
                    or "project/a/package.json" in state
                    or json.loads(state["project/c/package.json"][2]) != {"name": "c"}
                    or json.loads(state["project/package.json"][2])["workspaces"] != ["b", "c"]
                    or "a" in json.loads(state["project/package-lock.json"][2])["packages"]):
                raise AssertionError(("partial workspace initialization", initialized))
    print("Workspace initializer: 2 install/init cycles match, including links and new workspace files.")


def check_workspace_policy(npm, binary, isolated_env):
    # test/lib/commands/init.js: validate before the first write, then
    # resolve again only if the root was initialized and an update follows.
    for include, invalid in product([False, True], repeat=2):
        policy = {"native@^1": True} if invalid else {"native": True}
        data = files({"": {"name": "project", "version": "1.0.0", "allowScripts": policy}})
        if not invalid:
            data["project/.npmrc"] = "allow-scripts=other\n"
        extra = " --include-workspace-root" if include else ""
        c = command("init -y -w packages/a --strict-allow-scripts" + extra, data)
        a, b = pair(npm, binary, isolated_env, c, f"workspace-policy-{include}-{invalid}")
        warning = b'ignoring "native@^1"' if invalid else b"package.json declares its own allowScripts field"
        if a != b or a[0] or a[2].count(warning) != (2 if include else 1):
            raise AssertionError(("root policy warnings", c, a, b))
    print("Workspace policy: 4 preflight and root reload cases match.")


def check_interactive_workspaces(npm, binary, isolated_env):
    def compare(args, data, answers):
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"
            for program in (reference_command(npm, args), [binary]):
                root.mkdir()
                cwd, env = fixture(Case(args, files=data), root, isolated_env)
                result = dialogue([*program, *args], cwd, env, answers(cwd))
                results.append((*result, snapshot(root)))
                shutil.rmtree(root)
        a, b = results
        if a != b or a[0]:
            raise AssertionError(("interactive workspace init", args, a, b))
        return a

    # "init template - bad package.json": declining the first template and
    # accepting the second produces the same missing-manifest boundary.
    data = files({"": {"name": "top-level", "workspaces": ["b"]}, "b": {"name": "b"}})
    defaults = [""] * 10
    _, out, err, state = compare(["init", "-w", "a", "-w", "c", "--json"], data,
                                 lambda _: defaults + ["no"] + defaults + ["yes"])
    packages = json.loads(state["project/package-lock.json"][2])["packages"]
    if (err or b"Aborted." not in out or "project/a/package.json" in state
            or json.loads(state["project/package.json"][2])["workspaces"] != ["b", "c"]
            or "a" in packages or "node_modules/a" in packages
            or packages["c"]["version"] != "1.0.0" or packages["node_modules/c"]["resolved"] != "c"):
        raise AssertionError(("cancelled workspace", out, err, state))

    # The original mock writes allowScripts from the root template. Here
    # dialogue waits for a member prompt before resuming this iterator,
    # giving us a deterministic point after the root write and before reify.
    for save in ["yes", "no"]:
        def after_root(cwd):
            yield from defaults
            yield "yes"
            yield ""
            path = cwd / "package.json"
            pkg = json.loads(path.read_bytes())
            if pkg.get("version") != "1.0.0" or "allowScripts" in pkg:
                raise AssertionError(("unexpected root template", pkg))
            pkg["allowScripts"] = {"native": True}
            path.write_text(json.dumps(pkg, indent=2) + "\n")
            yield from defaults[1:]
            yield save

        args = ["init", "-w", "packages/a", "--json", "--include-workspace-root", "--strict-allow-scripts"]
        data = {"project/package.json": "{}\n", "project/.npmrc": "allow-scripts=other\n"}
        _, out, err, state = compare(args, data, after_root)
        updated = save == "yes"
        if (err.count(b"package.json declares its own allowScripts field") != int(updated)
                or ("project/package-lock.json" in state) != updated
                or ("project/packages/a/package.json" in state) != updated
                or json.loads(state["project/package.json"][2])["allowScripts"] != {"native": True}):
            raise AssertionError(("new root policy", save, out, err, state))
    print("Interactive workspaces: partial registration and both new root policy cases match.")


def check_workspace_update(npm,binary,isolated_env):
    check_workspace_versions(npm, binary, isolated_env)
    check_installed_init(npm, binary, isolated_env)
    check_workspace_policy(npm, binary, isolated_env)
    check_interactive_workspaces(npm, binary, isolated_env)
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
