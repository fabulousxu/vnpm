"""Global Arborist reify, shallow placement and top-level executable ownership.

All prefixes, including the default supplied in npm_config_prefix, are inside
a fresh isolated project fixture. Never invoke the host's installed npm.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import subprocess
import tempfile

from check_archive import package_bytes
from check_cli import fixture, snapshot, worker_count
from check_install_links import run_series
from check_install_registry import multiple, package, route
from check_ls import files
from check_reify import install, pair
from check_registry_cli import check_registry_cases
from test_ports import guard


DOS = "#!/bin/sh\r\nexit 0\n"
LIB = "prefix/lib/node_modules/"


def sample(name="p",bin=False):
    return {"name":name,"version":"1.0.0",**({"bin":{"run":"bin.js"}} if bin else {})}


def local(pkg):
    return {**files({"":pkg,"p":pkg}),"project/bin.js":DOS,"project/p/bin.js":DOS,
            "project/p.tgz":package_bytes(pkg,extra={"package/bin.js":DOS})}


def occupied(pkg):
    path = LIB+pkg["name"]+"/"
    return {path+"package.json":json.dumps(pkg),path+"bin.js":DOS,path+"extra":"previous"}


def plain_cases():
    for name in ["p","@s/p"]:
        pkg = sample(name)
        data = local(pkg)
        stale = {**occupied({**pkg,"version":"0.1.0"}),**occupied(sample("other")),
                 "prefix/lib/package.json":"bad", "prefix/lib/package-lock.json":"intentionally invalid",
                 LIB+".package-lock.json":"not used"}
        for command,prior in product(["i","i .","i ./p","i ./p.tgz","i ./p --install-links","rm",
                                      "rm "+name,"rm "+name+"@1","rm absent","i ./p --no-save",
                                      "i ./p --install-strategy=linked", "i ./p --no-package-lock",
                                      "i ./p --package-lock-only","i ./p.tgz --dry-run","up","up "+name,
                                      "up absent","prune","dedupe","find-dupes","ci","i missing",
                                      "i ./missing","i @","i ''","i ./p --allow-directory=none"],
                                     [{},stale]):
            yield install(command+" -g",{**data,**prior})
        for flag in ["--global","--location=global","--global --prefix=./out","--prefix=./out --location=global"]:
            yield install("i ./p "+flag,data)
    for command,prior in product(["rm","i","i .","up","rm missing","i bad@"],
                                  [{},{"project/package.json":"bad"},{"project/package.json":"{}"}]):
        yield install(command+" -g",prior)
    for command in ["i -g","i -g ./p","rm -g p","up -g","i ./p --location=global"]:
        yield install(command,local(sample()),text=True)
    for command,doc in product(["i -g","rm -g"],[{"name":None},{"name":False},{"name":"x y"},{"name":"@bad"}]):
        yield install(command,files({"":doc}))
    for cmd in ["i npm","i npm@1","i npm@latest --dry-run"]:
        yield install(cmd+" -g")
    for path in [".","./p","./@s/p"]:
        yield install("i -g "+path,files({path:{"name":"","version":"1.2.3"}}))


def bin_cases():
    for name in ["p","@s/p"]:
        pkg = sample(name,True)
        data = local(pkg)
        for cmd in ["i","i ./p","i ./p --install-links","i ./p.tgz","i ./p --no-bin-links",
                    "i ./p.tgz --no-bin-links","rm "+name,"rm "+name+" --no-bin-links",
                    "rb","rb "+name,"rb --no-bin-links"]:
            for prior in [{},occupied(pkg)]:
                yield install(cmd+" -g",{**data,**prior})
        for cmd in ["i ./p.tgz","i ./p","i ./p --force","i ./p --no-bin-links","rb","rb --force"]:
            prior = occupied(pkg) if cmd.startswith("rb") else {}
            for dest in ["file","../elsewhere","../lib/node_modules/"+name+"/other","../lib/node_modules/"+name+"/bin.js"]:
                old = {"prefix/bin/run":"user file"} if dest=="file" else {}
                links = {} if dest=="file" else {"prefix/bin/run":dest}
                yield install(cmd+" -g",{**data,**prior,**old},links=links)


def registry_cases():
    for name in ["p","@s/p"]:
        for bin in [{},{"bin":"bin.js"}]:
            pkg = package(name,**bin)
            old = occupied({**sample(name),"version":"0.7.0"})
            for cmd,prior in product(["i "+name,"i "+name+"@1", "up "+name, "up",
                                      "i "+name+" --install-strategy=linked","i "+name+" --no-bin-links"],[{},old]):
                yield install(cmd+" -g",prior),route(pkg)
    for kind in ["prod","optional","peer","nested"]:
        yield install("i p -g --maxsockets=1"),multiple(kind)
    for engines in [{"node":"*"},{"node":">=999"},{"npm":"^1"},{"npm":">=99"}]:
        for cmd in ["i npm","i npm@1 --force","i npm@2","i npm --dry-run","i npm@latest"]:
            yield install(cmd+" -g"),route(package("npm",engines=engines))


def series():
    for name in ["p","@s/p"]:
        for bin in [True,False]:
            yield local(sample(name,bin)), ["i ./p -g","i ./p -g","rm -g other","rm -g "+name,"i -g","rm -g"]


def check_install_global(npm,binary,isolated_env):
    cases = [*plain_cases(),*bin_cases(),*man_cases()]
    repeated = list(series())

    def check(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"global-"+str(i))
        if a!=b:
            raise AssertionError((i,c,a,b))

    def repeat(item):
        a,b = run_series(npm,binary,isolated_env,*item)
        if a!=b:
            raise AssertionError((item,a,b))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check,enumerate(cases)))
        list(pool.map(repeat,repeated))
    print(f"Global installs: {len(cases)} CLI cases and {sum(len(x[1]) for x in repeated)} repeated steps match.")
    check_registry_cases("install_global",list(registry_cases()),npm,binary,isolated_env)
    check_ownership(npm,binary,isolated_env)
    check_mixed(npm,binary,isolated_env)
    check_guards(npm,binary,isolated_env)

def check_ownership(npm,binary,isolated_env):
    # Arborist retires the old package's declared bin path unconditionally,
    # even when the occupant is a user's file or a different package's link.
    key = "prefix/bin/run"
    count = 0
    for name,foreign in product(["p","@s/p"],["","../outside","../lib/node_modules/p2/bin.js"]):
        data = {**occupied(sample(name,True)),"prefix/outside":"unchanged"}
        if not foreign:
            data[key] = "personal"
        links = {key:foreign} if foreign else {}
        want = ("link",foreign) if foreign else ("file",0o644,b"personal")
        case = install("rm -g "+name,data,links=links)
        a,b = pair(npm,binary,isolated_env,case,"global-retire-"+str(count))
        if (a[0] or a[:3]!=b[:3] or key in a[3] or LIB+name in a[3] or
                b[3]!={**a[3],key:want} or a[3].get("prefix/outside")!=("file",0o644,b"unchanged")):
            raise AssertionError(("global bin ownership",case,a,b))
        count += 1
    print(f"Global uninstall: {count} ownership differences checked (vnpm preserves foreign bins).")

def simultaneous():
    p = sample("p",True)
    for name,bin in product(["q","@s/q"],[{"run":"bin.js"},{"run-q":"bin.js"}]):
        q = {**sample(name),"bin":bin}
        data = {**local(p),**files({"q":q}),"project/q/bin.js":DOS,
                "project/q.tgz":package_bytes(q,extra={"package/bin.js":DOS})}
        for cmd in ["i ./q ./p","i ./p ./q","i ./p.tgz ./q","i ./q.tgz ./p.tgz",
                    "i ./p ./q --no-bin-links","rm p "+name,"rb"]:
            for prior in [{},{**occupied(p),**occupied(q)}]:
                case = install(cmd+" -g",{**data,**prior})
                # A conflict in the second build group makes npm leave a
                # directory and, on a clean install, a dangling link.
                if cmd=="i ./p.tgz ./q" and "run" in bin:
                    yield case, "rollback" if prior else "dangling"
                else:
                    yield case, ""
    for old in [{},occupied(sample("p",False)),occupied(p)]:
        data = {**local(p),**old,"prefix/lib/node_modules/other/package.json":json.dumps(sample("other",True))}
        for cmd in ["i ./p --force","i ./p.tgz --force","rb --force","rb p --force","rm p --force",
                    "i ./p.tgz --no-bin-links --force"]:
            case = install(cmd+" -g",{**data,"prefix/bin/run":"mine"})
            protected = old==occupied(p) and cmd in ["rm p --force","i ./p.tgz --no-bin-links --force"]
            yield case, "preserve" if protected else ""


def check_mixed(npm,binary,isolated_env):
    def check(item):
        i,(case,kind) = item
        a,b = pair(npm,binary,isolated_env,case,"global-mixed-"+str(i))
        if not kind:
            if a!=b:
                raise AssertionError((i,case,a,b))
            return
        if kind=="preserve":
            if (a[0] or a[:3]!=b[:3] or "prefix/bin/run" in a[3] or
                    b[3]!={**a[3],"prefix/bin/run":("file",0o644,b"mine")}):
                raise AssertionError((i,case,a,b))
            return
        left = {"prefix/bin":("dir",)}
        if kind=="dangling":
            left["prefix/bin/run"] = ("link","../lib/node_modules/p/bin.js")
        if (a[0]!=1 or b"EEXIST" not in a[2] or a[:3]!=b[:3] or "prefix/bin" in b[3] or
                a[3]!={**b[3],**left} or (LIB+"p" in b[3])!=(kind=="rollback")):
            raise AssertionError((i,case,a,b))

    cases = list(simultaneous())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check,enumerate(cases)))
    count = sum(bool(kind) for _,kind in cases)
    print(f"Global mixed bins: {len(cases)-count} match and {count} ownership or rollback differences checked.")


def man_cases():
    for name in ["p","@s/p"]:
        for man in ["bin/p.1",["bin/p.1"],["doc/v.3.gz"],["p.1","invalid"],["p.1","doc/v.3.gz"]]:
            data = occupied({**sample(name),"man":man})
            for links in [{},{"prefix/share/man/man1/p.1":"../../../lib/node_modules/"+name+"/bin/p.1",
                             "prefix/share/man/man3/v.3.gz":"../../../lib/node_modules/"+name+"/doc/v.3.gz"}]:
                yield install("rm -g "+name,data,links=links)

def check_guards(npm,binary,isolated_env):
    outside = {"outside/keep":"unchanged","outside/bin.js":DOS}
    data = {**local(sample("p",True)),**outside}
    foreign = {**outside,"outside/package.json":json.dumps(sample("p",True))}
    cases = [
        (install("i -g ./p",data,links={"prefix/lib":"../outside"}),b"EINSTALL"),
        (install("i -g ./p",data,links={"prefix/lib/node_modules":"../../outside"}),b"EINSTALL"),
        (install("i -g ./p",data,links={"prefix/bin":"../outside"},dirs=("prefix/lib",)),b"EINSTALL"),
        (install("i -g ./p --force",{**data,"prefix/bin/run/keep":"keep"},dirs=("prefix/lib",)),b"EEXIST"),
        (install("i -g ./p",{**files({"p":sample("p",True)}),**outside},
                 links={"project/p/bin.js":"../../outside/bin.js"},dirs=("prefix/lib",)),b"EINSTALL"),
        (install("rb -g",foreign,links={LIB+"p":"../../../outside"}),b"EINSTALL"),
        (install("rm -g p",{**outside,**occupied({**sample(),"man":["keep.1"]})},
                 links={"prefix/share":"../outside"}),b"EINSTALL"),
    ]
    for c,code in cases:
        with tempfile.TemporaryDirectory(dir=npm.parent) as name:
            root = Path(name)
            cwd,env = fixture(c,root,isolated_env)
            before = snapshot(root)
            r = subprocess.run(guard([],[binary,*shlex.split(c.args)]),cwd=cwd,env=env,
                               timeout=40,capture_output=True)
            if r.returncode!=1 or code not in r.stderr or before!=snapshot(root):
                raise AssertionError(("unsafe global path",c,r,before,snapshot(root)))
    print(f"Global guards: {len(cases)} vnpm-only unsafe targets rejected without changes.")
