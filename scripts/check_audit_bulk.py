"""audit: virtual trees, omissions, bulk encoding and endpoint failure handling."""
from concurrent.futures import ThreadPoolExecutor
import gzip
import json

from check_cli import Case,worker_count
from check_ls import installed,files as disk
from check_registry_cli import check_registry_cases,pair
from check_whoami import creds,TOKEN,BASIC,MIRROR,ini
from mock_registry import Reply

BULK="/-/npm/v1/security/advisories/bulk"
FLAGS=("","--silent","--color=always","--json","--json --silent","--parseable")
ROOT={"name":"fixture","version":"1.0.0","dependencies":{"p":"*"}}
SIMPLE={"":ROOT,"node_modules/p":{"version":"1.0.0"}}


def project(packages=SIMPLE,version=3,root=None,lock="package-lock.json",extra=None):
    info={"name":"fixture","version":"1.0.0","lockfileVersion":version,"requires":True,
          "packages":packages}
    return {"project/package.json":json.dumps(packages[""] if root is None else root),
            "project/"+lock:json.dumps(info)}|(extra or {})


def workspace():
    root={"name":"project","version":"1.0.0","workspaces":["lib/*"],
          "dependencies":{"main":"1","share":"2"}}
    a={"name":"a","version":"1.0.0","dependencies":{"p":"^1","share":"2"}}
    b={"name":"@s/b","version":"2.0.0","dependencies":{"q":"*","p":"^2"}}
    nodes={"":root,"lib/a":a,"lib/b":b,"node_modules/main":{"version":"1.0.0"},
          "node_modules/p":{"version":"1.0.1","dependencies":{"sub":"*"}},
          "node_modules/sub":{"version":"1.0.0"},"node_modules/share":{"version":"2.0.0"},
          "lib/b/node_modules/p":{"version":"2.0.0"},"node_modules/q":{"version":"3.0.0"},
          "node_modules/a":{"link":True,"resolved":"lib/a"},"node_modules/@s/b":{"link":True,"resolved":"lib/b"}}
    return project(nodes,extra=disk({"lib/a":a,"lib/b":b}))


def trees():
    yield project()
    yield project(lock="npm-shrinkwrap.json")
    yield project({"":ROOT})
    yield project({"":{}})
    yield project({"":ROOT,"node_modules/p":{}})
    yield project({"":ROOT,"node_modules/p":{"link":True,"resolved":"lib/p"}})
    yield project({"":ROOT,"node_modules/p":{"link":True,"resolved":"lib/p"},
                   "lib/p":{"version":"1.0.1","dependencies":{"a":"1"}},
                   "lib/p/node_modules/a":{"version":"1.1.0","dev":True}})
    yield project({"":ROOT,"node_modules/p":{"name":"@user/real","version":"1.0.0"},
                   "node_modules/q":{"name":"@user/real","version":"1.1.0"},
                   "node_modules/q/node_modules/r":{"name":"@user/real","version":"1.0.0"}})
    yield project({"":ROOT,"node_modules/10":{"version":"2.0.0"},"node_modules/foo":{"version":"1"},
                   "node_modules/3":{"version":"0.0.0-alpha.4"},"node_modules/p":{"version":"1.0.0"}})
    yield project(installed(),version=2)
    yield project(installed(),version=3,root=ROOT)
    yield project(installed(),version=3,extra=disk(installed()))
    yield project({"":ROOT,"node_modules/p":{"version":"1.0.0","dependencies":{"fixture":"*"}},
                   "node_modules/fixture":{"version":"2.0.0"}})
    yield workspace()
    p=installed()
    for k,field in [("@org/c","dev"),("d","optional"),("p","peer"),("a","devOptional")]:
        p["node_modules/"+k][field]=True
    p["node_modules/extra"]={"version":"3.4.1","extraneous":True}
    yield project(p)


def route(reply=None):
    def handler(url,method,path,headers,body):
        if method!="POST" or not path.endswith(BULK):
            raise AssertionError((method,path))
        if headers.get("content-encoding")!="gzip" or headers.get("content-type")!="application/json":
            raise AssertionError(headers)
        payload=json.loads(gzip.decompress(body))
        if not payload or any(not v or len(v)!=len(set(v)) for v in payload.values()):
            raise AssertionError(payload)
        return reply or Reply()
    return handler


