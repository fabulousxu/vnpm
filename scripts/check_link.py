"""Compare both phases of lib/commands/link.js in an isolated global prefix.

Covers test/lib/commands/link.js bare and explicit targets, --workspace --save,
existing global packages, hash characters, pruning and --global rejection.
"""
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import tempfile

from check_cli import worker_count, fixture, snapshot
from check_install_global import LIB, DOS, local, occupied, sample
from check_install_links import run_series
from check_install_registry import package, route, multiple
from check_ls import files
from check_registry_cli import check_registry_cases
from check_reify import install, pair


APP = sample("app")
LIBDIR = ("prefix/lib",)


def bare():
    for name in ["app","@scope/app"]:
        for bins in [True,False]:
            pkg = sample(name,bins)
            data = local(pkg)
            for cmd in ["link","link .","link ''","link --install-links","link -g",
                        "link --location=global","link --no-bin-links","link --package-lock-only",
                        "link --no-save","link --allow-directory=none","link --dry-run"]:
                for old in [{},occupied(pkg)]:
                    yield install(cmd,{**old,**data})
    for data in [{},{"project/package.json":"bad"}, files({"":{}}),files({"":APP})]:
        yield install("link",data)
        yield install("link .", data, text=True)
    for name in ["a#b","a b","leading-@scope"]:
        yield install("link",files({name:APP}),cwd="project/"+name)


def forward():
    for name in ["p","@s/p"]:
        for bins in [True,False]:
            pkg = sample(name,bins)
            data = {**local(pkg),**files({"":APP})}
            for flag in ["","--no-save","--save","--save-exact","-D","-P","-O","--save-peer",
                         "--save-peer --save-optional","--package-lock-only","--install-links",
                         "--dry-run","--no-bin-links","--allow-directory=none","--no-package-lock"]:
                for arg,old in [(name,occupied(pkg)),("./p",{})]:
                    yield install("link "+arg+" "+flag,{**data,**old},dirs=LIBDIR)
            for arg in [name+"@2",name+"@beta",name+"@^1",name+" "+name,
                        "./p","file:./p","./p.tgz",name+"@file:./p","./missing"]:
                yield install("link "+arg,{**data,**occupied(pkg)},dirs=LIBDIR)
            for arg in [name,name+" --save",name+" --dry-run",name+" --install-links"]:
                yield install("link "+arg,data,links={LIB+name:("../" if name.startswith("@") else "")+"../../../project/p"})
            for cmd in ["link "+name,"link ./p","link . ./p"]:
                yield install(cmd,data)
                yield install(cmd,{**data,**occupied(pkg)},text=True)
    pkg = sample()
    for prior in [{},files({"node_modules/extra":sample("extra")}),
                  files({"node_modules/p":{**pkg,"version":"2.0.0"},"node_modules/x":sample("x")})]:
        for cmd in ["link p","link p --save","link p --no-save"]:
            yield install(cmd,{**files({"":APP}),**occupied(pkg),**prior})
    for cmd in ["link p","link @@invalid","link @","link ./p","link ./p.tgz",
                "link ./missing","link ./p --dry-run","link ./p --package-lock-only"]:
        yield install(cmd,local(pkg),dirs=LIBDIR)
    for cmd in ["link p","link p --save","link p --no-save","link p --package-lock-only"]:
        for project in [{},{"project/package.json":"bad"},{"project/package.json":"{}"}]:
            yield install(cmd,{**project,**occupied(pkg)})
    # Existing global modules that are links outside the current project.
    for cmd in ["link p","link p -D","link p --save","link p --no-save"]:
        yield install(cmd,{**files({"":APP}),"other/package.json":json.dumps(pkg)},
                      links={LIB+"p":"../../../other"})
    for cmd in ["link p","link p -D","link p --no-bin-links","link ../other","link ../other --save"]:
        yield install(cmd,external(DOS.replace("\r\n","\n")),links={LIB+"p":"../../../other"},
                      executable=("other/bin.js",))
    for cmd in ["link ../other","link ../other --save","link p --no-bin-links"]:
        yield install(cmd,external(DOS),links={LIB+"p":"../../../other"})


def external(script):
    return {**files({"":APP}),"other/package.json":json.dumps(sample("p",True)),"other/bin.js":script}


def check_read_only(npm,binary,isolated_env):
    for i,cmd in enumerate(["link p","link p --save","link p --force"]):
        c = install(cmd,external(DOS),links={LIB+"p":"../../../other"})
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td)
            fixture(c,root,isolated_env)
            before = snapshot(root)
        a,b = pair(npm,binary,isolated_env,c,"link-external-"+str(i))
        if (a[0] or a[3].get("other/bin.js")!=("file",0o755,b"#!/bin/sh\nexit 0\n") or
                a[3].get("project/node_modules/p")!=("link","../../other") or b[0]!=1 or
                b"EINSTALL" not in b[2] or b"Refusing to modify external executable" not in b[2] or
                b[3]!=before):
            raise AssertionError(("external linked executable",c,a,b,before))
    print("link: 3 differences checked for external scripts reached through old global links.")


