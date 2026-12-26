"""test/lib/commands/owner.js. Mock scopes, profile normalization and revision conflicts."""
from urllib.parse import unquote
import json
import re
import time
from check_cli import Case
from check_membership import DATA
from check_registry_cli import check_registry_cases,pair
from check_trace import normalize
from mock_registry import Reply

FLAGS=("", "--json", "--silent", "--color=always","--otp=123456")
ALICE={"name":"alice","email":"alice@example.invalid","type":"owner"}
BOB={"name":"bob","email":"bob@example.invalid","other":1}
WS={"project/package.json":'{"name":"parent","workspaces":["a","b"]}',
    "project/a/package.json":'{"name":"a","version":"1.0.0"}',
    "project/b/package.json":'{"name":"@s/b","version":"2.0.0"}'}


def registry(owners=(ALICE,),where="",res=None,extra=None):
    def route(url,method,path,headers,body):
        if "/-/user/" in path:
            if where=="user":
                return res
            user=unquote(path.split("org.couchdb.user:")[1])
            return Reply({"name":user,"email":user+"@example.invalid","ignored":"field"})
        if method=="PUT":
            return res if where=="write" else Reply({"ok":True})
        if where=="pkg":
            return res
        name=unquote(path.split("/")[-1])
        obj={"_id":name,"name":name,"_rev":"2-current","dist-tags":{"latest":"1.0.0"}}
        if owners is not None:
            obj["maintainers"]=owners
        return Reply(obj|(extra or {}))
    return route


def cases():
    local={"project/package.json":'{"name":"@s/pkg"}'}
    for cmd in ("","list","ls","add","add bob","rm","rm alice","list --global","add bob --global",
                "add bob pkg --global","ls pkg","list pkg@1","ls pkg@next","ls @s/p --scope=@s",
                "ls pkg@invalid@tag","rm bob @s/pkg","remove bob @s/pkg","add bob @s/pkg",
                "add bob @s/pkg@1.2.3","add bob pkg --scope=@s","rm alice @s/pkg@latest",
                "add bob pkg extra","ls pkg extraneous","invalid pkg","set bob pkg","ls ^1",
                "ls pkg --offline","rm bob pkg --offline","ls ./folder","ls ./folder --allow-directory=none"):
        for flag in FLAGS:
            for files in (DATA,local):
                yield Case(f"owner {cmd} {flag}",files=files),registry()
    for key in ("ls","add bob","rm bob"):
        for doc in ("{}","invalid",'{"name":"@s/child"}','{"name":null}'):
            yield Case(f"owner {key}",files=DATA|{"project/package.json":doc}),registry()
    for roster in ([],[ALICE],[BOB],[ALICE,BOB],[BOB,ALICE,BOB],[BOB,BOB],None,False,
                   [None],{"length":1},"invalid",[{"name":"alice"}],[{"name":"bob","email":None}]):
        for flag in ("","--json","--color=always"):
            for cmd in ("ls","add bob","rm bob","remove alice","add alice"):
                yield Case(f"owner {cmd} pkg {flag}",files=DATA),registry(roster)
    for cmd in ("add a+b", "add a/b","add @bob","add %bob","add 中文","add name:test"):
        for rev in ("1-abc","with/slash","plus+name","encoded%2F"):
            yield Case(f"owner {cmd} @s/p",files=DATA),registry(extra={"_rev":rev})
    for stage in ("user","pkg","write"):
        for res in (Reply({},404),Reply({"error":"no access"},403),Reply({},401,{"www-authenticate":"OTP"}),
                    Reply({},401,{"www-authenticate":"Bearer"}),Reply({},500),Reply({"reason":"stale"},409),
                    Reply(b"bad json"),Reply(b""),Reply(None),Reply(b"",204)):
            for flag in ("","--json","--color=always","--silent"):
                for cmd in (("add bob","ls","rm alice") if stage=="pkg" else ("add bob","rm alice")):
                    yield Case(f"owner {cmd} pkg {flag}",files=DATA),registry([ALICE,{"name":"other"}],stage,res)
    for opt in ("--workspaces","--workspaces --include-workspace-root","-w a","-w @s/b","-w nope",""):
        for cmd in ("ls","list","ls pkg","list pkg","rm bob","rm alice pkg","add bob","add bob pkg","invalid"):
            for f in ("","--json"):
                yield Case(f"owner {cmd} {opt} {f}",files=DATA|WS,cwd="project" if opt else "project/b"),registry()


