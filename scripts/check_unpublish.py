"""Unpublish version guards and the complete revisioned protocol on loopback."""

from urllib.parse import unquote
import json

from check_cli import Case
from check_publish_cli import APP, project
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply

VERSIONS = ("1.2.3","1.0.0","1.1.0")
FLAGS = ("","--force","--json","--dry-run --json","--silent","--color=always --force")


def document(base,name,versions=VERSIONS,**overrides):
    short = name.split("/")[-1]
    data = {v:{"name":name,"version":v,"extra":True,
               "dist":{"tarball":f"{base}{name}/-/{short}-{v}.tgz"}} for v in versions}
    return {"_id":name,"name":name,"_rev":"4-abc","versions":data,"description":"包",
            "dist-tags":{"latest":"1.2.3","next":"1.2.3","beta":"1.1.0","dev":"other"},
            "_attachments":{"retained":"unrelated"},"_revisions":{"start":4},"time":{}}|overrides


def route(versions=VERSIONS, mutate=None, errors=None, difference=None):
    after = None
    def reply(base,method,path,headers,body):
        nonlocal after
        if "pacote-pkg-id" in headers:
            after = None
            phase = "full" if headers["accept"]=="application/json" else "guard"
        elif method=="GET":
            phase = "confirm" if after is not None else "read"
        elif method=="PUT":
            phase = "put"
        else:
            phase = "tar" if after is not None else "remove"
        if errors and phase in errors:
            return errors[phase]
        if method=="PUT":
            after = json.loads(body) | {"_rev":"5-updated"}
            return Reply({"ok":True,"rev":"5-updated"})
        if method=="DELETE":
            return Reply({"ok":True})
        key = path.split("?")[0].removeprefix("/")
        parent,_,raw = key.rpartition("/")
        url = base + (parent+"/" if parent else "")
        pkg = after if after is not None else document(url,unquote(raw),versions)
        return Reply(mutate(phase,pkg) if mutate else pkg)
    # An explicit 2xx override replaces a registry operation. In particular
    # a PUT override does not apply the update to the subsequent read.
    reply.difference = difference or next((k for k,v in (errors or {}).items()
                                           if v.status==200 and
                                           (k=="put" or (k in ("read","confirm") and v.body=={}))),None)
    return reply


