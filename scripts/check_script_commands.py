"""Install-script review commands, matching test/lib/commands/{install,approve,deny}-scripts.js
and test/lib/utils/allow-scripts-{writer,prune}.js. Scripts are harmless canaries.
"""
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from offline_pair import pair


def pkg(name,version="1.0.0",events=("install",),**extra):
    return {"name":name,"version":version,"scripts":{ev:f"echo {ev}-{name} > forbidden" for ev in events},**extra}


def base(policy=None,*,lock=True,extra=None,rc=None):
    root = pkg("app",dependencies={"a":"1","alias":"npm:p@^1","z":"1","plain":"1"})
    if policy is not None:
        root["allowScripts"] = policy
    packages = {"":root,
                "node_modules/a":pkg("a",events=["postinstall","prepare","install","preinstall"],dependencies={"p":"2"}),
                "node_modules/alias":pkg("fake"),
                "node_modules/z":pkg("z",events=["postinstall"]),
                "node_modules/plain":pkg("plain",events=["prepare"]),
                "node_modules/a/node_modules/p":pkg("p","2.0.0")}
    data = files(packages)
    if extra:
        data.update(extra)
    if rc:
        data["project/.npmrc"]=rc
    if lock:
        records = {"":root}
        for location,node in packages.items():
            if not location:
                continue
            name = "p" if location.endswith("alias") else node["name"]
            version=node["version"]
            url = f"https://registry.invalid/{name}/-/{name}-{version}.tgz"
            records[location]={"version":version,"resolved":url,"name":name}
        data["project/package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
    return data


def cases():
    def case(cmd,data=None,**kw):
        return Case(cmd,files={} if data is None else data,env={"UV_THREADPOOL_SIZE":"1"},**kw)

    for cmd in ["install-scripts","install-scripts approve","install-scripts deny",
                "install-scripts list --all","install-scripts ls x","install-scripts nope",
                "install-scripts prune --all","install-scripts prune a","approve-scripts","deny-scripts",
                "approve-scripts --allow-scripts-pending x","approve-scripts --allow-scripts-pending --all",
                "deny-scripts --allow-scripts-pending","deny-scripts --allow-scripts-pending a",
                "install-scripts ls -g","install-scripts bad -g","deny-scripts -g","approve-scripts a -g",
                "install-scripts ls -w a","install-scripts ls --allow-scripts=p","approve-scripts a --allow-scripts=p"]:
        for mode in [""," --json"]:
            yield case(cmd+mode,base())
    for cmd,data in product(["install-scripts ls","install-scripts prune","approve-scripts --all","deny-scripts x"],
                            [{},{"project/package.json":"{"},{"project/package.json":"{}"}]):
        yield case(cmd,data)
        yield case(cmd+" --json",data)
    for policy,cmd in product([None,{},{"p":True,"a":False},{"p@1.0.0":True,"p@2.0.0":False,"z":"yes"},
                               {"a@next":True,"p@^1":False,"bad name@":True,"plain":True},
                               {"p@1.0.0 || 2.0.0":True,"fake":True,"alias":True},[True,False],"a"],
                              ["install-scripts ls","install-scripts list --json",
                               "approve-scripts --allow-scripts-pending","install-scripts ls --ignore-scripts",
                               "install-scripts ls --dangerously-allow-all-scripts --json",
                               "install-scripts ls --color=always","install-scripts ls --package-lock-only",
                               "install-scripts ls --silent","install-scripts ls --json --strict-allow-scripts",
                               "install-scripts ls --allow-scripts-pending"]):
        yield case(cmd,base(policy))
    for rc,policy in product(["allow-scripts[]=p\nallow-scripts[]=z\n","allow-scripts=plain,a,p\n",
                              "allow-scripts=plain@latest,p@1.x\n"],[None,{"p":False,"z":True}]):
        for cmd in ["install-scripts ls","approve-scripts --all --json","deny-scripts --all"]:
            yield case(cmd,base(policy,rc=rc))
    for lock,cmd in product([True,False],
                            ["install-scripts ls","approve-scripts p","install-scripts approve p@^1 a",
                             "install-scripts approve p@~2.0.0 -a","install-scripts approve p@latest",
                             "approve-scripts p@^3","approve-scripts alias","approve-scripts fake",
                             "approve-scripts p a a p@1","approve-scripts p@1 p@2",
                             "deny-scripts p@1","deny-scripts plain","deny-scripts x y p",
                             "install-scripts deny app","install-scripts deny a --dry-run",
                             "install-scripts approve p --dry-run","install-scripts approve --all",
                             "install-scripts deny --all","approve-scripts --all --no-allow-scripts-pin",
                             "approve-scripts --all --ignore-scripts","deny-scripts --all --dangerously-allow-all-scripts"]):
        for mode in [""," --json"]:
            yield case(cmd+mode,base(lock=lock))
    for policy,cmd in product([{"p":True},{"p":False},{"p@*":False},{"p@latest":False},
                               {"p@0.8.0":False,"p@1.0.0":True},{"p@1.0.0 || 3.0.0":False},
                               {"p@0.5.0":True,"a":True,"p@2.0.0":True,"p":True},{"p@1.0.0":True},
                               {"z":1,"p@1.0.0 || 2.0.0":True,"p@^2":True}],
                              ["approve-scripts p","approve-scripts p --json","approve-scripts p@1",
                               "approve-scripts p --no-allow-scripts-pin","deny-scripts p","deny-scripts p --json",
                               "install-scripts approve --all","install-scripts deny --all --json"]):
        yield case(cmd,base(policy))
    for policy,cmd in product([{},{"p":True},{"p@0.0.1":True},{"fake":False,"alias":True},
                               {"plain":True,"a":False,"x":True,"p@^1":False},
                               {"p@2.0.0":True,"p@1.0.0":False,"p@0.5.0":True},
                               {"p@1 || 2":False,"p@latest":True,"z":False,"bad name@":True},
                               {"x":None,"z":0,"other":"value","plain":False,"p":True}],
                              ["install-scripts prune","install-scripts prune --dry-run",
                               "install-scripts prune --json","install-scripts prune --dry-run --json",
                               "install-scripts prune --allow-scripts=x --ignore-scripts"]):
        yield case(cmd,base(policy))
    for flags in [{},{"gypfile":False},{"hasInstallScript":True}]:
        for events in [[],["prepare"],["install"],["preinstall"],["postinstall","prepare"]]:
            data = files({"":pkg("root",dependencies={"p":"*"}),"node_modules/p":pkg("p",events=events,**flags)})
            for binding in [False,True]:
                yield case("install-scripts ls",{**data,**({"project/node_modules/p/binding.gyp":"{}"} if binding else {})})
    for cmd in ["install-scripts ls","install-scripts ls --json","approve-scripts p","deny-scripts p",
                "approve-scripts --all","install-scripts deny --all --json","install-scripts prune"]:
        root = pkg("app",dependencies={"p":"file:./vendor/p"},allowScripts={"other":True})
        yield case(cmd,files({"":root,"vendor/p":pkg("p",events=["prepare","postinstall","install"])}),
                   links={"project/node_modules/p":"../vendor/p"})
        yield case(cmd,files({"":pkg("app",workspaces=["packages/*"]),"packages/p":pkg("p")}),
                   links={"project/node_modules/p":"../packages/p"})
        yield case(cmd,files({"":pkg("app",dependencies={"p":"*"},bundleDependencies=["p"]),
                              "node_modules/p":pkg("p")}))
        yield case(cmd,files({"":pkg("app"),"node_modules/p":pkg("p")}))
        for source in ["file:p.tgz","git+ssh://git@github.com/foo/bar.git#deadbeef",
                       "https://example.invalid/bundle.tgz"]:
            root=pkg("app",dependencies={"p":source})
            data=files({"":root,"node_modules/p":pkg("p",events=["prepare","install"])})
            records={"":root,"node_modules/p":{"version":"1.0.0","resolved":source}}
            data["project/package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
            yield case(cmd,data)
    # Hidden-lock order is distinct from the disk traversal. A marker with
    # no body must trigger readback, even if package-lock-only was requested.
    for cmd,marker,events in product(
            ["install-scripts ls","install-scripts ls --json","install-scripts ls --package-lock-only",
             "approve-scripts --all","deny-scripts --all --json","install-scripts prune"],
            [True,False],[[],["preinstall","postinstall"],["prepare"],["install"]]):
        root=pkg("root",dependencies={"a":"*","b":"*"},allowScripts={"unused":True})
        data=files({"":root,"node_modules/a":pkg("a",events=events),"node_modules/b":pkg("b")})
        records={f"node_modules/{name}":{"version":"1.0.0","hasInstallScript":marker,
                 "resolved":f"https://registry.invalid/{name}/-/{name}-1.0.0.tgz"} for name in ["b","a"]}
        data["project/node_modules/.package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
        yield case(cmd,data)


def check_script_commands(npm,binary,isolated_env):
    local=list(cases())

    def compare(item):
        i,c=item
        a,b=pair(npm,binary,isolated_env,c,i)
        if a!=b or any(k.endswith("/forbidden") for k in a[3]):
            raise AssertionError((i,c,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
    print(f"Script review: {len(local)} CLI cases match (streams, exit, manifest and installed files).")