def workspaces():
    root = {**APP,"workspaces":["pkg/*"]}
    p = sample()
    data = files({"":root,"pkg/a":sample("a"),"pkg/b":sample("@s/b"),"x":p})
    for cmd,flag in product(["link","link p","link p --save","link ./x -D"],
                            ["-w a","-w @s/b","--workspaces","--include-workspace-root -ws",
                             "--no-workspaces","-w missing"]):
        yield install(cmd+" "+flag,{**data,**occupied(p)})
    for cmd in ["link","link p","link .","link p --save","link ../../x --save"]:
        yield install(cmd,{**data,**occupied(p)},cwd="project/pkg/a")


def registries():
    for name in ["p","@s/p"]:
        for bins in [False,True]:
            pkg = package(name,**({"bin":"bin.js"} if bins else {}))
            for arg in [name,name+"@1",name+"@2",name+"@latest",name+" --save",name+" -D",
                        name+" --dry-run",name+" --no-bin-links",name+" --allow-directory=none"]:
                yield install("link "+arg,files({"":APP}),dirs=LIBDIR),route(pkg)
    for which in ["prod","nested","peer","optional"]:
        yield install("link p --maxsockets=1",files({"":APP}),dirs=LIBDIR),multiple(which)


def series():
    for name,bins in product(["p","@s/p"],[True,False]):
        pkg = sample(name,bins)
        data = {**local(pkg),**files({"":APP})}
        yield data,["link","link ./p","link "+name,"link "+name+" --save","rm "+name,"rm "+name+" -g","rm app -g"]


def extra():
    for flags in ["","--save","--no-save","--dry-run","--save-dev"]:
        for arg in ["p q","./p ./q","p ./q","./q p","../other","p .","p@2 q@3","q q p"]:
            data={**files({"":APP,"p":sample(),"q":sample("q"),"node_modules/z":sample("z")}),
                  **occupied(sample()),**occupied(sample("q")),"other/package.json":json.dumps(sample("e"))}
            yield install("link "+arg+" "+flags,data)
        data={**files({"":APP}),**occupied(sample()),"elsewhere/package.json":json.dumps(APP)}
        yield install("link p --prefix=../alias "+flags,data,links={"alias":"elsewhere"})
        yield install("link p "+flags,{**data,"project/node_modules/p/package.json":json.dumps(sample("p"))})
        yield install("link p "+flags,{**data,"unused/p/package.json":json.dumps(sample("p"))},links={"project/node_modules/p":"../../unused/p"})
        yield install("link p "+flags,{**data,"project/package.json":json.dumps({**APP,"dependencies":{"p":"^7"}})})
    for cmd in ["link p","link ./bad","link ./empty","link ./null","link ./miss","link ./absent","link ./q","link @s/p","ln p","link ."]:
        data={**files({"":APP,"empty":{"name":""},"null":{"name":None},"miss":{},"q":sample("q",True)}),
              "project/bad/package.json":"bad","prefix/lib/node_modules/p/package.json":"bad",
              "prefix/lib/node_modules/@s/p/not-a-package":"text"}
        yield install(cmd,data)
        yield install(cmd,{**data,"project/.npmrc":"install-links=true\nsave=true\n"})
    for flag in ["--force","--dry-run","","--ignore-scripts","--allow-directory=none","--package-lock-only"]:
        yield install("link p "+flag,files({"":APP}),links={LIB+"p":"../../../absent"})
        yield install("link ./p "+flag,files({"":APP,"p":sample("p",True)}),dirs=LIBDIR)


def prefix_cases():
    data={"elsewhere/lib/node_modules/p/package.json":json.dumps(sample()),"elsewhere/package.json":json.dumps(APP)}
    for cmd in ["link p","link p --save","link p --dry-run","link p -D",
                 "link p --save --lockfile-version=1","link p --save --lockfile-version=2",
                 "link p --save --lockfile-version=3","link p --save --lockfile-version=4"]:
        yield install(cmd+" --prefix=../alias",data,links={"alias":"elsewhere"})


def check_link(npm,binary,isolated_env):
    cases = [*bare(),*forward(),*workspaces(),*extra(),*prefix_cases()]
    repeats = list(series())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"link-"+str(i))
        if a!=b:
            raise AssertionError((i,c,a,b))

    def check(item):
        a,b = run_series(npm,binary,isolated_env,*item)
        if a!=b:
            raise AssertionError((item,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(cases)))
        list(pool.map(check,repeats))
    print(f"link: {len(cases)} CLI cases and {sum(len(x[1]) for x in repeats)} repeated steps match.")
    check_registry_cases("link",list(registries()),npm,binary,isolated_env)
    check_read_only(npm,binary,isolated_env)
