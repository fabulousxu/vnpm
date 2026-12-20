"""test/lib/commands/patch.js ls, rm, multiple selectors and conflicts."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_install_cli import sample
from check_install_patch import recorded, MODIFY, CREATE, DRIFT
from check_install_registry import package, route
from check_ls import files
from check_registry_cli import check_registry_cases
from check_reify import install, pair as install_pair
from offline_pair import pair as offline_pair


def base(rules):
    app, *_ = sample()
    return files({"":{**app,"patchedDependencies":rules}})


def list_cases():
    for rules,cmd in product([{},{"p":"one"}, {"p":"one","p@1.2.3":"two","p@^1":"three","q":"two"},
                              {"p@>=1 <3":"a","p@>=2 <4":"b","p@*":"c","p":"d","q":"e"},
                              {"p@2":"a","p@^2.1":"b","p@2.1.0":"c"},
                              {"p@^1":"a","p@>=1.2.0 <1.3.0":"b","p@3":"c","@x/p":"d"},
                              {"p":"a b.patch","p@1":234,"other":True}],
                             ["ls","ls --json","ls extra","ls --package-lock-only","ls --silent"]):
        project = base(rules)
        installed = files({
            "node_modules/p":{"name":"p","version":"1.2.3"},
            "node_modules/@x/p":{"name":"@x/p","version":"1.2.3"},
            "node_modules/q":{"name":"q","version":"1.2.3","dependencies":{"p":"*"}},
            "node_modules/q/node_modules/p":{"name":"p","version":"2.1.0"},
            "node_modules/q/node_modules/p/node_modules/p":{"name":"p","version":"2.1.2"},
        })
        yield Case("patch "+cmd,files=project)
        yield Case("patch "+cmd,files={**project,**installed})
    for data in [{}, {"project/package.json":"broken"}]:
        yield Case("patch ls",files=data)
    yield Case("patch ls",files={**base({"p":"test"}),**files({"local":{"name":"p","version":"2.0.0"}})},
               links={"project/node_modules/p":"../local"})


def rm_cases():
    for args in ["", "rm", "rm p q", "rm p", "rm ./dir", "rm @", "rm pp@", "rm p@npm:q"]:
        for data in [{}, {"project/package.json":"bad"},base({})]:
            yield install("patch "+args,data)
    for rules,target in product([{"p":"a.patch"},{"p":"a.patch","p@1.0.0":"b.patch","p@^1":"c.patch"},
                                 {"p":"a.patch","p@*":"a.patch","q":"a.patch"},
                                 {"@x/p":"b.patch","@x/p@1.0.0":"a.patch"}],
                                ["p","p@*","p@1.0.0","p@^1","q","@x/p","@x/p@1.0.0"]):
        data = {**base(rules), "project/a.patch":"old", "project/b.patch":"b", "project/c.patch":"c"}
        for flag in [""," --allow-unused-patches"]:
            yield install("patch rm "+target+flag,data)
    project = {**base({"p":"patches/file.patch"}),"project/patches/file.patch":"x"}
    for flags in ["", "--json","--silent","--no-save","--no-package-lock","--dry-run","--package-lock-only"]:
        for indent in [None,2,"\t"]:
            data = {**project,"project/package.json":json.dumps(json.loads(project["project/package.json"]),indent=indent)}
            yield install("patch rm p "+flags,data)
    yield install("patch rm p",project,text=True)
    yield install("patch rm p",base({"p":"absent.patch"}))
    yield install("patch rm p",{**base({"p":"../out.patch"}),"out.patch":"keep"})


def rm_registry():
    for cmd,patch in product(["patch rm p","patch rm p --package-lock-only","patch rm p --dry-run",
                              "patch rm p --no-save"], [MODIFY,CREATE,DRIFT]):
        data = recorded(patch,patch)
        yield install(cmd,data),route()
        for key in ["p","p@1.0.0","p@1"]:
            old = json.loads(data["project/package.json"])
            old["patchedDependencies"] = {key:"patches/test.patch"}
            installed = {**data,**files({"":old,"node_modules/p":package()}),
                         "project/node_modules/p/test":"previous"}
            yield install(cmd,installed),route()


def safety(npm,binary,isolated_env):
    for i,(path,fixture,content,links) in enumerate([
            ("patches/a.patch","other/a.patch","keep",{"project/patches":"../other"}),
            (".npmrc","project/.npmrc","# keep",{}),
            ("package-lock.json","project/package-lock.json","{}",{})]):
        case = install("patch rm p",{**base({"p":path}),fixture:content},links=links)
        a,b = offline_pair(npm,binary,isolated_env,case,i)
        if a[0] or not a[1].startswith(b"Removed patch: p\n") or a[2] or a[3].get(fixture,()) == ("file",420,content.encode()):
            raise AssertionError(("original did not replace or remove file",a))
        if b[0] != 1 or json.loads(b[1])["error"]["code"] != "EPATCHUNSAFE" or b"EPATCHUNSAFE" not in b[2]:
            raise AssertionError(("unsafe removal accepted",b))
        expected = {p:("file",0o644,v.encode()) for p,v in case.files.items()}
        expected.update({p:("link",v) for p,v in links.items()})
        if {p:v for p,v in b[3].items() if v[0]!="dir"} != expected or any(".vnpm-" in p for p in b[3]):
            raise AssertionError(("modified files after rejection",b))
    case = install("patch rm p",{**base({"p":"a.patch","q":"./a.patch"}),"project/a.patch":"keep"})
    a,b = offline_pair(npm,binary,isolated_env,case,3)
    if a[0]!=1 or b"EPATCHUNUSED" not in a[2] or a[:3]!=b[:3] or "project/a.patch" in a[3] or (
            {**a[3],"project/a.patch":("file",0o644,b"keep")}!=b[3]):
        raise AssertionError(("aliased patch reference",a,b))
    print("Patch removal safety: 4 path and metadata differences checked independently.")


def check_patch_catalog(npm,binary,isolated_env):
    items = [*list_cases(),*rm_cases()]

    def compare(item):
        i, case = item
        pair = offline_pair if case.args.startswith("patch ls") else install_pair
        a,b = pair(npm,binary,isolated_env,case,"patch-catalog-"+str(i))
        if a != b:
            raise AssertionError((i,case,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(items)))
    print(f"Patch catalog: {len(items)} CLI cases match (status, streams, files and links).")
    check_registry_cases("patch_catalog",list(rm_registry()),npm,binary,isolated_env)
    safety(npm,binary,isolated_env)
