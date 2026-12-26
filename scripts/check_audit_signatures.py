"""Real TUF, registry signatures and Sigstore with loopback-only traffic."""
import base64
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass, replace
from itertools import product
import json
from pathlib import Path
import re
import shutil
import shlex
import subprocess
import tempfile
from urllib.parse import unquote

from check_cli import Case,worker_count,fixture as setup,snapshot
from check_fetch import normalize_cache
from check_ls import files
from check_outdated import root,workspaces
from check_registry_signature import issue,sri,tuf_key
from mock_registry import Registry,Reply,compare_results,run_cli
from reference import BIN
from sigstore_runtime import install
import signed_repository as tuf
from test_ports import guard

FLAGS=("", "--json", "--json --include-attestations", "--include-attestations", "--color=always", "--silent")
ELAPSED=re.compile(rb"\Aaudited [0-9]+ packages? in ([0-9]+)s\n\n")


def checked_time(obs,dest):
    if obs.stdout.startswith(b"audited "):
        m=ELAPSED.match(obs.stdout)
        if not m or int(m[1])*1000 > obs.end-obs.start+1:
            raise AssertionError(("signature audit time",obs.end-obs.start,obs.stdout))
        dest.parent.mkdir(exist_ok=True,parents=True)
        dest.write_bytes(obs.stdout)
        obs.stdout=obs.stdout[:m.start(1)]+b"<seconds>"+obs.stdout[m.end(1):]


