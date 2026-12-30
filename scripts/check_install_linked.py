"""Exercise Arborist linked reification on real trees, locks and bins.

See test/arborist/reify.js and test/isolated-mode.js in
workspaces/arborist. Run the npm CLI only from the isolated export.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

from check_cli import fixture, snapshot, worker_count
from check_install_cli import with_lock
from check_install_global import local, sample, DOS
from check_install_patch import project, MODIFY, DRIFT
from check_install_registry import lock, package, route, multiple, integrity
from check_isolated import declare
from check_ls import files
from check_patch_cycle import sequence
from check_reify import install, pair
from check_registry_cli import check_registry_cases, pair as registry_pair
from test_ports import guard


FLAG = " --install-strategy=linked"
APP = sample("app")
NM = "project/node_modules/"


def iso(cmd,data=None,**kw):
    return install(cmd+FLAG,data,**kw)


def local_lock(pkg):
    data = local(pkg)
    name = pkg["name"]
    root = {**APP,"dependencies":{name:"file:p.tgz"}}
    dep = {k:v for k,v in pkg.items() if k!="name"}
    dep.update(resolved="file:p.tgz",integrity=integrity(data["project/p.tgz"]))
    return with_lock({**data,**files({"":root})},{**APP,"lockfileVersion":3,"requires":True,
        "packages":{"":root,"node_modules/"+name:dep}})


def plain_cases():
    for name,bin in product(["p","@s/p"],[False,True]):
        pkg = sample(name,bin)
        data = {**local(pkg),**files({"":APP})}
        for arg,flags in product(["./p","./p.tgz"], [""," -D"," -O"," --save-peer"," --no-save",
                " --install-links"," --dry-run"," --package-lock-only"," --no-bin-links",
                " --lockfile-version=2"," -D --omit=dev"," -O --omit=optional"," --no-package-lock"]):
            yield iso("i "+arg+flags,data)
        for arg in ["./p","./p.tgz","alias@file:p.tgz","./p.tgz -B", "./p --install-links"]:
            yield iso("i "+arg+" --long",data,text=True)
        for cmd in ["i","i --no-save","i --dry-run","i --package-lock-only","up","rm "+name,
                    "ci","ci --package-lock-only","ci --dry-run","prune","dedupe","find-dupes"]:
            yield iso(cmd,local_lock(pkg))
    for cmd in ["i","i ./missing","i not-cached","i ./p","i ./p.tgz","i --no-save",
                "rm p","prune","ci","i ./p --allow-directory=none","i ./p.tgz --allow-file=none"]:
        for data in [{},local(sample()),files({"":APP})]:
            yield iso(cmd,data)


def workspace_cases():
    for declared,reference in product([True,False],["none","local","store","both"]):
        root = {**APP,"workspaces":["packages/*"]}
        if declared:
            root["dependencies"] = {"a":"*"}
        links = {}
        if reference in ("local","both"):
            links["@s/b"] = "*"
        if reference in ("store","both"):
            links["p"] = "file:../../p.tgz"
        a = {**sample("a"),"dependencies":links}
        data = {**files({"":root,"packages/a":a,"packages/b":sample("@s/b",True)}),
                "project/packages/b/bin.js":DOS,"project/p.tgz":local(sample("p",True))["project/p.tgz"]}
        for cmd in ["i","i --dry-run","i --no-workspaces","i --workspaces","i -w a","i -w @s/b",
                    "i -w a --include-workspace-root","i ./p.tgz","i -w @s/b ./p.tgz","rm p -w a"]:
            yield iso(cmd,data)


def proxy_cases():
    # createIsolatedTree: a workspace may be its own legacy peer, or an
    # external optional dependency of a tarball. Check the real symlinks
    # and hidden lock as well as the reports for preview-only modes.
    both = (False, True)
    fields = ("peerDependencies", "optionalPeer", "optionalDependencies", "dependencies", "meta")
    for legacy, field, direct, source, flags, name in product(
            both, fields, both, ("w", "p"), ("", " --omit optional", " --dry-run", " --package-lock-only"),
            ("w", "@s/w")):
        deps = {"p": "file:p.tgz", **({name: "*"} if direct else {})}
        root = {**APP, "workspaces": ["packages/*"], "dependencies": deps}
        p, w = sample("p"), sample(name)
        declare(w if source == "w" else p, name, field)
        data = {**files({"": root, "packages/w": w}), "project/p.tgz": local(p)["project/p.tgz"]}
        yield iso("i --offline" + flags + (" --legacy-peer-deps" if legacy else ""), data)


def scoped_project(field, source, direct):
    # Diff.calculate traverses physical edges and the existing inventory.
    # Only an undeclared workspace gets a synthetic actual link on a
    # clean checkout. Its dependency q makes selection visible on disk.
    deps = {"p": "file:p.tgz", **({"b": "*"} if direct else {})}
    root = {**APP, "workspaces": ["packages/*"], "dependencies": deps}
    a = {**sample("a"), "dependencies": {"p": "file:../../p.tgz"}}
    b = {**sample("b"), "dependencies": {"q": "file:../../q.tgz"}}
    p = sample("p")
    declare({"p": p, "a": a, "root": root}[source], "b", field)
    return {**files({"": root, "packages/a": a, "packages/b": b}),
            "project/p.tgz": local(p)["project/p.tgz"],
            "project/q.tgz": local(sample("q"))["project/p.tgz"]}


def scoped_cases():
    both = (False, True)
    fields = ("peerDependencies", "optionalPeer", "optionalDependencies", "dependencies", "meta")
    selectors = ("", " --omit optional -w a", " -w a", " -w b", " -w a --include-workspace-root",
                 " --no-workspaces")
    for legacy, field, source, direct, selector in product(both, fields, ("a", "p", "root"), both, selectors):
        args = "i --offline" + selector + (" --legacy-peer-deps" if legacy else "")
        yield iso(args, scoped_project(field, source, direct))


def scoped_sequences():
    paths = [
        ["i -w a", "i -w b", "i -w a --omit optional", "i -w a --include-workspace-root", "i"],
        ["i --package-lock-only", "ci -w a", "ci -w a --omit optional", "ci -w b", "ci"],
        ["i", "i -w b", "i -w a", "i -w a --omit optional", "i --no-workspaces"],
    ]
    both = (False, True)
    fields = ("optionalDependencies", "optionalPeer", "dependencies")
    for legacy, field, source, direct, path in product(both, fields, ("p", "a"), both, paths):
        args = " --offline" + FLAG + (" --legacy-peer-deps" if legacy else "")
        initial = iso("i", scoped_project(field, source, direct))
        yield route(), initial, [(cmd + args, None) for cmd in path]


def sweep_cases():
    stale = {NM+"a/package.json":"{}", NM+"a/sub/file":"old",NM+"@s/x/package.json":"{}",
             NM+"user-dir/keep":"not a package",NM+".hidden/package.json":"{}",
             NM+".store/p@1-old/node_modules/p/package.json":"{}",
             NM+".store/@other/q@2-old/node_modules/q/package.json":"{}",
             "outside/package.json":"{}", "project/temp/readme":"user"}
    links = {NM+"old":"../temp",NM+"outsider":"../../outside",NM+"@s/dead":"../../deleted",
             NM+".bin/old":"../a/file",NM+".bin/dangling":"../unknown/cli",NM+".bin/stale.cmd":"../old"}
    for cmd in ["i","i --no-save","i --dry-run","i --package-lock-only","i --no-bin-links",
                "up","ci","ci --dry-run","ci --package-lock-only","rm p","prune","dedupe"]:
        for data in [files({"":APP}),local_lock(sample("p",True))]:
            yield iso(cmd,{**data,**stale},links=links)


def cases():
    yield from plain_cases()
    yield from workspace_cases()
    yield from sweep_cases()


def registries():
    for name in ["p","@s/p"]:
        for pkg in [package(name),package(name,bin={"go":"bin.js"})]:
            for cmd in ["i "+name,"i "+name+" --dry-run","i "+name+" -D","i "+name+" -O",
                        "i "+name+" --no-bin-links","i "+name+" --omit-lockfile-registry-resolved",
                        "i alias@npm:"+name,"i "+name+" --no-save","i "+name+" --package-lock-only"]:
                yield iso(cmd,files({"":APP})),route(pkg)
            for cmd in ["i","ci","up","prune","rm "+name]:
                yield iso(cmd,lock(pkg=pkg)),route(pkg)
    for kind,flags in product(["prod","nested","optional","peer"],
                              [""," --dry-run"," --omit=optional"," --omit=peer"]):
        yield iso("i p --maxsockets=1"+flags,files({"":APP})),multiple(kind)
    for text,cmd in product([MODIFY,DRIFT],["i","i --ignore-patch-failures","i --dry-run"]):
        yield iso(cmd,project(text)),route()

def damage(cwd):
    target = cwd/"node_modules/p"
    target.unlink()
    other = cwd/"node_modules/.store/wrong/node_modules/p"
    other.mkdir(parents=True)
    (other/"package.json").write_text(json.dumps(sample()))
    target.symlink_to(".store/wrong/node_modules/p")


def no_bin(cwd):
    (cwd/"node_modules/.bin/run").unlink()


def sequences():
    for name in ["p","@s/p"]:
        pkg = sample(name,True)
        data = {**local(pkg),**files({"":APP})}
        for arg in ["./p","./p.tgz",name]:
            cmds = ["i "+arg+FLAG,"i"+FLAG,"ci"+FLAG,"i"+FLAG,"rm "+name+FLAG,"i"+FLAG]
            yield route(package(name,bin={"run":"bin.js"})),iso("i",data),[(cmd,None) for cmd in cmds]
        cmds = ["i ./p.tgz","i"+FLAG,"i","i"+FLAG,"i ./p"+FLAG,"i ./p.tgz"+FLAG,"rm "+name+FLAG]
        yield route(),iso("i",data),[(cmd,None) for cmd in cmds]
    yield route(),iso("i",local_lock(sample("p",True))),[
        ("i"+FLAG,None),("i"+FLAG,damage),("i"+FLAG,no_bin),("i"+FLAG,None)]
    for kind in ["prod","peer","optional","nested"]:
        cmds = ["i p","i","ci","rm p","prune"]
        yield multiple(kind),iso("i",files({"":APP})),[(cmd+FLAG+" --maxsockets=1",None) for cmd in cmds]
    yield route(),iso("i",project(MODIFY)),[(cmd+FLAG,None) for cmd in ["i","i","ci","prune"]]


def lock_sequences():
    # Exercise shrinkwrap.js "hidden lockfile only used if up to date"
    # through reify. A cached layout exposes the .store child to diff.js,
    # whereas scanning the physical links does not. Set the directory times
    # as well: the two installers create these directories in different orders.
    def prepare(mode):
        def action(cwd):
            modules = cwd / "node_modules"
            hidden = modules / ".package-lock.json"
            epoch = 1_612_345_678_000_000_000
            if mode == "missing":
                hidden.unlink()
                return
            for directory in [modules, *modules.rglob("*")]:
                if not directory.is_symlink() and directory.is_dir():
                    os.utime(directory, ns=(epoch, epoch))
            modified = epoch if mode == "fresh" else epoch - 1_000_000_000
            os.utime(hidden, ns=(modified, modified))
        return action

    for name in ["p", "@s/p"]:
        data = {**local(sample(name, True)), **files({"": APP})}
        for mode in ["fresh", "stale", "missing", "refresh"]:
            steps = [("i ./p.tgz", None), ("i" + FLAG, None)]
            if mode == "refresh":
                steps.extend([("i" + FLAG, prepare(mode)), ("i", None)])
            else:
                steps.append(("i", prepare(mode)))
            yield mode, route(), iso("i", data), steps


def more_local():
    for name,kind in product(["p","@s/p"], ["dependencies","devDependencies","optionalDependencies"]):
        pkg = sample(name,True)
        root = {**APP,kind:{name:"file:p.tgz"}}
        for extra in [{},{"bundleDependencies":[name]}]:
            data = {**local(pkg),**files({"":{**root,**extra}})}
            for cmd in ["i","i --omit=dev","i --omit=optional","i --dry-run"]:
                yield iso(cmd,data)
    for dep in ["file:../outside","file:local"]:
        child = "outside" if dep.endswith("outside") else "project/local"
        root = {**APP,"dependencies":{"p":dep}}
        for cmd in ["i","i --dry-run","rm p"]:
            yield iso(cmd,{**files({"":root}),child+"/package.json":json.dumps(sample())})
    for flags in [""," --package-lock-only"," --no-save"," --dry-run"," --no-package-lock"]:
        for cmd in ["i", "ci"]:
            yield iso(cmd+flags,{**local_lock(sample()),"project/yarn.lock":"# yarn lockfile v1\n"})
    work = {**APP,"workspaces":["w/*"]}
    data = files({"":work,"w/a":sample("a"),"w/b":sample("b"),"node_modules/old":sample("old"),
                  "w/a/node_modules/old":sample("old"),"w/b/node_modules/old":sample("old")})
    for flags in [""," -w a"," -w b"," --include-workspace-root -w b"," --workspaces"," --no-workspaces"]:
        yield iso("i"+flags,data)


def more_registry():
    for cmd in ["i p","i alias@npm:p","i p --allow-remote=none","i p --allow-remote=root",
                "i {URL}p/-/p.tgz --allow-remote=root","i {URL}p/-/p.tgz --allow-remote=none"]:
        yield iso(cmd,files({"":APP})),route()
    for kind in ["dependencies","optionalDependencies"]:
        for status in [404,500]:
            for data in [lock(kind=kind),files({"":{**APP,kind:{"p":"1"}}})]:
                yield iso("i",data),route(status=status)
    for alg,flags in product(["sha1",None,"sha512"], [""," --no-save"," --prefer-online"]):
        yield iso("i p"+flags,files({"":APP})),route(alg=alg,tar_cache="max-age=60")
        yield iso("i"+flags,lock(alg=alg,url=None)),route(alg=alg)
    for opt in [{"os":["!linux"]},{"deprecated":"test notice"},{"bin":{"p":"../../bin.js"}},
                {"scripts":{"install":"exit 1"}}]:
        for flags in [""," -O"]:
            yield iso("i p"+flags,files({"":APP})),route(package(**opt))

def integrity_cases(npm,binary,isolated_env):
    for cmd,data in [("i p",files({"":APP})),("i",lock()),("ci",lock())]:
        item = ("bad-"+cmd,(iso(cmd,data),route(bad=True)))
        a,b = registry_pair("install_linked",item,npm,binary,isolated_env)
        installed = [json.loads(v[2]) for k,v in a[3].items() if k.startswith(NM+".store/") and
                     k.endswith("node_modules/p/package.json")]
        req = "/p/-/p-1.0.0.tgz"
        expected = (["/p"] if cmd=="i p" else [])+[req]
        if (a[0] != 0 or b[0] != 1 or b"EINTEGRITY" not in b[2] or
                [r[1] for r in a[4]] != expected or [r[1] for r in b[4]] != expected+[req] or
                a[4] != b[4][:-1] or b[4][-1] != a[4][-1] or
                len(installed) != 1 or installed[0].get("test")!="another" or
                any(k.startswith(("cache/_cacache","project/node_modules")) for k in b[3]) or
                any(b[3][k][2]!=v.replace("{URL}","http://"+a[4][0][2]["host"]+"/").encode() for k,v in data.items()) or
                (cmd=="i p" and "project/package-lock.json" in b[3])):
            raise AssertionError((cmd,"isolated extraction must check logical digest",a,b))
    print("Linked integrity: three upstream digest mismatches independently rejected before publication.")


def protections(npm,binary,isolated_env):
    # Deliberately unsafe directory layout. No automatic cleanup is allowed
    # through any of these links, even when the target has a package.json.
    data = {**files({"":APP,"p":sample()}),"outside/data":"immutable",
            "outside/x/package.json":"{}","outside/x/sentinel":"untouched",
            NM+"old/package.json":"{}"}
    for name in [".store",".store/@s",".bin","@s"]:
        rel = "../"*(name.count("/")+2)+"outside"
        case = iso("i ./p",data,links={NM+name:rel})
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td)
            cwd,env = fixture(case,root,isolated_env)
            before = snapshot(root)
            proc = subprocess.run(guard([],[binary,*shlex.split(case.args)]),cwd=cwd,env=env,
                                  capture_output=True,timeout=40)
            if proc.returncode!=1 or b"EINSTALL" not in proc.stderr or before!=snapshot(root):
                raise AssertionError(("unsafe sweep",case,proc,before,snapshot(root)))
    for rel in [".store/note",".bin/foreign"]:
        target = NM+rel
        case = iso("i",{**files({"":APP}),target:"preserve"})
        a,b = pair(npm,binary,isolated_env,case,"foreign-"+rel)
        if (a[0] or a[:3]!=b[:3] or target in a[3] or b[3].get(target)!=("file",0o644,b"preserve") or
                a[3]!={k:v for k,v in b[3].items() if k!=target}):
            raise AssertionError(("unmanaged regular file",a,b))
    print("Linked sweep: four unsafe parent links rejected, two foreign regular files preserved.")


def check_install_linked(npm,binary,isolated_env):
    existing = [*cases(), *more_local()]
    local_cases = [*existing, *proxy_cases(), *scoped_cases()]
    series = [*sequences(), *scoped_sequences()]

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"linked-"+str(i))
        if a != b or (i >= len(existing) and a[0] != 0):
            raise AssertionError((i,c,a,b))

    def consecutive(item):
        i,(serve,initial,steps) = item
        sequence(npm,binary,isolated_env,"linked-"+str(i),serve,initial,steps)

    def check_lock(item):
        i, (mode, serve, initial, steps) = item
        title = f"linked-hidden-{mode}-{i}"
        out = sequence(npm, binary, isolated_env, title, serve, initial, steps)
        summary = json.loads(out[-1][1])
        removed = 1 if mode in ("fresh", "refresh") else 0
        if (summary["changed"], summary["removed"]) != (1, removed):
            raise AssertionError((title, summary))

    locks = list(lock_sequences())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local_cases)))
        list(pool.map(consecutive,enumerate(series)))
        list(pool.map(check_lock, enumerate(locks)))
    print(f"Linked install: {len(local_cases)} offline cases and {sum(len(s[2]) for s in series)} repeated steps match.")
    print(f"Linked hidden locks: {len(locks)} transitions and {sum(len(s[3]) for s in locks)} steps match.")
    check_registry_cases("install_linked",[*registries(),*more_registry()],npm,binary,isolated_env)
    integrity_cases(npm,binary,isolated_env)
    protections(npm,binary,isolated_env)
