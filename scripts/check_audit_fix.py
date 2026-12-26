"""audit fix: actual reification, dry runs, ordinary and forced choices, and re-audit."""
from dataclasses import replace
import gzip
from itertools import product
import json

from check_audit_cli import advisory, pack, project, recent_packument, BULK, ROOT
from check_cli import Case
from check_install_registry import package, archive, integrity, lock
from check_ls import files
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply, compare_results

VERSIONS=("1.0.0","1.1.0","2.0.0")
FLAGS=("", "--json","--silent","--json --silent","--color=always","--long")


def serve(span="<1.1.0",versions=VERSIONS,fail=None,documents=None,body=None,broken=False):
    docs=documents or {"p":pack("p",versions)}
    payloads={}
    for name,doc in docs.items():
        for v,manifest in doc["versions"].items():
            payloads[f"/{name}/-/{name}-{v}.tgz"]=archive({**package(name,v),**manifest})

    def send(url,method,path,headers,data):
        if method=="POST" and path==BULK:
            deps=json.loads(gzip.decompress(data))
            if not deps:
                raise AssertionError(deps)
            if fail:
                return fail
            if body is not None:
                return Reply(body(deps) if callable(body) else body)
            return Reply({"p":[advisory(versions=span)]} if "p" in deps else {})
        if method!="GET" or data:
            raise AssertionError((method,path,data))
        if path in payloads:
            return Reply(payloads[path] if not broken else archive(package(version="5.0.0")))
        name=path[1:]
        if name not in docs:
            return Reply({"error":"absent"},404)
        doc=docs[name]
        entries={}
        for v,manifest in doc["versions"].items():
            dest=f"/{name}/-/{name}-{v}.tgz"
            entries[v]={**package(name,v),**manifest,"dist":{"tarball":url[:-1]+dest,
                        "integrity":integrity(payloads[dest])}}
        return Reply({**doc,"versions":entries})
    return send


def job(flags="",spec="^1",kind="dependencies",data=None,**opts):
    return (Case(("audit fix --maxsockets=1 --ignore-scripts "+flags).strip(),
                 files=lock({"p":spec},kind=kind) if data is None else data),serve(**opts))


def choose():
    for flags in FLAGS:
        for spec,span in [("^1","<1.1.0"),("1.0.0","<1.1.0"),("1","1"),("*","*"),("*","1"),("^1","2")]:
            for mode,force in product(["","--dry-run","--package-lock-only","--package-lock-only --dry-run"],["","--force"]):
                yield job(" ".join((flags,mode,force)),spec,span=span)
        for opts in ["--no-save","--no-fund","--save-exact","--save-prefix=~","--audit-level=none",
                     "--no-audit","--install-strategy=linked","--install-strategy=nested","--package-lock-only --no-save",
                     "--package-lock-only --no-format-package-lock","--lockfile-version=2"]:
            yield job(flags+" --force "+opts,"1.0.0")
        for kind in ["devDependencies","peerDependencies","optionalDependencies"]:
            yield job(flags+" --force --package-lock-only","1.0.0",kind)
            yield job(flags+" --package-lock-only","^1",kind)
        for before in ["2020-12-01","2021-12-01","2022-12-01"]:
            for extra in ["","--dry-run","--min-release-age-exclude=p","--audit-level=none"]:
                yield job(f"{flags} --package-lock-only --before={before} {extra}")
        for level in ["high","critical","low","none"]:
            yield job(flags+" --audit-level="+level,spec="1.0.0")


def errors():
    for flags in FLAGS:
        for data in [{},files({"":ROOT}),project({"":{}}),lock()]:
            yield job(flags+" --package-lock-only",data=data,body={})
            yield job(flags+" --dry-run",data=data,body={})
            yield job(flags+" --no-package-lock",data=data)
        for fail in [Reply({"error":"absent"},404),Reply({"error":"unavailable"},500),Reply(b"not JSON")]:
            for extra in ["--dry-run","--package-lock-only",""]:
                yield job(flags+" "+extra,fail=fail)
        yield job(flags,broken=True)
        yield job(flags+" --package-lock-only --offline")
        yield job(flags+" --package-lock-only",versions=())
        yield job(flags+" --package-lock-only --force",versions=("1.0.0",))


def cases():
    return [*choose(),*errors(),*graphs(),*hooks(),*bundled(),*cached()]