@contextmanager
def application(npm,binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        app=Path(td)
        (app/"bin").mkdir()
        shutil.copy2(binary,app/"bin/vnpm")
        install(npm,app)
        yield app/"bin/vnpm"


def fixture(npm,name):
    # The signed registry data and attestation bundles come verbatim from
    # test/lib/commands/audit.js and test/fixtures/sigstore at the pinned commit.
    source=(npm/"test/lib/commands/audit.js").read_text()
    function={"kms-demo":"manifestWithValidSigs","sigstore":"manifestWithValidAttestations",
              "tuf-js":"manifestWithMultipleValidAttestations"}[name]
    body=source.split("async function "+function+" (",1)[1].split("await registry.package",1)[0]
    def read(key):
        m=re.search(r"\b"+key+r":\s*((?:'[^']*'\s*\+\s*)*'[^']*')",body)
        if m is None:
            raise AssertionError((key,name))
        return "".join(re.findall(r"'([^']*)'",m[1]))
    if f"name: '{name}'" not in body or "version: '1.0.0'" not in body:
        raise AssertionError(name)
    return {"integrity":read("integrity"),"signatures":[{"keyid":read("keyid"),"sig":read("sig")}]}


def materials(npm,env):
    names=["p","q","z","@s/p","@s/item"]
    digests={name:sri(name.encode()) for name in names}
    messages=[f"{name}@1.0.0:"+digests[name] for name in names]
    (key,signatures),(other,seconds)=issue(npm,env,messages)
    testkeys=[tuf_key(key),tuf_key(other)]
    docs={name:{"integrity":digests[name],"signatures":[sig]}
          for name,sig in zip(names,signatures,strict=True)}
    docs.update({name:fixture(npm,name) for name in ["kms-demo","sigstore","tuf-js"]})
    return {"keys":testkeys,"second":seconds[0],"dist":docs,"trusted":tuf.seed(npm,"trusted_root.json"),
            "original":json.loads(tuf.seed(npm,"registry.npmjs.org%2Fkeys.json"))["keys"]}


@dataclass
class Example:
    case: Case
    materials: dict
    docs: dict
    mode: str="tuf"
    mirror: str=""
    bundles: dict|None=None
    alternate: str=""
    cache: str="no-store"


def example(source,flags="",name="p",*,kind="valid",mode="tuf",data=None,mirror="",other=None,
            bundles=None,extra=None,change=None,alternate="",cache="no-store"):
    dist=deepcopy(source["dist"][name])
    dist["tarball"]="https://registry.npmjs.org/"+name+"/-/pkg-1.0.0.tgz"
    if kind=="missing":
        del dist["signatures"]
    elif kind=="bad":
        dist["signatures"][0]["sig"]="bogus"
    elif kind=="unknown":
        dist["signatures"][0]["keyid"]="absent"
    elif kind=="double":
        dist["signatures"].append(source["second"])
    elif kind=="mixed":
        dist["signatures"].append(dict(source["second"],sig="invalid"))
    elif kind=="unsigned":
        dist={}
    elif kind!="valid":
        raise AssertionError(kind)
    if bundles is not None:
        dist["attestations"]={"url":"https://registry.npmjs.org/-/npm/v1/attestations/"+name+"@1.0.0",
                              "provenance":{"predicateType":"https://slsa.dev/provenance/v0.2"}}
    dist.update(change or {})
    manifest={"name":name,"version":"1.0.0","dist":dist,**(extra or {})}
    docs={name:{"name":name,"versions":{"1.0.0":manifest},"time":{"1.0.0":"2023-01-01T00:00:00Z"}},**(other or {})}
    cmd=("audit signatures --maxsockets=1 "+flags).strip()
    if mirror:
        cmd+=" --registry={URL}"+mirror
    case=Case(cmd,files=root(key=name) if data is None else data,env={"UV_THREADPOOL_SIZE":"1"})
    return Example(case,source,docs,mode,mirror,bundles,alternate,cache)


def repository(npm,server,spec):
    keys=deepcopy(spec.materials["keys"]+spec.materials["original"])
    if spec.mode=="expired":
        keys[0]["publicKey"]["validFor"]["end"]="2023-01-01T00:00:00Z"
    if spec.mode=="empty":
        keys=[]
    data={}
    if spec.bundles is not None:
        data["trusted_root.json"]=spec.materials["trusted"]
    if spec.mode not in {"legacy","unknown400","unknown404","broken500","keys-redirect"}:
        for mirror in [spec.mirror,spec.alternate] if spec.alternate else [spec.mirror]:
            path=(server.url+mirror).split("//",1)[1].removesuffix("/")+"/keys.json"
            data[path]={"keys":keys}
    repository=tuf.signed(npm,data)
    if spec.mode=="timestamp":
        doc=json.loads(repository["timestamp.json"])
        doc["signatures"][0]["sig"]="00"*64
        repository["timestamp.json"]=json.dumps(doc)
    elif spec.mode=="snapshot":
        repository["snapshot.json"]+=" "
    elif spec.mode=="target":
        repository[next(k for k in repository if k.endswith("/keys.json"))]+=" "
    return repository


def responder(spec,repo):
    def route(url,method,path,headers,body):
        if path.startswith(tuf.MIRROR):
            return tuf.serve(repo,method,path,headers,body)
        if method!="GET" or body:
            raise AssertionError((method,path,body))
        if path.endswith("/-/npm/v1/keys") or path=="/alternate-keys":
            if spec.mode in {"unknown400","unknown404","broken500"}:
                return Reply({"error":"not configured"},int(spec.mode[-3:]))
            if spec.mode=="keys-redirect" and path!="/alternate-keys":
                return Reply({},302,{"location":url+"alternate-keys"})
            keys=[{"key":k["publicKey"]["rawBytes"],"keyid":k["keyId"],
                   "expires":k["publicKey"]["validFor"].get("end")}
                  for k in spec.materials["keys"]+spec.materials["original"]]
            return Reply({"keys":keys})
        if "/-/npm/v1/attestations/" in path:
            if isinstance(spec.bundles,Reply):
                return spec.bundles
            return Reply(spec.bundles)
        parts=path.lstrip("/")
        for folder in [spec.mirror,spec.alternate]:
            if folder and parts.startswith(folder.rstrip("/")+"/"):
                parts=parts[len(folder.rstrip("/"))+1:]
                break
        data=spec.docs.get(unquote(parts))
        if data is None:
            return Reply({"error":"unknown"},404)
        return data if isinstance(data,Reply) else Reply(data,headers={"cache-control":spec.cache})
    return route


def observe(npm,binary,isolated_env,spec,i):
    repo={}
    route=responder(spec,repo)
    with Registry(route,accept_order=True) as server,tempfile.TemporaryDirectory(dir=npm.parent) as td:
        repo.update(repository(npm,server,spec))
        case=tuf.attach(spec.case,server.url,repo)
        if "home/.npmrc" in case.files:
            auth=case.files["home/.npmrc"].replace("{AUTH}",server.url.split(":",1)[1])
            case=replace(case,files={**case.files,"home/.npmrc":auth})
        base=Path(td)/"pair"
        result=[]
        for label,cmd in [("npm",["node","--no-global-search-paths",npm/"bin/npm-cli.js"]),("vnpm",[binary])]:
            r=run_cli(server,base,case,guard([server.server.server_port],cmd),isolated_env,stdin=subprocess.DEVNULL)
            raw=BIN.parent/"audit-signatures-raw"/f"{i}-{label}"
            checked_time(r,raw/"stdout")
            if any("/_cacache/index-v5/" in k for k in r.files):
                r.files=normalize_cache(r.files,raw,r.start,r.end,pacote=True)
            result.append(r.result())
            shutil.rmtree(base)
    return result


def plain(source):
    for flags in FLAGS:
        for kind in ["valid","missing","mixed","bad","double","unknown","unsigned"]:
            for mode in ["tuf","legacy"]:
                yield example(source,flags,kind=kind,mode=mode)
        for mode in ["empty","unknown400","unknown404","broken500","expired"]:
            for kind in ["valid","missing"]:
                yield example(source,flags,mode=mode,kind=kind)
        for mode in ["timestamp","target","snapshot"]:
            yield example(source,flags,mode=mode)
        for name in ["kms-demo","@s/p"]:
            for mirror in ["","sub/path","sub/path/"]:
                yield example(source,flags,name,mirror=mirror)
        for extra in [{"name":"q"},{"_id":"q@1.0.0"},{"version":"1.0.1"}]:
            yield example(source,flags,extra=extra)
        for opts in ["--min-release-age=9999","--before=1993-01-01","--package-lock-only","--dry-run",
                     "--global","--no-audit","--strict-allow-scripts","--no-package-lock"]:
            yield example(source,flags+" "+opts)
        for key in ["dependencies","devDependencies","peerDependencies","optionalDependencies"]:
            yield example(source,flags,data=root(category=key),kind="bad")
            yield example(source,flags+" --omit=dev --omit=optional --omit=peer",data=root(category=key))
        for name in ["p","@s/p"]:
            yield example(source,flags,name,data=root("npm:"+name+"@1",key="alias",name=name))
        for data in [{},files({"":{"name":"project"}}),root(version=None),
                     root(version=None,category="optionalDependencies"),root("file:../p"),root("bad spec"),
                     root("git+https://example.invalid/p.git"),root("1",version="1.1.0")]:
            yield example(source,flags,data=data)
        for reply in [Reply(b"invalid"),Reply({"error":"unknown"},404),Reply({"error":"forbidden"},403),
                      Reply({"name":"p","versions":{}}),Reply({"error":"absent"},500)]:
            spec=example(source,flags)
            spec.docs["p"]=reply
            yield spec
        yield example(source,flags,cache="public,max-age=300")


def workspace_cases(source):
    for flags in ("","--json","--color=always"):
        for options in ["","-w aa","-w @org/b","--workspaces","--no-workspaces","-w cc",
                        "-w aa --include-workspace-root","-w @org/b --include-workspace-root"]:
            for kind in ["valid","missing"]:
                x=example(source,flags+" "+options,kind=kind)
                ws=workspaces(x.case.args)
                yield replace(x,case=replace(ws,env=x.case.env))
        for last,first in product(["valid","bad","missing"],repeat=2):
            root_doc={"name":"root","dependencies":{"z":"^1","p":"1"}}
            data=files({"":root_doc,"node_modules/z":{"name":"z","version":"1.0.0","dependencies":{"p":"1"}},
                        "node_modules/p":{"name":"p","version":"1.0.0"}})
            other=example(source,flags,"z",kind=first).docs
            yield example(source,flags,data=data,other=other,kind=last)
        data=files({"":{"dependencies":{"p":"1","q":"1"}},
                    "node_modules/q":{"name":"q","version":"1.0.0","dependencies":{"p":"1"}},
                    "node_modules/p":{"name":"p","version":"1.0.0"},
                    "node_modules/q/node_modules/p":{"name":"p","version":"1.0.0"}})
        yield example(source,flags,data=data,other=example(source,flags,"q").docs,kind="missing")
        mono={"":{"dependencies":{"p":"1","@s/item":"1"}},"node_modules/p":{"name":"p","version":"1.0.0"},
              "node_modules/@s/item":{"name":"@s/item","version":"1.0.0"}}
        other=example(source,flags,"@s/item",kind="missing").docs
        for path in ["v1","v1/"]:
            yield example(source,flags+" --@s:registry={URL}"+path,data=files(mono),other=other,alternate=path)


def selection_cases(source):
    # test/lib/commands/audit.js: select distinct registry packages so a
    # wrong workspace filter cannot be hidden by deduplication.
    def tree(doc,*names):
        return files({"":doc,**{"node_modules/"+k:{"name":k,"version":"1.0.0"} for k in names}})
    q = example(source,name="q").docs
    z = example(source,name="z").docs
    deps = {"dependencies":{"p":"1"}}
    data = tree({"dependencies":dict.fromkeys(["p","q","z"],"1")},"p","q","z")
    yield example(source,kind="bad",data=data,other=q|z), ["/p","/q","/z"], 1, (
        b"audited 3 packages", b"2 packages have verified registry signatures",
        b"1 package has an invalid registry signature")

    single = (b"audited 1 package in ",b"1 package has a verified registry signature")
    yield example(source,data=root(category="peerDependencies")), ["/p"], 0, single
    data = tree(deps|{"devDependencies":{"q":"1"}},"p","q")
    missing = example(source,name="q",kind="missing").docs
    yield example(source,"--omit=dev",data=data,other=missing), ["/p"], 0, single
    data = tree(deps|{"optionalDependencies":{"q":"1"}},"p")
    yield example(source,data=data), ["/p"], 0, single
    yield example(source,data=root(version=None,category="devDependencies")), [], 1, (
        b"found no dependencies to audit that were installed from a supported registry",)

    data = tree({"dependencies":{"p":"1","@s/item":"1"}},"p","@s/item")
    alt = example(source,name="@s/item").docs
    multi = example(source,"--@s:registry={URL}v1/",data=data,other=alt,alternate="v1/")
    yield multi, ["/p","/v1/@s%2fitem"], 0, (b"audited 2 packages",)

    data = tree(deps|{"name":"root","workspaces":["packages/*"]},"p","q","z")
    edges = {"a":{"b":"1","q":"1"},"b":{"z":"1"},"c":{}}
    data.update(files({"packages/"+k:{"name":k,"version":"1.0.0","dependencies":spec}
                       for k,spec in edges.items()}))
    links = {"project/node_modules/"+k:"../packages/"+k for k in edges}
    for option in ("","--workspace=./packages/a","--workspace=a","--no-workspaces"):
        spec = example(source,option,data=data,other=q|z)
        spec = replace(spec,case=replace(spec.case,links=links))
        if option=="--no-workspaces":
            yield spec, [], 1, (b"found no installed dependencies to audit",)
        elif option:
            yield spec, ["/q","/z"], 0, (b"audited 2 packages",)
        else:
            yield spec, ["/p","/q","/z"], 0, (b"audited 3 packages",)


def check_selections(npm,app,isolated_env,source):
    rows = list(selection_cases(source))
    for i,(spec,expected,code,messages) in enumerate(rows):
        a,b = observe(npm,app,isolated_env,spec,f"selection-{i}")
        compare_results(f"audit signatures selection {i} {spec.case.args}",a,b)
        controls(spec,b)
        paths = [r[1] for r in b[4] if not r[1].startswith(tuf.MIRROR)]
        stream = b[1] if expected else b[2]
        if b[0]!=code or paths!=expected or any(message not in stream for message in messages):
            raise AssertionError(("audit selection",i,b[:3],paths,expected))
    print(f"Signature audit: {len(rows)} dependency selections, report counts and registry paths checked.")


def statements(npm,source):
    for flags in FLAGS:
        for name in ["sigstore","tuf-js"]:
            doc=json.loads((npm/f"test/fixtures/sigstore/valid-{name}-attestations.json").read_text())
            for mode in ["tuf","legacy"]:
                yield example(source,flags,name,mode=mode,bundles=doc)
            yield example(source,flags,name,bundles=doc,kind="missing")
            yield example(source,flags,name,bundles=doc,kind="bad")
            yield example(source,flags,name,bundles=doc,change={"integrity":sri(b"other")},kind="missing")
            yield example(source,flags,"p",bundles=doc)
            yield example(source,flags,name,bundles=doc,mode="empty",kind="missing")
            yield example(source,flags,name,bundles=Reply({"error":"not here"},404))
            for i in range(len(doc["attestations"])):
                altered=deepcopy(doc)
                dsse=altered["attestations"][i]["bundle"]["dsseEnvelope"]
                dsse["payload"]=base64.b64encode(base64.b64decode(dsse["payload"])+b" ").decode()
                yield example(source,flags,name,bundles=altered)
        doc=json.loads((npm/"test/fixtures/sigstore/keyless-sigstore-attestations.json").read_text())
        for mode in ["tuf","unknown404","empty"]:
            yield example(source,flags,"sigstore",mode=mode,kind="missing",bundles=doc)


def auth_cases(npm,source):
    for flags in FLAGS:
        data=json.loads((npm/"test/fixtures/sigstore/valid-tuf-js-attestations.json").read_text())
        for mode,name,doc in [("legacy","p",None),("tuf","p",None),("tuf","tuf-js",data)]:
            x=example(source,flags,name,mode=mode,bundles=doc)
            yield replace(x,case=replace(x.case,files={**x.case.files,"home/.npmrc":"{AUTH}:_authToken=fake-fixture-token\n"}))


def cases(npm,source):
    return [*plain(source),*workspace_cases(source),*statements(npm,source),*auth_cases(npm,source)]



def guard_cases(npm,source):
    keyless=json.loads((npm/"test/fixtures/sigstore/keyless-sigstore-attestations.json").read_text())
    for flags in FLAGS:
        yield "offline",example(source,flags+" --offline")
        yield "keys",example(source,flags,mode="keys-redirect")
        yield "integrity",example(source,flags,change={"integrity":None})
        yield "empty",example(source,flags,bundles={"attestations":[]})
        mismatch=deepcopy(keyless)
        mismatch["attestations"][0]["predicateType"]="https://example.invalid/unknown"
        yield "predicate",example(source,flags,"sigstore",bundles=mismatch)
        x=example(source,flags)
        case=replace(x.case,dirs=("cache/test-targets",),
                     links={tuf.CACHE+"targets":"../../test-targets"})
        yield "cache",replace(x,case=case)



def protected(kind,example,a,b):
    expected={"offline":"ENOTCACHED","keys":"EUNSAFEREDIRECT","integrity":"EINTEGRITY",
              "empty":"EATTESTATIONSUBJECT","predicate":"EATTESTATIONSUBJECT","cache":"ETUFCACHE"}[kind]
    if a[0]!=int(kind in ["offline","integrity"]) or b[0]!=1:
        raise AssertionError((kind,example.case.args,a[:3],b[:3]))
    if "--json" in example.case.args:
        if json.loads(b[1])["error"]["code"]!=expected:
            raise AssertionError((kind,b[1]))
        if kind=="integrity" and json.loads(a[1])["missing"][0]["name"]!="p":
            raise AssertionError((kind,a[1]))
    elif b[1]:
        raise AssertionError((kind,b[1]))
    if "--silent" in example.case.args:
        if b[2]:
            raise AssertionError((kind,b[2]))
    elif b"npm error code "+expected.encode()+b"\n" not in re.sub(rb"\033\[[0-9;]+m",b"",b[2]):
        raise AssertionError((kind,b[2]))
    paths=[[r[1] for r in rs] for rs in (a[4],b[4])]
    before,after=paths
    if not before or before[0]!=tuf.MIRROR+"2.root.json":
        raise AssertionError((kind,paths))
    if kind in ["offline","cache"]:
        if after or tuf.CACHE+"timestamp.json" not in a[3] or tuf.CACHE+"timestamp.json" in b[3]:
            raise AssertionError((kind,paths))
        if kind=="cache":
            if not any(p.startswith("cache/test-targets/") for p in a[3]) or any(
                    p.startswith("cache/test-targets/") for p in b[3]):
                raise AssertionError("unsafe target cache")
    elif kind=="keys":
        if before[-3:]!=["/-/npm/v1/keys","/alternate-keys","/p"] or after!=before[:-2]:
            raise AssertionError((kind,paths))
    elif kind=="predicate":
        if after!=before[:-1] or not after[-1].endswith("/attestations/sigstore@1.0.0") or (
                before[-1]!=tuf.MIRROR+"targets/trusted_root.json"):
            raise AssertionError((kind,paths))
    elif before!=after or after[-1]!=("/p" if kind=="integrity" else "/-/npm/v1/attestations/p@1.0.0"):
        raise AssertionError((kind,paths))


def controls(spec,result):
    if "home/.npmrc" in spec.case.files:
        for method,path,headers,body in result[4]:
            token=None if path.startswith(tuf.MIRROR) else "Bearer fake-fixture-token"
            if headers.get("authorization")!=token:
                raise AssertionError(("credential isolation",path))
    paths=[r[1] for r in result[4]]
    if spec.mode in {"empty","timestamp","target","snapshot"} and "/-/npm/v1/keys" in paths:
        raise AssertionError(("unexpected fallback",spec.mode,paths))
    if spec.mode in {"timestamp","target","snapshot"} and (result[0]!=1 or "/p" in paths):
        raise AssertionError(("failed TUF verification accepted",spec.mode,paths))
    if spec.bundles and "--json --include-attestations" in spec.case.args and result[0]==0:
        entries=json.loads(result[1])["verified"]
        if len(entries)!=1 or entries[0]["attestationBundles"]!=spec.bundles["attestations"]:
            raise AssertionError(("missing attestation evidence",entries))
        return (entries[0]["name"],spec.mode)
    return None


def check_audit_signatures(npm,binary,isolated_env):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        source=materials(npm,isolated_env(Path(td)))
    comparisons=cases(npm,source)
    guards=list(guard_cases(npm,source))
    def check(item):
        i,(kind,spec)=item
        a,b=observe(npm,app,isolated_env,spec,i)
        if kind is not None:
            protected(kind,spec,a,b)
            return None
        compare_results(f"audit signatures {i} {spec.case.args} {spec.mode}",a,b)
        return controls(spec,b)
    with application(npm,binary) as app,ThreadPoolExecutor(max_workers=worker_count()) as pool:
        successes=set(pool.map(check,enumerate([(None,s) for s in comparisons]+guards)))
        check_selections(npm,app,isolated_env,source)
        steps=cycles(npm,app,isolated_env,source)
    if not {("sigstore","tuf"),("tuf-js","tuf"),("sigstore","empty")}<=successes:
        raise AssertionError(("expected verified signed and keyless attestations",successes))
    print(f"Signature audit: {len(comparisons)} CLI cases match with real TUF and Sigstore. "
          f"{steps} trust cache steps match. Checked {len(guards)} separate offline, cache, redirect and metadata safeguards.")



def trust_cycle(npm,app,isolated_env,spec):
    repo={}
    results=[]
    commands=(["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[app])
    with Registry(responder(spec,repo),accept_order=True) as server,tempfile.TemporaryDirectory(dir=npm.parent) as td:
        repo.update(repository(npm,server,spec))
        case=tuf.attach(spec.case,server.url,repo)
        args=shlex.split(case.args)
        timestamp=repo["timestamp.json"]
        altered=json.loads(timestamp)
        altered["signatures"][0]["sig"]="00"*64
        for mode in range(4):
            base=Path(td)/"run"
            base.mkdir()
            cwd,env=setup(case,base,isolated_env)
            env.update(server.env())
            for step in range(5):
                # Corrupt only target bytes left by the previous command.
                if step==2:
                    targets=list((base/tuf.CACHE/"targets").rglob("*keys.json"))
                    if len(targets)!=1:
                        raise AssertionError(targets)
                    targets[0].write_bytes(b"tampered data")
                repo["timestamp.json"]=json.dumps(altered) if step==3 else timestamp
                command=commands[mode if mode<2 else (mode+step)%2]
                server.requests.clear()
                run=subprocess.run(guard([server.server.server_port],[*command,*args]),cwd=cwd,env=env,
                                   capture_output=True,stdin=subprocess.DEVNULL,timeout=40)
                result=(run.returncode,run.stdout,run.stderr,snapshot(base),list(server.requests))
                paths=[p[1] for p in server.requests]
                if run.returncode!=int(step==3) or paths[:2]!=[tuf.MIRROR+"2.root.json",tuf.MIRROR+"timestamp.json"]:
                    raise AssertionError((mode,step,run.returncode,run.stdout[:240],paths))
                if step==3 and len(paths)!=2:
                    raise AssertionError(("continued after trust failure",paths))
                if any(p.endswith("/keys.json") for p in paths)!=(step in [0,2]):
                    raise AssertionError(("missing target repair or unnecessary fetch",mode,step,paths))
                if mode==0:
                    results.append(result)
                else:
                    compare_results(f"signature audit cache {mode}-{step}",results[step],result)
            shutil.rmtree(base)
    return 4*len(results)


def cycles(npm,app,isolated_env,source):
    specs=[example(source,"--json"),example(source,"--json","@s/p")]
    for name in ["sigstore","tuf-js"]:
        bundles=json.loads((npm/f"test/fixtures/sigstore/valid-{name}-attestations.json").read_text())
        specs.append(example(source,"--json --include-attestations",name,bundles=bundles))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return sum(pool.map(lambda s:trust_cycle(npm,app,isolated_env,s),specs))