def cases():
    # test/lib/commands/unpublish.js: usage, ranges, count, dry run and force.
    def no_versions(phase,pkg):
        return {k:v for k,v in pkg.items() if k!="versions"}
    yield Case("unpublish p@1.2.3",files=project()),route(mutate=no_versions)
    for arg in ("","p","p@","p@*","p@1.2.3","p@1.0.0","p@1.1.0","p@7.0.0","p@v1.2.3",
                "p@1.2.3+build","p@latest","p@1.x","p@^1.2.3","p@npm:q","p x","./q","bad spec@2",
                "@s/p@1.2.3","@s/p","@s/p@*","p@1.2.3 --otp=0123","p@1.2.3 --before=2021-01-01"):
        for flag in FLAGS:
            for data in ({},project()):
                yield Case(f"unpublish {arg} {flag}",files=data),route()
    for data in [project(APP|{"version":"v1.2.3+build"}),project({"name":"p"}),project({"version":"1.2.3"}),
                 project({}),project({"name":"p","version":"1.x"}),project(APP|{"bin":"missing"}),
                 project({"name":2}),project(APP|{"private":True}),project(APP|{"name":" p "}),
                 project(APP|{"name":"fs"}),{"project/package.json":"{"},{"project/package.json":"null"}]:
        for arg in ("","p@1.2.3","p","q@1.2.3"):
            for flag in ("","--force","--dry-run --json"):
                yield Case(f"unpublish {arg} {flag}",files=data),route()
    # libnpmpublish/test/unpublish.js: preserve fields and unrelated tags,
    # recompute latest, rebuild metadata and delete only the requested tgz.
    for versions in ([],["1.2.3"],["1.0.0"],["1.2.3","1.0.0"],["1.2.3","0.9.1","2.0.0-alpha"],
                     ["1.2.3","1.1.0","1.1.0+other"],["1.2.3","v1.0.0","01.2.0"],
                     ["1.2.3","1.2.1","2.0.0-rc.2","2.0.0-rc.11"]):
        for arg in ("","p","p@1.2.3","p@1.0.0","@s/p@1.2.3"):
            for flag in FLAGS:
                yield Case(f"unpublish {arg} {flag}",files=project()),route(versions)
    for tags in ({},{"dev":"1.2.3"},{"latest":"1.0.0","beta":"1.2.3"},{"latest":"1.2.3","0":"1.2.3"},
                 {"latest":"1.2.3","tag":"1.1.0","weird":True},None):
        for f in ("","--dry-run","--json"):
            yield Case(f"unpublish p@1.2.3 {f}"),route(mutate=lambda phase,pkg,t=tags:pkg|{"dist-tags":t})
    for phase in ("guard","read","put","confirm","tar","remove"):
        arg = "p --force" if phase=="remove" else "p@1.2.3"
        for res in (Reply({"error":"absent"},404),Reply({"error":"denied"},403),
                    Reply({},401,{"www-authenticate":"OTP"}),Reply({},409),Reply({},500),
                    Reply(b"bad"),Reply({},200,{"npm-notice":"notice"})):
            for f in ("","--json","--color=always"):
                yield Case(f"unpublish {arg} {f}",files=project()),route(errors={phase:res})
    for res in (Reply({"error":"absent"},404),Reply({},403),Reply(b"?"),Reply(None)):
        for cmd in ("p@1.2.3","@s/p@1.2.3","p --force"):
            yield Case(f"unpublish {cmd} --json"),route(errors={"guard":Reply({},404),"full":res})
    for name in ("p","@s/p"):
        for cfg in ({"registry":"{URL}mirror/"},{"@s:registry":"{URL}nested/"},{"mystery":"x","tag":"dev"}):
            data = project(APP|{"name":name,"publishConfig":cfg})
            for flag in ("","--dry-run","--json --force","--registry={URL}"):
                for arg in ("",name+"@1.2.3","other@1.2.3"):
                    nested = "@s:registry" in cfg and name=="@s/p" and arg!="other@1.2.3" and "--dry-run" not in flag
                    yield Case(f"unpublish {arg} {flag}",files=data),route(difference="nested" if nested else None)
    for arg in ("","p","@s/p"):
        cfg = {"registry":"{URL}mirror/"}
        if not arg:
            cfg["other"] = "not defined"
        home = "{AUTH_SCOPE}mirror/:_authToken=fixture-mirror\n"
        if arg=="@s/p":
            home += "@s:registry={URL}mirror/\n"
        data = project(APP|{"publishConfig":cfg})|{"home/.npmrc":home}
        yield Case(f"unpublish {arg} --force",files=data),route(("1.2.3",))
    # The third project's directory differs from its name. Each has a single release.
    tree = project(APP|{"workspaces":["workspace-a","workspace-b","workspace-c"]})
    versions = {}
    for folder,suffix in (("a","a"),("b","b"),("c","n")):
        name,version = "workspace-"+suffix,"1.2.3-"+suffix
        versions[name] = version
        tree[f"project/workspace-{folder}/package.json"] = json.dumps({"name":name,"version":version})
    def last_version(phase,pkg):
        version = versions[pkg["name"]]
        return pkg|{"versions":{version:pkg["versions"][version]},"dist-tags":{"latest":version}}
    yield Case("unpublish --workspaces --force",files=tree),route(tuple(versions.values()),mutate=last_version)
    root = project(APP|{"workspaces":["ws/*"]}) | {
        "project/ws/a/package.json":json.dumps(APP|{"name":"a"}),
        "project/ws/b/package.json":json.dumps(APP|{"name":"@s/b"}),
    }
    for where,cwd in (("--workspaces","project"),("-w @s/b","project"),("","project/ws/a"),
                      ("--workspaces --include-workspace-root","project")):
        for arg in ("","a","q@1.2.3"):
            for flag in ("","--force","--dry-run --json"):
                yield Case(f"unpublish {arg} {where} {flag}",cwd=cwd,files=root),route()


def check_unpublish(npm,binary,isolated_env):
    same, safety = [], []
    for c,handler in cases():
        if handler.difference:
            safety.append((handler.difference,c,handler))
        else:
            same.append((c,handler))
    check_registry_cases("unpublish",same,npm,binary,isolated_env)
    boundaries(safety,npm,binary,isolated_env)