def check_audit_fix(npm,binary,isolated_env):
    check_registry_cases("audit_fix",cases(),npm,binary,isolated_env)
    release_age(npm,binary,isolated_env)
    safeguards(npm,binary,isolated_env)


def release_age(npm,binary,isolated_env):
    # test/lib/commands/audit.js: a blocked fix must be reported again on
    # the same version. Exempting that package allows the actual update.
    warning = b"left at a vulnerable version because a fix is newer than the release-age cutoff"
    for exempt in (False,True):
        flags = "--min-release-age=30" + (" --min-release-age-exclude=p" if exempt else "")
        item = job(flags,span="<1.0.1",documents=recent_packument())
        a,b = pair("audit_fix",(f"release-age-{exempt}",item),npm,binary,isolated_env)
        compare_results("audit fix "+flags,a,b)
        version = "1.0.1" if exempt else "1.0.0"
        checks = [json.loads(gzip.decompress(body)) for method,path,_,body in b[4]
                  if method=="POST" and path==BULK]
        lockfile = json.loads(b[3]["project/package-lock.json"][2])
        installed = json.loads(b[3]["project/node_modules/p/package.json"][2])
        if (b[0]!=int(not exempt) or b[2].count(warning)!=int(not exempt) or
                checks!=[{"p":["1.0.0"]},{"p":[version]}] or
                lockfile["packages"]["node_modules/p"]["version"]!=version or installed["version"]!=version):
            raise AssertionError(("release-age policy",flags,b[:3],checks,lockfile,installed))
    print("Audit fix: blocked and exempt updates checked on disk, in the lockfile and in both bulk requests.")


def nested(workspace=False,deep=False,outer="1",pinned=True):
    edges={"q":{"p":"1.0.0" if pinned else "1"},"p":{}}
    if deep:
        edges["r"]={"q":"1"}
    target="r" if deep else "q"
    deps={target:outer}
    parent={"name":"workspace","version":"1.0.0","dependencies":deps}
    root={**ROOT,"dependencies":deps}
    tree={"":root}
    extra={}
    if workspace:
        root.pop("dependencies")
        root["workspaces"]=["packages/*"]
        tree["packages/a"]=parent
        tree["node_modules/workspace"]={"link":True,"resolved":"packages/a"}
        extra.update(files({"packages/a":parent}))
    docs={}
    for name,dep in edges.items():
        doc=pack(name)
        for v,manifest in doc["versions"].items():
            if dep and v.startswith("1."):
                manifest["dependencies"]=dep
        pkg={**package(name),**doc["versions"]["1.0.0"]}
        entry={"resolved":"{URL}"+name+"/-/"+name+"-1.0.0.tgz","integrity":integrity(archive(pkg))}
        tree["node_modules/"+name]={**{k:v for k,v in pkg.items() if k!="name"},**entry}
        docs[name]=doc
    return project(tree,extra=extra),docs


def graphs():
    for ws,deep,spec,pin in product((True,False),(True,False),("1","*"),(True,False)):
        data,docs=nested(ws,deep,spec,pin)
        for flags in ("--json","--silent","--color=always"):
            for mode in ("--dry-run","--package-lock-only","--package-lock-only --force","--dry-run --force"):
                cmd=" ".join((flags,mode,"-w workspace" if ws else ""))
                yield job(cmd,data=data,documents=docs)


def hooks():
    doc=pack("p")
    doc["versions"]["1.1.0"]["scripts"]={"install":"printf installed > script.out"}
    for allow,mode,flags in product([None,False,True],
                        ["","--dry-run","--package-lock-only","--strict-allow-scripts"],FLAGS):
        data=lock()
        proj=json.loads(data["project/package.json"])
        if allow is not None:
            proj["allowScripts"]={"p":allow}
        data["project/package.json"]=json.dumps(proj)
        c,r=job(mode+" "+flags,data=data,documents={"p":doc})
        yield replace(c,args=c.args.replace("--ignore-scripts ","")),r


def bundled():
    for data,docs in (nested(False,False,"*",True),nested(True,False,"*",True)):
        entries=json.loads(data["project/package-lock.json"])
        pkgs=entries["packages"]
        pkgs["node_modules/q"]["bundleDependencies"]=["p"]
        pkgs["node_modules/q/node_modules/p"]={**pkgs.pop("node_modules/p"),"inBundle":True}
        data["project/package-lock.json"]=json.dumps(entries)
        for flags,opts in product(FLAGS,["--dry-run","--package-lock-only --force","--package-lock-only"]):
            yield job(flags+" "+opts,data=data,documents=docs)


