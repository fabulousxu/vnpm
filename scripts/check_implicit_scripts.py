"""Lifecycle coverage of update-workspaces.js, version.js, init.js and patch.js.
All tarballs, commands and local registry responses are generated fixtures."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json

from check_cli import Case, worker_count
from check_patch_commit import edit
from check_install_patch import MODIFY
from check_install_registry import package, route
from check_ls import files
from check_reify import pair
from check_registry_cli import check_registry_cases
from check_workspace_update import command, sample
from check_rebuild_scripts import pkg, TRACE, META
from check_archive import package_bytes

CMDS=["version patch -w a","version patch -ws","init -y -w pkg/a","init -y -w pkg/c"]
WORKSPACE_FLAGS=[""," --foreground-scripts"," --strict-allow-scripts"," --dangerously-allow-all-scripts"," --ignore-scripts",
       " --install-strategy=linked"," --no-workspaces-update"," --strict-allow-scripts --allow-scripts=p",
       " --package-lock-only", " --dry-run"]

def workspace_fixture(cmd,flags="", policy=None, *, dep=True, child=None, ws=None, root=None, data=None, **kw):
    app={**(root or {})}
    if policy is not None:
        app["allowScripts"]=policy
    if dep:
        app["dependencies"]={"p":"file:p.tgz"}
    files=sample(root=app,a=ws)
    if dep:
        files["project/p.tgz"]=package_bytes(child or pkg("p",TRACE))
    files.update(data or {})
    return command(cmd+flags+" --no-audit",files,**kw)


def workspace_cases():
    for cmd,flags,policy in product(CMDS,WORKSPACE_FLAGS,[None,{"file:p.tgz":True},{"file:p.tgz":False},{"p@^1":True}]):
        yield workspace_fixture(cmd,flags,policy)
    for cmd,flags in product(CMDS,WORKSPACE_FLAGS):
        yield workspace_fixture(cmd,flags,dep=False,ws={"scripts":pkg("a",META)["scripts"]})
    for cmd,flags in product(CMDS,WORKSPACE_FLAGS):
        yield workspace_fixture(cmd,flags,dep=False,ws={"scripts":{"install":TRACE}},
                                root={"scripts":{"dependencies":TRACE}})
    for cmd,flags in product(CMDS,WORKSPACE_FLAGS):
        yield workspace_fixture(cmd,flags,policy={"file:p.tgz":False},data={"project/.npmrc":"allow-scripts=file:p.tgz\n"})


def mutated():
    for old, new in product([None,True,False],repeat=2):
        root = {"name":"app","version":"1.2.3","workspaces":["pkg/*"],"dependencies":{"p":"file:p.tgz"}}
        if new is not None:
            root["allowScripts"]={"file:p.tgz":new}
        update="echo '"+json.dumps(root)+"' > \"$INIT_CWD/package.json\""
        for event in ["preversion","version","postversion"]:
            for flags in [" --strict-allow-scripts"," --strict-allow-scripts --foreground-scripts"]:
                yield workspace_fixture("version patch -w a",flags,
                                        {"file:p.tgz":old} if old is not None else None,ws={"scripts":{event:update}})


FLAGS = ["", " --strict-allow-scripts", " --strict-allow-scripts --silent", " --strict-allow-scripts --foreground-scripts",
         " --dangerously-allow-all-scripts", " --ignore-scripts", " --strict-allow-scripts --dangerously-allow-all-scripts",
         " --dry-run", " --foreground-scripts", " --strict-allow-scripts --allow-scripts=p"," --allow-scripts=p"]
POLICIES = [None, {"p":True},{"p":False},{"p@^1":True}]

def patch_fixture(command, flags="", policy=None, *, scripts=None, app=None, initial=None, rc=None):
    pkg = package(scripts={"install":TRACE} if scripts is None else scripts)
    root = {"name":"app","version":"1.0.0","dependencies":{"p":"^1"}, **(app or {})}
    if policy is not None:
        root["allowScripts"]=policy
    if command=="rm p":
        root["patchedDependencies"]={"p":"patches/old.patch"}
    data=files({"":root})
    if command=="rm p":
        data["project/patches/old.patch"]=MODIFY
    else:
        data=edit({"test":"updated\n"},pkg,root=data)
    if initial:
        data.update(initial)
    if rc:
        data["project/.npmrc"]=rc+"\n"
    return Case("patch "+command+flags+" --json --no-audit",files=data,env={"UV_THREADPOOL_SIZE":"1"}),route(pkg)

def sample_cases():
    for cmd,policy,flags in product(["rm p","commit edit"],POLICIES,FLAGS):
        yield patch_fixture(cmd,flags,policy)


def patch_cases():
    yield from sample_cases()
    for cmd,policy,flags in product(["rm p","commit edit"],POLICIES,
                                     [" --strict-allow-scripts"," --strict-allow-scripts --silent",
                                      " --ignore-scripts"," --dangerously-allow-all-scripts"," --package-lock-only",
                                      " --strict-allow-scripts --dry-run", " --strict-allow-scripts --install-strategy=linked"]):
        initial={"project/patches/p@1.0.0.patch":"existing\n","project/node_modules/p/old":"before"}
        yield patch_fixture(cmd,flags,policy,initial=initial)
    for cmd,flags in product(["rm p","commit edit"],
                              [""," --strict-allow-scripts"," --strict-allow-scripts --foreground-scripts",
                               " --dangerously-allow-all-scripts", " --ignore-scripts"]):
        for policy in [None,{"p":False}]:
            yield patch_fixture(cmd,flags,policy,rc="allow-scripts=p")
            yield patch_fixture(cmd,flags,policy,app={"scripts":{"dependencies": TRACE}})
            yield patch_fixture(cmd,flags,policy,scripts={"preinstall":"echo fixture; exit 12"})
            yield patch_fixture(cmd,flags,policy,scripts={"prepare":TRACE})

    for cmd, flags in product(["rm p", "commit edit"],
                              [" --strict-allow-scripts", " --strict-allow-scripts --silent",
                               " --strict-allow-scripts --color=always"]):
        path = "project/patches/p@1.0.0.patch"
        c, serve = patch_fixture(cmd, flags, initial={path: "old\tpatch\r\n"})
        manifest = "project/package.json"
        original = json.loads(c.files[manifest])
        c.files[manifest] = json.dumps(original, indent="\t").replace("\n", "\r\n") + "\r\n"
        yield replace(c, executable=(path, manifest)), serve


def signaled():
    for cmd, policy, flags, event, signal in product(["rm p","commit edit"],[{"p":True}, {"p":False}],
                                    [" --strict-allow-scripts"," --strict-allow-scripts --foreground-scripts"],
                                    ["dependencies", "install"], ["TERM","PIPE"]):
        script="echo started > calls; kill -"+signal+" $$"
        root={"scripts":{event:script}} if event=="dependencies" else {"workspaces":["q"]}
        initial={} if event=="dependencies" else files({"q":{"name":"q","version":"1.0.0","scripts":{event:script}}})
        yield patch_fixture(cmd,flags,policy,app=root,initial=initial)


def check_implicit_scripts(npm, binary, isolated_env):
    standard = list(workspace_cases())
    changed = list(mutated())

    def compare(item):
        i, c = item
        a, b = pair(npm, binary, isolated_env, c, f"implicit-{i}")
        if a != b:
            raise AssertionError(("workspace scripts", i, c, a, b))
        if i >= len(standard):
            root = json.loads(c.files["project/package.json"])
            denied = "allowScripts" not in root
            if (bool(a[0]) != denied or (b"ESTRICTALLOWSCRIPTS" in b[2]) != denied or
                    "project/node_modules/p/calls" in b[3]):
                raise AssertionError(("wrong workspace policy snapshot", c, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(standard+changed)))
    print(f"Implicit updates: {len(standard)} CLI and {len(changed)} policy snapshot cases match.")
    check_registry_cases("patch_scripts", [*patch_cases(), *signaled()], npm, binary, isolated_env)