def cases():
    for files in trees():
        for extra in ("","--omit=dev","--production","--omit=dev --omit=optional","--omit=optional",
                      "--omit=peer","--omit=dev --include=dev","--omit=dev --omit=peer --omit=optional",
                      "--offline","--package-lock-only","--dry-run","--no-workspaces"):
            for flag in ("","--json"):
                yield Case(f"audit {extra} {flag}",files=files),route()
    for flag in FLAGS:
        for extra in ("","--offline","--no-audit","--audit-level=none","--audit-level=critical","extra words",
                      "--prefer-offline","--dry-run","--force","--global","--global --audit",
                      "fix --no-package-lock","signatures --global","--scope=s","--otp=123456","--registry={URL}mirror/"):
            files=project(extra=creds(TOKEN,extra=MIRROR+ini(BASIC,"mirror/")))
            yield Case(f"audit {extra} {flag}",files=files),route()
        for raw in (None,"","{}","{","[]",'{"lockfileVersion":4}',"null",
                    json.dumps({"lockfileVersion":1,"dependencies":{"x":{"version":"1.2.3"}}})):
            files={} if raw is None else {"project/package-lock.json":raw}
            yield Case(f"audit {flag}",files=files),route()
        for opts in ("--workspaces","--no-workspaces","-w a","-w @s/b","-w a -w @s/b",
                     "--include-workspace-root -w @s/b","-w missing","-w lib/a --omit=dev"):
            yield Case(f"audit {flag} {opts}",files=workspace()),route()
        yield Case(f"audit {flag}",files=workspace(),cwd="project/lib/b"),route()
        for reply in (Reply({}),Reply({"p":[]}),Reply(None),Reply(False),Reply(42),Reply([]),
                      Reply({"p":3}),Reply({"p":{}}),Reply({"p":None}),Reply({"p":[None]}),
                      Reply({},headers={"npm-notice":"Bulk notice"}),Reply(b"bad json"),Reply(b"{"),
                      Reply(b"",204),Reply(b"xx",400),Reply({},404),Reply({"error":"unavailable"},403),
                      Reply(b"server error",500,{"content-type":"text/plain"}),Reply({"message":"limited"},429),
                      Reply({},401,{"www-authenticate":"Bearer"}),Reply({},401,{"www-authenticate":"OTP"}),
                      Reply({},401,{"www-authenticate":"ipaddress"}),Reply({},401,{"www-authenticate":"Basic"}),
                      Reply("not allowed",400),Reply({},500,{"npm-notice":"test","x-other":"abc"}),
                      Reply(None,500),Reply([1,2],409),Reply({"test":"x"},404)):
            yield Case(f"audit {flag}",files=project()),route(reply)
        for raw in ({},{"dependencies":{}},{"name":"x","version":"1.0.0"}):
            yield Case(f"audit --no-package-lock {flag}",files=project(root=raw)),route()
        for auth in ("",TOKEN,BASIC):
            for args in ("--no-package-lock","--no-package-lock --offline","--no-package-lock --package-lock-only"):
                def lookup(url,m,p,h,b):
                    if m=="POST":
                        return route()(url,m,p,h,b)
                    if p!="/p":
                        raise AssertionError(p)
                    return Reply({"name":"p","dist-tags":{"latest":"1.0.1"},
                                  "versions":{"1.0.1":{"name":"p","version":"1.0.1",
                                  "dist":{"tarball":url+"p/-/p-1.0.1.tgz"}}}})
                yield Case(f"audit {args} {flag}",files=project(extra=creds(auth))),lookup


def check_audit_bulk(npm,binary,isolated_env):
    check_registry_cases("audit_bulk",list(cases()),npm,binary,isolated_env)
    guard_cases(npm,binary,isolated_env)


def guard_cases(npm,binary,isolated_env):
    def check(item):
        flag,kind=item
        content=project(extra=creds())
        command=Case(f"audit {flag}",files=content)
        def respond(url,method,path,headers,body):
            if path=="/other":
                return Reply()
            if isinstance(kind,int):
                return Reply({},kind,{"location":url+"other"})
            return Reply({"error":"echo sample-token"},403,{"npm-notice":"sample-token",
                "set-cookie":"session=fixture","x-custom":"echo sample-token","x-ok":"retained"})
        a,b=pair("audit_bulk",(f"guard-{kind}",(command,respond)),npm,binary,isolated_env)
        def fail():
            raise AssertionError((item,a[:3],b[:3],a[4],b[4]))
        if (b[0]!=1 or a[3]!=b[3] or len(b[4])!=1 or a[4][:1]!=b[4] or
                json.loads(gzip.decompress(b[4][0][3]))!={"p":["1.0.0"]} or
                any(s in b[1]+b[2] for s in (b"sample-token",b"session=fixture"))):
            fail()
        if kind=="secret":
            if a[0]!=1 or a[4]!=b[4] or b"sample-token" not in a[1] or b"***" not in b[1]:
                fail()
            if "--json" in flag:
                original=json.loads(a[1])
                current=json.loads(b[1])
                if (original["headers"]["set-cookie"]!=["session=fixture"] or
                        "set-cookie" in current["headers"] or current["headers"]["x-ok"]!=["retained"] or
                        current["headers"]["npm-notice"]!=["***"] or current["headers"]["x-custom"]!=["echo ***"] or
                        current["body"]!={"error":"***"}):
                    fail()
        else:
            if a[0]!=0 or len(a[4])!=2 or a[4][1][1]!="/other":
                fail()
            method,_,headers,body=a[4][1]
            if kind in (307,308):
                if method!="POST" or body!=a[4][0][3]:
                    fail()
            elif method!="GET" or body:
                fail()
            if flag!="--silent" and b"redirected audit" not in b[1]+b[2]:
                fail()
    items=list((f,k) for f in FLAGS for k in (301,302,303,307,308,"secret"))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check,items))
    print(f"Audit: {len(items)} inventory redirect and error disclosure safeguards checked.")
