"""audit-report.js and vuln.js using synthetic loopback advisories and actual lockfile trees."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import gzip
from itertools import product
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
from urllib.parse import unquote

from check_audit_bulk import project, workspace, ROOT, SIMPLE, BULK
from check_cli import Case, worker_count, fixture, snapshot
from check_fetch import normalize_cache
from reference import BIN
from test_ports import guard
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply, Registry, compare_results, run_cli


def advisory(id=17, versions="<1.1.0", severity="moderate", **extra):
    return {"id":id,"severity":severity,"title":f"Example {id}",
            "url":f"https://example.invalid/info/{id}","vulnerable_versions":versions,
            "cwe":["CWE-0"],"cvss":{"score":4.1,"vectorString":None},**extra}


def pack(name,vs=("1.0.0","1.1.0","2.0.0"),dep=None):
    return {"name":name,"versions":{v:{"name":name,"version":v,**(dep(v) if dep else {})} for v in vs},
            "dist-tags":{"latest":vs[-1]} if vs else {},
            "time":{v:f"202{i}-07-11T12:00:00.000Z" for i,v in enumerate(vs)}}


def route(body=None,packs=None):
    def send(url,method,path,headers,data):
        if method=="POST" and path==BULK:
            return Reply({"p":[advisory()]} if body is None else body)
        if method!="GET" or data:
            raise AssertionError((method,path,data))
        name=unquote(path[1:])
        result=(packs or {}).get(name,pack(name))
        return result if isinstance(result,Reply) else Reply(result)
    return send


def test(flags="",body=None,docs=None,files=None,env=None):
    return (Case(("audit --maxsockets=1 "+flags).strip(),files=project() if files is None else files,env=env or {}),
            route(body,docs))


FLAGS=("", "--silent","--json","--json --silent","--color=always","--parseable")


def individual():
    for flags,level,severity in product(FLAGS,("low","moderate","high","critical","none"),
                                        ("info","low","moderate","high","critical")):
        yield test(flags+" --audit-level="+level,{"p":[advisory(severity=severity)]})
    for flags in FLAGS:
        for spec in ["*","^1","1","1.0.0","~1.0.0",">=1.0.0 <1.0.2","latest","missing",
                     "file:../p","https://example.invalid/p.tgz","npm:p@1.0.0","npm:p@*"]:
            for v in ["*","1","<1.1.0",">=2"]:
                files=project({**SIMPLE,"":{**ROOT,"dependencies":{"p":spec}}})
                yield test(flags,{"p":[advisory(versions=v)]},files=files)
        for data in [
                [{}],[{"id":"test"}],[advisory(title="示例🚀",url=None)],[advisory(),advisory()],
                [advisory(),advisory(1,"<1.1.0","low"),advisory(5,"2","critical")],
                [advisory(),advisory(42,"1","critical")],[advisory(7,">=2"),advisory(9,"1")],
                [advisory(102,"*"),advisory(11,"*"),advisory(1002,"*")],
                [advisory(1,"1.0.0 || 1.0.2","critical"),advisory(2,"1","low")],
                [advisory(),advisory(17,"*","critical")]]:
            yield test(flags,{"p":data})
        for p in [pack("p",[]),pack("p",["1.1.0"]),pack("p",["1.0.0","1.1.0-beta.0","2.0.0"]),
                  pack("q"),pack("p",["bad"]),pack("p",["bad","1.0.0"]),{},
                  Reply({},404),Reply({"error":"missing"},403),Reply(b"bad"),
                  Reply(pack("p"),headers={"npm-notice":"example","cache-control":"no-store"}),
                  Reply(pack("p"),headers={"cache-control":"public,max-age=3600"})]:
            yield test(flags,docs={"p":p})
        for cutoff in ["2019-01-01","2021-01-01","2021-10-20","2024-01-01"]:
            for exempt in [""," --min-release-age-exclude=p"]:
                yield test(flags+" --before="+cutoff+exempt)
        for alias in ["p","@scope/pkg"]:
            files=project({"":{**ROOT,"dependencies":{"renamed":"npm:"+alias+"@1"}},
                           "node_modules/renamed":{"version":"1.0.0","name":alias}})
            yield test(flags,{alias:[advisory()]},files=files)


def nested():
    for spec,bundle,outer in product(["^1","^2","1.0.0","*","file:../p"],(True,False),("1","*","1.0.0")):
        tree={"":{**ROOT,"dependencies":{"q":outer}},
              "node_modules/p":{"version":"1.0.0"},"node_modules/q":{"version":"1.0.0","dependencies":{"p":spec}}}
        def parent(v,spec=spec,bundle=bundle):
            return ({"dependencies":{"p":spec},**({"bundleDependencies":["p"]} if bundle else {})}
                    if v!="2.0.0" else {})
        for flags in ("","--json","--color=always"):
            yield test(flags,docs={"q":pack("q",dep=parent)},files=project(tree))
    for flags in FLAGS:
        for cycle in (True,False):
            for branches in (True,False):
                nodes={"":{**ROOT,"dependencies":{"r":"1"}}}
                edges={"r":{"q":"1.0.0"},"q":{"p":"1.0.0"},"p":{"r":"1.0.0"} if cycle else {}}
                if branches:
                    edges["r"]["p"]="1.0.0"
                for name,dependencies in edges.items():
                    nodes["node_modules/"+name]={"version":"1.0.0","dependencies":dependencies}
                docs={n:pack(n,dep=lambda v: {"dependencies":edges[n]} if v=="1.0.0" else {}) for n in edges}
                # With both r -> p and q -> p, the parent checks also
                # race after p loads, in either the cyclic or acyclic graph.
                env = {"UV_THREADPOOL_SIZE":"1"} if branches else {}
                yield test(flags,docs=docs,files=project(nodes),env=env)
                # Both uncached packuments compete after asynchronous cache reads.
                # Order those reads equally for the two clients. Keep exact request order.
                yield test(flags,{"q":[advisory(98,"1.0.0","high")],"p":[advisory()]},docs,project(nodes),
                           env={"UV_THREADPOOL_SIZE":"1"})
        for p in [pack("q",[]),Reply({},404),pack("q")]:
            nodes={"":{**ROOT,"dependencies":{"q":"1"}},"node_modules/p":{"version":"1.0.0"},
                   "node_modules/q":{"version":"1.0.0","dependencies":{"p":"1.0.0"}}}
            yield test(flags,docs={"q":p},files=project(nodes))
        for scope in [""," -w a"," -w @s/b"]:
            yield test(flags+scope,{"p":[advisory(19,"<3")]},files=workspace())
        for arg in [""," --omit=dev"," --omit=optional"," --omit=peer"]:
            nodes={"":{**ROOT,"dependencies":{"p":"*","q":"1"},"devDependencies":{"r":"1"}},
                   "node_modules/p":{"version":"1.0.0"},"node_modules/q":{"version":"1.0.0","dependencies":{"p":"2"}},
                   "node_modules/q/node_modules/p":{"version":"2.0.0"},
                   "node_modules/r":{"version":"1.0.0","dependencies":{"p":"3"},"dev":True},
                   "node_modules/r/node_modules/p":{"version":"3.0.0","dev":True}}
            # The two parents can concurrently miss q and r after p is
            # fetched. Keep strict ordering for all three requests.
            env = {} if arg == " --omit=dev" else {"UV_THREADPOOL_SIZE":"1"}
            yield test(flags+arg,{"p":[advisory(33,"*"),advisory(44,"2","low")]},files=project(nodes),env=env)


def cases():
    return [*individual(),*nested()]


def check_audit_cli(npm,binary,isolated_env):
    check_registry_cases("audit_cli",cases(),npm,binary,isolated_env)
    release_age(npm,binary,isolated_env)
    cache_cycles(npm,binary,isolated_env)
    safeguards(npm,binary,isolated_env)


def recent_packument():
    doc = pack("p",("1.0.0","1.0.1"))
    doc["time"]["1.0.1"] = "2099-01-01T00:00:00.000Z"
    return {"p":doc}


def release_age(npm,binary,isolated_env):
    # test/lib/commands/audit.js: fixBlockedByReleaseAge reflects the wall
    # clock of each process. Keep the original bytes and bound that one value.
    body = {"p":[advisory(versions="<1.0.1")]}
    for exempt in (False,True):
        args = "--json --min-release-age=30" + (" --min-release-age-exclude=p" if exempt else "")
        case,handler = test(args,body,recent_packument(),env={"TZ":"UTC"})
        outputs = []
        with Registry(handler) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td)/"fixture"
            for label,cmd in [("npm",["node","--no-global-search-paths",npm/"bin/npm-cli.js"]),
                              ("vnpm",[binary])]:
                obs = run_cli(server,root,case,guard([server.server.server_port],cmd),isolated_env)
                raw = BIN.parent/"audit_cli-raw"/f"release-age-{exempt}-{label}"
                raw.mkdir(exist_ok=True,parents=True)
                (raw/"stdout").write_bytes(obs.stdout)
                (raw/"time").write_text(f"{obs.start} {obs.end}\n")
                if any("/_cacache/index-v5/" in k for k in obs.files):
                    obs.files = normalize_cache(obs.files,raw,obs.start,obs.end,pacote=True,audit=True)
                if (obs.code!=1 or obs.stderr or [r[:2] for r in obs.requests]!=[("POST",BULK),("GET","/p")] or
                        json.loads(gzip.decompress(obs.requests[0][3]))!={"p":["1.0.0"]}):
                    raise AssertionError(("audit release age",args,label,obs.result()))
                entry = json.loads(obs.stdout)["vulnerabilities"]["p"]
                if exempt:
                    if "fixBlockedByReleaseAge" in entry:
                        raise AssertionError(("exempt fix blocked",entry))
                    outputs.append(obs.result())
                else:
                    block = entry["fixBlockedByReleaseAge"]
                    stamp = block["before"]
                    if (block["version"]!="1.0.1" or obs.stdout.count(stamp.encode())!=1 or
                            not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z",stamp)):
                        raise AssertionError(("audit blocked fix",entry))
                    cutoff = datetime.strptime(stamp,"%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc)
                    now = round(cutoff.timestamp()*1000) + 30*86400000
                    if not obs.start <= now <= obs.end:
                        raise AssertionError(("audit cutoff outside process window",stamp,obs.start,obs.end))
                    before,_,after = obs.stdout.partition(stamp.encode())
                    outputs.append((obs.code,(before,after),obs.stderr,obs.files,obs.requests))
                shutil.rmtree(root)
        compare_results("audit "+args,*outputs)
    print("Audit: blocked and exempt fixes match with the 30-day cutoff checked against each process.")


def one_cycle(npm,binary,isolated_env,index):
    spec=("1.0.0","*","1")[index]
    tree={"":{**ROOT,"dependencies":{"q":"1"}},"node_modules/p":{"version":"1.0.0"},
          "node_modules/q":{"version":"1.0.0","dependencies":{"p":spec}}}
    first=["1.0.0","1.2.0"]
    expanded=first+["1.1.0","2.0.0"]
    steps=[(first,"1"),(first,"1"),(expanded,"1"),(expanded,"<1.1.0"),
           (expanded,"<1.1.0"),(first,"<1.1.0"),(first,"*"),(first,">=2"),(first,">=2")]
    expected=[]
    with Registry(lambda *args: handler(*args),accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        commands=(["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary])
        for mode in range(4):
            root=Path(td)/"fixture"
            root.mkdir()
            cwd,env=fixture(Case("",files=project(tree)),root,isolated_env)
            env.update(server.env())
            known=set()
            for step,(versions,span) in enumerate(steps):
                handler=route({"p":[advisory(versions=span,title="示例🚀")]},
                              {"p":pack("p",versions),"q":pack("q",dep=lambda v: {"dependencies":{"p":spec}}
                               if v=="1.0.0" else {})})
                cmd=commands[mode if mode<2 else (mode+step)%2]
                server.requests.clear()
                start=time.time_ns()//1_000_000
                run=subprocess.run(guard([server.server.server_port],[*cmd,"audit","--json"]),
                                   cwd=cwd,env=env,capture_output=True,timeout=40)
                end=time.time_ns()//1_000_000
                raw=BIN.parent/"audit_cli-raw"/f"cache-{index}-{mode}-{step}"
                files=normalize_cache(snapshot(root),raw,start,end,known,audit=True)
                result=(run.returncode,run.stdout,run.stderr,files,list(server.requests))
                if mode==0:
                    if bool(json.loads(run.stdout)["vulnerabilities"])!=(span!=">=2"):
                        raise AssertionError((index,step,result[:3]))
                    expected.append(result)
                else:
                    compare_results(f"cache {index}-{mode}-{step}",expected[step],result)
            shutil.rmtree(root)
    return 4*len(steps)


def cache_cycles(npm,binary,isolated_env):
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count=sum(pool.map(lambda i:one_cycle(npm,binary,isolated_env,i),range(3)))
    print(f"Audit advisory cache: {count} mixed-reader steps match.")


def safeguards(npm,binary,isolated_env):
    count=0
    for name,flags in product(["unrelated","@scope/different"],FLAGS):
        case=test(flags,{name:[advisory()]})
        a,b=pair("audit_cli",(f"guard-{count}",case),npm,binary,isolated_env)
        if (a[0]!=0 or b[0]!=1 or [req[1] for req in a[4]]!=[BULK,"/"+name.replace("/","%2f")] or
            a[4][:1]!=b[4] or any("/_cacache/" in k for k in b[3]) or
            ("--silent" not in flags and b"EAUDIT" not in b[2])):
            raise AssertionError((name,flags,a[:3],b[:3],a[4],b[4]))
        count+=1
    print(f"Audit scope: {count} unrelated registry requests refused independently.")
