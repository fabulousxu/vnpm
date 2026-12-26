"""The stage API is exercised only with synthetic identities on the loopback registry."""

from urllib.parse import parse_qs, urlsplit

from check_cli import Case
from check_publish_cli import CREDS, project, route as publish_route
from check_registry_cli import pair, check_registry_cases
from mock_registry import Reply


ID = "1de6f3db-2ed9-4d72-b3dd-8f0e2b474a2f"
ITEM = {"id":ID,"packageName":"@npmcli/example-package","version":"1.2.3","tag":"latest",
        "createdAt":"2026-03-16T09:00:00.000Z","actor":"octocat","actorType":"user",
        "shasum":"4f7f5f1d5bcf2f72f6e4d6c4f3b2812d8a2f6c19","status":"validating"}
OPTIONS = ("","--json","--color=always","--silent","--otp=01234")
VERBS = ("view","approve","reject")


def route(data=ITEM,count=2,fail=None,totals=True):
    def serve(base,method,path,headers,body):
        if "page=" not in path:
            return Reply(data)
        query = parse_qs(urlsplit(path).query)
        page = int(query["page"][0])
        if fail and page:
            return fail
        page_size = 100
        start = page_size*page
        stop = min(count,start+page_size)
        items = [data|{"index":i} for i in range(start,stop)]
        return Reply({"items":items,"page":page,"perPage":page_size}|({"total":count} if totals else {}))
    return serve


def cases():
    # test/lib/commands/stage/{index,list,view,approve,reject}.js
    for flag in OPTIONS:
        for raw in ("","ls","unknown","show","not-real --help","list p@1","list @s/p@latest","list a b",
                    "list ./dir","list --unknown","list -w missing"):
            yield Case(f"stage {raw} {flag}"),route()
        for op in VERBS:
            for uid in ("","bad","0","/","../other",ID[:-1],ID+"a",ID+" extra",ID+" aa bb",
                        "invalid more",ID.replace("-","_"),ID.replace("1","G"),ID[:9]+"-"+ID[10:]):
                yield Case(f"stage {op} {uid} {flag}"),route()
            for uid in (ID,ID.upper(),"00000000-0000-0000-0000-000000000000"):
                for files in ({},CREDS):
                    yield Case(f"stage {op} {uid} {flag}",files=files),route()
        for args in ("","p","@s/foo","foo@*","lower-case","foo+bar"):
            for count in (0,1,3):
                yield Case(f"stage list {args} {flag}", files=CREDS),route(count=count)
    for count in (99,100,101,200,207):
        for totals in (True,False):
            for flag in ("","--json","--color=always"):
                yield Case(f"stage list @s/foo {flag}",files=CREDS),route({"tag":"next","actor":"bot"},count,totals=totals)
    for data in [ITEM|{"status":"new-server-value","actor":None,"x":"foo\nbar"}, ITEM|{"actorType":""},
                 {"actorType":"automation","actor":None,"more":[1,2],"x":0,"nil":None,"flag":False},
                 {"empty":"","obj":{"text":"nested"},"staged by":"other","id":ID},
                 {"package name":"p","packageName":"q","0":"first","id":False,"actor":"name"}, {}, None, 42, "xyz"]:
        for flag in OPTIONS:
            yield Case(f"stage view {ID} {flag}"),Reply(data)
            yield Case(f"stage list {flag}"),Reply({"items":[data,data]})
    for res in ({},None,{"items":None},{"items":4},{"items":{}},{"items":"xyz"}):
        for flag in OPTIONS:
            yield Case(f"stage list {flag}"),Reply(res)
    for res in (Reply({},404),Reply({"error":"denied"},403),Reply({},401,{"www-authenticate":"OTP"}),
                Reply({"message":"expired"},409),Reply({},500),Reply(b"broken"),Reply(b""),
                Reply({"ok":True},201,{"npm-notice":"notice"})):
        for flag in ("","--json","--color=always","--silent"):
            for op in VERBS:
                yield Case(f"stage {op} {ID} {flag}",files=CREDS),res
            yield Case(f"stage list {flag}"),res
            yield Case(f"stage list p {flag}"),route(count=101,fail=res)


def corrected_manifest(npm,binary,isolated_env):
    # stage/index.js: directory input, including both correction warnings.
    name = "@npmcli/test-package"
    case = Case("stage publish",files=project({"name":name,"version":"1.0.0","repository":"github:user/repo"}))
    handler = publish_route(Reply({"name":name,"versions":{}}),Reply({},201))
    a,b = pair("stage",("correction",(case,handler)),npm,binary,isolated_env)
    requests = [("GET","/@npmcli%2ftest-package"),("POST","/-/stage/package/@npmcli%2ftest-package")]
    if (a!=b or a[:2]!=(0,b"+ @npmcli/test-package@1.0.0 (staged)\n")
            or [r[:2] for r in a[4]]!=requests or b"auto-corrected" not in a[2]
            or b"errors corrected" not in a[2] or b'"repository.url" was normalized' not in a[2]):
        raise AssertionError(("stage manifest correction",a,b))


def boundaries(npm,binary,isolated_env):
    seen = 0
    for op in ("approve","reject"):
        path = "/-/stage/"+ID
        write = ("POST",path+"/approve") if op=="approve" else ("DELETE",path)
        for mode in ("--dry-run","--offline"):
            for flag in ("","--silent","--json","--otp=012345"):
                c = Case(f"stage {op} {ID} {mode} {flag}",files=CREDS)
                a,b = pair("stage",(f"policy-{seen}",(c,route())),npm,binary,isolated_env)
                if (a[0]!=0 or ID.encode() not in a[1] or [r[:2] for r in a[4]]!=[write] or a[4][0][3]
                        or b[4] or a[3]!=b[3] or a[4][0][2].get("authorization")!="Bearer fixture-only"):
                    raise AssertionError((c,a,b))
                if mode=="--dry-run":
                    warning = b"" if flag=="--silent" else b"npm warn Dry run, no staged package changed\n"
                    if b[:3]!=(0,b"",warning):
                        raise AssertionError((c,b))
                elif b[0]!=1 or (flag!="--silent" and b"ENOTCACHED" not in b[2]):
                    raise AssertionError((c,b))
                seen += 1
    print(f"Stage: {seen} dry-run and offline write refusals independently checked.")


def check_stage(npm,binary,isolated_env):
    check_registry_cases("stage",list(cases()),npm,binary,isolated_env)
    corrected_manifest(npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