def check_owner(npm,binary,isolated_env):
    check_registry_cases("owner",list(cases()),npm,binary,isolated_env)
    diagnostics(npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
    check_registry_cases("owner",list(completions()),npm,binary,isolated_env)


def checked_trace(result, start, end):
    """Match each HTTP line to its request before replacing its duration.

    Keep the raw results from pair intact. Only the checked run timestamp
    and the individually bounded durations may differ across invocations.
    """
    stderr = normalize((*result[:4], start, end))[2]
    requests = iter(result[4])

    def measured(match):
        request = next(requests, None)
        if request is None:
            raise AssertionError("unexpected owner HTTP event")
        method, path, headers, _ = request
        prefix = f"{method} 200 http://{headers['host']}{path} ".encode()
        suffix = b" (cache skip)" if method == "GET" else b""
        if (match[1] != prefix or match[3] != suffix or
                int(match[2]) > int((end-start)*1000) + 2):
            raise AssertionError("owner request trace or duration")
        return prefix + b"<MS>ms" + suffix + b"\n"

    clean = re.sub(rb"((?:GET|PUT) 200 http://127\.0\.0\.1:\d+/\S+ )(\d+)ms([^\n]*)\n",
                   measured, stderr)
    if next(requests, None) is not None:
        raise AssertionError("missing owner HTTP event")
    return clean


def diagnostics(npm, binary, isolated_env):
    # owner.js #12, #20, #21. A mistaken lookup against the default registry
    # would resolve a different user, who is already on the scoped roster.
    def scoped(url, method, path, headers, body):
        if path == "/-/user/org.couchdb.user:bob":
            return Reply(ALICE)
        return registry([ALICE, {"name": "other"}])(url, method, path, headers, body)

    local = DATA | {"project/package.json": '{"name":"@s/pkg"}'}
    duplicate = registry([ALICE | {"email": "first@example.invalid"}, ALICE])
    entries = [
        ("add alice pkg", DATA, registry(), "pkg", "Already a package owner: alice <alice@example.invalid>"),
        ("add alice pkg", DATA, duplicate, "pkg", "Already a package owner: alice <first@example.invalid>"),
        ("rm bob pkg", DATA, registry(), "pkg", "Not a package owner: bob"),
        ("rm bob @s/pkg", DATA, scoped, "@s/pkg", "Not a package owner: bob"),
        ("remove bob @s/pkg", DATA, scoped, "@s/pkg", "Not a package owner: bob"),
        # #22 and #35. Remove one of two maintainers using only the current
        # package name or the implicit workspace name.
        ("rm alice", local, registry([ALICE, BOB]), "@s/pkg", ""),
        ("rm alice", DATA | WS, registry([ALICE, BOB]), "a", ""),
    ]
    count = 0
    for cmd, files, route, package, message in entries:
        for flags in ("http", "info", "verbose", "info --json", "info --color=always"):
            cwd = "project/a" if package == "a" else "project"
            case = Case(f"owner {cmd} --loglevel={flags}", cwd=cwd, files=files)
            start = time.time()
            a, b = pair("owner", (f"trace-{count}", (case, route)), npm, binary, isolated_env)
            end = time.time()
            out = b"" if message else f"- alice ({package})\n".encode()
            if a[:2] != (0, out) or b[:2] != a[:2] or a[3:] != b[3:]:
                raise AssertionError((count, "owner status, output, fixtures or requests"))
            prefix = "/mirror" if package.startswith("@") else ""
            path = prefix + "/" + package.replace("/", "%2f")
            user = prefix + "/-/user/org.couchdb.user:" + cmd.split()[1]
            operations = [("GET", user), ("GET", path)]
            if not message:
                operations.append(("PUT", path + "/-rev/2-current"))
            if [(r[0], r[1]) for r in a[4]] != operations or any(r[3] for r in a[4][:2]):
                raise AssertionError((count, "owner method, target or unexpected write"))
            if not message and json.loads(a[4][-1][3]) != {
                    "_id": package, "_rev": "2-current", "maintainers": [BOB]}:
                raise AssertionError((count, "owner revision or remaining maintainers"))
            if message and a[2].count(message.encode()) != int(flags != "http"):
                raise AssertionError((count, "owner information level"))
            if checked_trace(a, start, end) != checked_trace(b, start, end):
                raise AssertionError((count, "owner full stderr"))
            count += 1
    # #25 and #28. Validate the usage error before making any request.
    for args, files in [("rm alice --global", local), ("--workspace=a", DATA | WS)]:
        case = Case("owner " + args, files=files)
        a, b = pair("owner", (f"usage-{count}", (case, registry())), npm, binary, isolated_env)
        if a != b or a[:2] != (1, b"") or b"EUSAGE" not in a[2] or a[4]:
            raise AssertionError((args, "owner usage"))
        count += 1
    print(f"Owner: {count} full command traces, scoped lookups, updates and usage failures checked.")


def boundaries(npm,binary,isolated_env):
    count=0
    user="/-/user/org.couchdb.user:bob"
    path="/pkg/-rev/2-current"
    def redirect(stage):
        def route(url,method,where,headers,body):
            if where==stage:
                return Reply({},307,{"location":"/redirect"})
            if where=="/redirect":
                where=stage
            return registry()(url,method,where,headers,body)
        return route

    for flag in ("","--json","--color=always"):
        for kind,reply,options,final,steps in [
            ("user",registry(where="user",res=Reply({"name":"someone","email":"x"})),"",path,2),
            ("empty",registry(where="user",res=Reply({})),"",path,2),
            ("name",registry(extra={"name":"other"}),"",path,2),
            ("id",registry(extra={"_id":"other"}),"",path,2),
            ("missing",registry([{}]),"",path,2),
            ("revision",registry(extra={"_rev":None}),"","/pkg/-rev/null",2),
            ("empty-rev",registry(extra={"_rev":""}),"","/pkg/-rev/",2),
            ("dot",registry(extra={"_rev":"."}),"","/pkg/-rev/",2),
            ("up",registry(extra={"_rev":".."}),"","/pkg/",2),
            ("preview",registry(),"--dry-run",path,2),
            ("redirect-user",redirect(user),"",path,1),
            ("redirect-doc",redirect("/pkg"),"",path,2),
            ("redirect-write",redirect(path),"","/redirect",3),
        ]:
            c=Case(f"owner add bob pkg {flag} {options}",files=DATA)
            a,b=pair("owner",(f"safe-{count}",(c,reply)),npm,binary,isolated_env)
            expected=[user,"/pkg",path]
            if kind.startswith("redirect"):
                expected.insert(steps,"/redirect")
            expected[-1]=final
            msg = (b"Dry run, no package owners changed" if kind=="preview" else
                   b"EOWNERMUTATE" if steps==3 else b"EUNSAFEREDIRECT" if kind.startswith("redirect") else
                   b"EOWNERUNSAFE")
            if (a[:3]!=(0,b"+ bob (pkg)\n",b"") or b[0]!=int(kind!="preview") or msg not in b[2] or
                    b[3]!=a[3] or b[4]!=a[4][:steps] or [r[1] for r in a[4]]!=expected
                    or a[4][-1][0]!="PUT" or any(r[0]!="GET" for r in b[4][:2])):
                raise AssertionError((kind,a,b))
            count+=1
    print(f"Owner: {count} distinct identity, revision, preview and redirect checks passed.")


def suggest(url,method,path,headers,body):
    if method!="GET" or body or headers["npm-command"]!="completion":
        raise AssertionError((method,path,body,headers))
    if path.endswith("/-/whoami"):
        return Reply({"username":"bob"})
    if path.endswith("/package"):
        return Reply({"pkg":"write","package":"read","other":"write","@s/p":"read-write"})
    return Reply({"maintainers":[ALICE,BOB],"versions":{"1.0.0":{},"2.1.0":{},"2.2.0":{}}})


def completions():
    from check_completion import candidate
    # owner.js #41 and unpublish.js #28-31. Distinguish empty successful
    # documents from transport errors and from missing fields.
    local = DATA | {"project/package.json": '{"name":"pkg"}'}
    yield candidate(["npm", "owner", "rm", ""], files=local), registry([])
    for word, names in [("pkg", ["pkg"]), ("pkg", ["pkg", "pkga", "pkgb"]),
                        ("pkg", []), ("", ["pkg", "pkga"])]:
        def packages(url, method, path, headers, body, names=names):
            if method != "GET" or body or headers["npm-command"] != "completion":
                raise AssertionError("unexpected unpublish completion operation")
            if path.endswith("/-/whoami"):
                return Reply({"username": "bob"})
            if path.endswith("/package"):
                return Reply(dict.fromkeys(names, "write"))
            if path == "/pkg?write=true" and names == ["pkg"]:
                return Reply({"versions": {}})
            raise AssertionError("unexpected version lookup")
        yield candidate(["npm", "unpublish", word], files=DATA), packages
    for words in ("owner ","owner a","ow ","author ","ow rm ","owner rm ","owner rm a","owner rm z",
                  "owner ls ","owner add ","owner rm alice ","owner --global rm ","owner --offline rm ",
                  "--scope=@s owner rm ","unpublish ","unpublish p","unpublish pack","unpublish pkg",
                  "unpublish pkg@2","unpublish @s/p","unpublish @s/p@1","unpublish xyz","unpublish other ",
                  "unpublish --offline other","--offline unpublish other","unpublish --force ","unpub o","unp "):
        for extra in ({"project/package.json":'{"name":"pkg"}'},{"project/package.json":'{"name":"@s/p"}'},{}):
            for files in (DATA,{}):
                yield candidate(["npm",*words.split(" ")],files=files|extra),suggest
    for words in ("owner rm ","unpublish ","unpublish p","unpublish pkg@"):
        for res in (Reply({},404),Reply({},403),Reply({},500),Reply({}),Reply(None),Reply(b"bad json")):
            yield candidate(["npm",*words.split(" ")],files=WS|DATA),res
