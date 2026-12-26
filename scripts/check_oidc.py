"""Synthetic CI exchanges only. Test descendants can connect to one loopback port."""

from check_cli import Case
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply


GH = {"GITHUB_ACTIONS":"true","NPM_ID_TOKEN":"fixture-id"}
ACTIONS = {"GITHUB_ACTIONS":"yes","ACTIONS_ID_TOKEN_REQUEST_URL":"{URL}identity?x=a+b&n=~&f",
           "ACTIONS_ID_TOKEN_REQUEST_TOKEN":"fixture-request"}
FALLBACK = {"home/.npmrc":"{AUTH_SCOPE}:_authToken=fixture-fallback\n"}
ROOT = {"project/package.json":'{"name":"root","workspaces":["ws/*"]}',
        "project/ws/a/package.json":'{"name":"a"}',"project/ws/b/package.json":'{"name":"@s/b"}',
        "project/ws/c/package.json":'{"name":"c"}'}
API = "/-/npm/v1/oidc/token/exchange/package/"


def route(identity=None,token=None,failed=()):
    def reply(base,method,path,headers,body):
        if path.startswith("/identity"):
            return identity or Reply({"value":"fixture-fetched"})
        if path.startswith(API):
            name = path[len(API):]
            if name in failed:
                return Reply({"message":"not enabled"},400)
            return token or Reply({"token":"fixture-grant-"+name})
        if method == "GET":
            return Reply({"dev":"0.0.1","latest":"1.0.0"})
        return Reply({"ok":True},201)
    return reply


def cases():
    # lib/utils/oidc.js and test/lib/commands/dist-tag.js, including
    # GitHub request flow, scoped packages and explicit id-token precedence.
    for env in (GH,ACTIONS,{**ACTIONS,**GH},{**GH,"CI":"false"},
                {**GH,"GITHUB_SERVER_URL":"https://github.com","RUNNER_ENVIRONMENT":"self-hosted"},
                {"GITLAB_CI":"1","NPM_ID_TOKEN":"fixture-id"},{"CIRCLECI":"true","NPM_ID_TOKEN":"fixture-id"},
                {"GITLAB_CI":"true"},{"CIRCLECI":"1"},{"NPM_ID_TOKEN":"unused"},
                {"GITHUB_ACTIONS":"1"},{"GITHUB_ACTIONS":"1","ACTIONS_ID_TOKEN_REQUEST_URL":"{URL}identity"},
                {"GITHUB_ACTIONS":"1","ACTIONS_ID_TOKEN_REQUEST_TOKEN":"unused"}):
        for raw in ("p","ls @s/p@2","add @s/p@2 beta","ls","rm p latest","add p@2 beta --otp=0023",
                    "add p@2 1.0.0","add p@1.0.0","rm p no-such-tag"):
            for creds in ({},FALLBACK):
                yield Case("dist-tag "+raw,env=env,files={**creds,**ROOT}),route()
    for error in (Reply({}),Reply(None),Reply({"token":"","value":""}),Reply(b"{"),
                  Reply({"error":"bad token"},401),Reply({},403),Reply({},500)):
        for creds in ({},FALLBACK):
            for cmd in ("ls p","add p@2 beta","rm p latest"):
                for identity in (False,True):
                    yield Case("dist-tag "+cmd,env=ACTIONS,files=creds),route(error if identity else None,
                                                                                 None if identity else error)
    for failed in ((),("a",),("@s%2fb",),("c",),("a","c"),("root","a","@s%2fb","c")):
        for creds in ({},FALLBACK):
            for env in (GH,ACTIONS):
                for cmd in ("ls --workspaces","ls --workspaces --include-workspace-root"):
                    yield Case("dist-tag "+cmd,env=env,files={**creds,**ROOT}),route(failed=failed)
    for env in (GH,ACTIONS):
        for cmd in ("ls @s/p","add @s/p@2 dev","rm @s/p latest"):
            config = "@s:registry={URL}\n" + FALLBACK["home/.npmrc"]
            yield Case("dist-tag "+cmd,env=env,files={"home/.npmrc":config}),route()