def cached():
    for spec,mode,flags in product(["1","1.0.0"],["--package-lock-only","","--force","--dry-run"],FLAGS):
        c,r=job(mode+" "+flags,spec)
        def send(url,method,path,headers,body,outer=r):
            res=outer(url,method,path,headers,body)
            if method=="GET":
                return Reply(res.body,res.status,{"cache-control":"public,max-age=300"})
            return res
        yield c,send


def alias():
    data=lock({"p":"npm:p@1.0.0"})
    j=json.loads(data["project/package.json"])
    doc=json.loads(data["project/package-lock.json"])
    j["dependencies"]={"alias":"npm:p@1.0.0"}
    doc["packages"][""]=j
    entry=doc["packages"].pop("node_modules/p")
    doc["packages"]["node_modules/alias"]={**entry,"name":"p"}
    return {"project/package.json":json.dumps(j),"project/package-lock.json":json.dumps(doc)}


def guards():
    for flags in FLAGS:
        yield job(flags+" --force --package-lock-only",data=alias())
        yield job(flags+" --package-lock-only",data=lock({"p":"1.0.0"})|{"project/.npmrc":"force=true\n"})
        doc=pack("p")
        doc["versions"]["1.1.0"]["name"]="other"
        yield job(flags+" --force --package-lock-only","1.0.0",documents={"p":doc})


def race(npm,binary,isolated_env,mutate="project/package.json",flags="--json"):
    from pathlib import Path
    import tempfile
    from mock_registry import Registry,run_cli
    from test_ports import guard
    outputs=[]
    for cli in (["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary]):
        first=True
        case,real=job("--force --package-lock-only "+flags,spec="1.0.0")
        def reply(url,method,path,headers,body):
            nonlocal first
            if method=="POST" and first:
                first=False
                path0=root/mutate
                path0.write_text(path0.read_text()+"\n\n")
            return real(url,method,path,headers,body)
        with Registry(reply) as server,tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root=Path(td)/"base"
            case=replace(case,files={k:v.replace("{URL}",server.url) for k,v in case.files.items()})
            r=run_cli(server,root,case,guard([server.server.server_port],cli),isolated_env)
            outputs.append((r.code,r.stderr,r.files[mutate][2]==(case.files[mutate]+"\n\n").encode(),[x[1] for x in r.requests]))
    return outputs


def safeguards(npm,binary,isolated_env):
    count=0
    for i,item in enumerate(guards()):
        c,_=item
        a,b=pair("audit_fix",(f"force-{i}",item),npm,binary,isolated_env)
        before=json.loads(c.files["project/package.json"])["dependencies"]
        after=lambda response:json.loads(response[3]["project/package.json"][2])["dependencies"]
        paths=lambda response:[row[1] for row in response[4]]
        if b[0]!=1 or before!=after(b) or a[4][:2]!=b[4][:2]:
            raise AssertionError((i,c,a[:3],b[:3]))
        if i%3==1:
            if (a[0]!=0 or after(a)!={"p":"^1.1.0"} or paths(b)!=[BULK,"/p","/p",BULK] or
                json.loads(gzip.decompress(b[4][-1][3]))!={"p":["1.0.0"]}):
                raise AssertionError((i,c,a,b))
        else:
            if (a[0]!=1 or paths(b)!=[BULK,"/p"] or ("--silent" not in c.args and b"EAUDIT" not in b[2])
                or (i%3==0 and after(a)!=before|{"p":"^1.1.0"})
                or (i%3==2 and paths(a)!=[BULK,"/p","/p","/other"])):
                raise AssertionError((i,c,a,b))
            if "project/package-lock.json" not in b[3] or "project/node_modules" in b[3]:
                raise AssertionError((i,b[3]))
        count+=1
    for flags,path in product(["--json","","--color=always"],["project/package.json","project/package-lock.json"]):
        a,b=race(npm,binary,isolated_env,path,flags)
        if (a[0]!=0 or a[2] or a[3]!=[BULK,"/p","/p",BULK] or b[0]!=1 or
                b"EAUDITSTALE" not in b[1] or not b[2] or b[3]!=[BULK,"/p"]):
            raise AssertionError((a,b))
        count+=1
    print(f"Audit fix: {count} separate forced-update and concurrent-edit safeguards verified.")