def boundaries(safety,npm,binary,isolated_env):
    def paths(r):
        return [(m,p) for m,p,_,_ in r[4]]

    def changed(phase,pkg,when,delta):
        return pkg|delta if phase==when else pkg

    if len(safety)!=18:
        raise AssertionError(("guard cases",len(safety)))
    for flag in ("","--json"):
        c = Case("unpublish p@1.2.3 "+flag,files=project())
        for phase,delta,kind in [
            ("read",{"versions":{"1.2.3":{}}},"last"),
            ("read",{"_rev":"../wrong"},"revision"),
            ("read",{"name":"other"},"different"),
            ("confirm",{"_rev":".."},"unsafe"),
            ("confirm",{"versions":{"1.2.3":{}}},"republished"),
        ]:
            handler = route(mutate=lambda step,p,w=phase,d=delta:changed(step,p,w,d))
            safety.append((kind,c,handler))
        for other in ("other/-/other-1.2.3.tgz","p/-/p-1.0.0.tgz","-/user/account"):
            def unrelated(step,pkg,path=other):
                if step=="read":
                    pkg["versions"]["1.2.3"]["dist"]["tarball"]="https://cdn.invalid/"+path
                return pkg
            handler = route(mutate=unrelated)
            handler.unrelated = other
            safety.append(("unrelated",c,handler))
        safety.append(("redirect",c,route(errors={"put":Reply({},307,{"location":"/other"})})))
        safety.append(("offline",Case(c.args+" --offline",files=project()),route()))

    for i,(kind,c,handler) in enumerate(safety):
        a,b = pair("unpublish",(f"guard-{i}",(c,handler)),npm,binary,isolated_env)
        start = [("GET","/p?write=true")]*2
        update = start + [("PUT","/p/-rev/4-abc"),("GET","/p?write=true")]
        full = update + [("DELETE","/p/-/p-1.2.3.tgz/-rev/5-updated")]
        if a[3]!=b[3]:
            raise AssertionError((kind,c,a,b))
        if kind=="nested":
            last = "/nested/@s/p/-/p-1.2.3.tgz/-rev/5-updated"
            if (a[:4]!=b[:4] or a[0]!=0 or a[4][:-1]!=b[4][:-1] or len(a[4])!=5 or
                    a[4][-1][:2]!=("DELETE","/nested"+last) or b[4][-1][:2]!=("DELETE",last) or
                    a[4][-1][2:]!=b[4][-1][2:]):
                raise AssertionError((kind,c,a,b))
            continue
        expected,code = start,b"EUNPUBLISH"
        if kind=="offline":
            expected,code = [],b"ENOTCACHED"
        elif kind in ("read","last"):
            code = b"EUSAGE"
        elif kind in ("put","confirm","unsafe","republished"):
            expected = update
        elif kind=="redirect":
            expected,code = update[:3],b"EUNSAFEREDIRECT"
        if kind=="redirect":
            if (a[0]!=1 or b"EMAXREDIRECT" not in a[2] or
                    (json.loads(a[1])["error"]["code"]!="EMAXREDIRECT" if "--json" in c.args else a[1])):
                raise AssertionError((kind,c,a[:3]))
        elif a[:2]!=(0,b"- p@1.2.3\n"):
            raise AssertionError((kind,c,a[:3]))
        if (b[0]!=1 or paths(b)!=expected or a[4][:len(expected)]!=b[4]
                or code not in b[2] or (json.loads(b[1])["error"]["code"]!=code.decode() if "--json" in c.args else b[1])):
            raise AssertionError((kind,c,a,b))
        upstream = full
        if kind in ("read","last"):
            upstream = start+[("DELETE","/p/-rev/"+("undefined" if kind=="read" else "4-abc"))]
        elif kind=="put":
            upstream = update+[("DELETE","/p/-/p-1.2.3.tgz/-rev/4-abc")]
        elif kind=="confirm":
            upstream = update+[("DELETE","/p/-/p-1.2.3.tgz/-rev/undefined")]
        elif kind=="unsafe":
            upstream = update+[("DELETE","/p/-/p-1.2.3.tgz/")]
        elif kind=="revision":
            upstream = start+[("PUT","/p/wrong")]+full[3:]
        elif kind=="redirect":
            upstream = update[:3]+[("PUT","/other")]*20
        elif kind=="unrelated":
            raw = "/" + handler.unrelated
            upstream = update+[("DELETE",raw+"/-rev/5-updated")]
        if paths(a)!=upstream:
            raise AssertionError((kind,c,paths(a),upstream))
    print(f"Unpublish safety: {len(safety)} independent revision, URL, redirect and offline cases.")