def tag_selection(npm,binary,isolated_env):
    # Reuse the fixed public-repository fixture from the publication tests.
    # The scoped address must win over the unused localhost default. Only
    # the ephemeral 127.0.0.1 fixture port is allowed by pair's guard.
    from check_publish_provenance import PUBLIC

    identity = PUBLIC["NPM_ID_TOKEN"]
    expected = [
        ("GET","/identity?x=a+b&n=%7E&f=&audience=npm%3A127.0.0.1","Bearer fixture-request"),
        ("POST",API+"@s%2fp","Bearer "+identity),
        ("GET","/-/package/@s%2fp/dist-tags","Bearer fixture-grant-@s%2fp"),
    ]
    for flag in (""," --registry=http://localhost/"):
        files = {"home/.npmrc":"@s:registry={URL}\n"} if flag else {}
        case = Case("dist-tag list @s/p"+flag,env=ACTIONS,files=files)
        handler = route(identity=Reply({"value":identity}))
        a,b = pair("oidc",("selection",(case,handler)),npm,binary,isolated_env)
        # Exact order also rules out a package visibility lookup (dist-tag.js).
        if (a!=b or a[:3]!=(0,b"dev: 0.0.1\nlatest: 1.0.0\n",b"")
                or [(m,p,h.get("authorization")) for m,p,h,d in a[4]]!=expected
                or any(d or not h["host"].startswith("127.0.0.1:") for m,p,h,d in a[4])):
            raise AssertionError(("dist-tag registry selection",flag,a,b))


def refused(npm,binary,isolated_env):
    fallback = "Bearer fixture-fallback"
    challenge = ("GET","/identity?x=a+b&n=%7E&f=&audience=npm%3A127.0.0.1","Bearer fixture-request")
    exchange = ("POST",API+"p","Bearer fixture-id")
    ordinary = ("GET","/-/package/p/dist-tags",fallback)

    def verify(case, handler, expected, safe):
        a,b = pair("oidc",("safety",(case,handler)),npm,binary,isolated_env)
        def actual(result):
            return [(m,p,h.get("authorization")) for m,p,h,d in result[4]]
        if (a[:4] != b[:4] or actual(a) != expected or actual(b) != safe or
                any(d for m,p,h,d in a[4]+b[4]) or a[0] != int("--offline" in case.args)):
            raise AssertionError((case,a,b))

    for env in (GH,ACTIONS):
        before = [challenge] if env==ACTIONS else []
        head = before + ([exchange] if env==GH else [("POST",API+"p","Bearer fixture-fetched")])
        verify(Case("dist-tag ls p --offline",env=env,files=FALLBACK), route(),head,[])
        verify(Case("dist-tag ls p --dry-run",env=env,files=FALLBACK),route(),
               head+[("GET",ordinary[1],"Bearer fixture-grant-p")],[ordinary])
        for location in ("project","home"):
            files = dict(FALLBACK)
            files[location+"/.npmrc"] = files.get(location+"/.npmrc","")+"@s:registry={URL}mirror/\n"
            listing = "/mirror/-/package/@s%2fp/dist-tags"
            verify(Case("dist-tag ls @s/p",env=env,files=files),route(),
                   before+[("POST",API+"@s%2fp",fallback),("GET",listing,"Bearer fixture-grant-@s%2fp")],
                   [("GET",listing,fallback)])
        for status in (302,307):
            def redirect(base,method,path,headers,body):
                if path=="/retry":
                    return Reply({"token":"fixture-extra","value":"fixture-extra-id"})
                if (env==GH and path.startswith(API)) or path.startswith("/identity?"):
                    return Reply({},status,{"location":"/retry"})
                return route()(base,method,path,headers,body)
            if env==GH:
                expected = [exchange,("GET" if status==302 else "POST","/retry",exchange[2]),
                            ("GET",ordinary[1],"Bearer fixture-extra")]
            else:
                expected = [challenge,("GET","/retry",challenge[2]),("POST",API+"p","Bearer fixture-extra-id"),
                            ("GET",ordinary[1],"Bearer fixture-grant-p")]
            verify(Case("dist-tag ls p",env=env,files=FALLBACK),redirect,expected,[expected[0],ordinary])


def check_oidc(npm,binary,isolated_env):
    check_registry_cases("oidc",list(cases()),npm,binary,isolated_env)
    tag_selection(npm,binary,isolated_env)
    refused(npm,binary,isolated_env)
    print("CI exchange: 12 dry run, offline, subpath and redirect differences checked independently.")
