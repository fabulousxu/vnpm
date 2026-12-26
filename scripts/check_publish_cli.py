"""Compare publication on a sealed loopback fixture, including the full tarball and HTTP JSON bytes."""

import json

from check_cli import Case
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply


APP = {"name":"p","version":"1.2.3"}
CREDS = {"home/.npmrc":"{AUTH_SCOPE}:_authToken=fixture-only\n"}
COMMANDS = ("publish", "stage publish")
FLAGS = ("","--json","--color=always","--silent","--dry-run --json")
DONE = Reply({"ok":True,"stageId":"visible-stage-id"},201)


def project(pkg=APP,auth=True):
    return {"project/package.json":json.dumps(pkg)} | (CREDS if auth else {})


def route(get=None,write=None):
    def reply(base,method,path,headers,body):
        if method=="GET":
            return get or Reply({"name":"p","versions":{"0.1.0":{"name":"p","version":"0.1.0"}}})
        return write or DONE
    return reply


def cases():
    # test/lib/commands/{publish,stage/publish}.js. Default access, aliases,
    # invalid args, private and packageExtensions, explicit and implicit tags.
    for cmd in COMMANDS:
        for args in ("",".","a b","./missing","./dir","--otp=012345","--access=private",
                     "--access=restricted","--access=public","--tag=beta","--tag=latest","--tag=1.2.3",
                     "--tag 'bad tag'","--force","--allow-directory=none","--ignore-scripts","--no-unicode"):
            for f in FLAGS:
                yield Case(f"{cmd} {args} {f}",files=project()|{"project/dir/package.json":json.dumps(APP)}),route()
        for pkg in [APP|{"private":True},APP|{"private":True,"packageExtensions":{}},
                    APP|{"packageExtensions":None},APP|{"packageExtensions":{"p@1":{}}},
                    APP|{"patchedDependencies":{"x@1":"a.patch"}},APP|{"tag":"manifest"},
                    APP|{"version":"1.1.0-alpha.3"},APP|{"name":"@s/p"},APP|{"name":"fs"},
                    APP|{"version":"v1.0.2+meta","bin":"x"},APP|{"version":"oops"},
                    APP|{"version":123}, APP|{"name":"a b"}, {}, {"name":"n"},{"version":"1.0.0"}]:
            for f in ("","--json","--dry-run","--force","--tag=latest --access=private --json"):
                yield Case(f"{cmd} {f}", files=project(pkg)),route()
        for data in (None,"{bad","null","42"):
            yield Case(cmd+" --json",files={} if data is None else {"project/package.json":data}),route()
        # Prior version ordering, build metadata, excluded releases and malformed documents.
        for versions in [[],["1.2.3"],["v1.2.3+meta"],["2.0.0-alpha.1"],["0.1.0","2.0.0","1.3.0"],
                         ["1.3.0","1.2.3","2.0.0"],["1.2.3","invalid"],["1.2.3", "2.0.0"],
                         {"2.0.0":{"deprecated":"replaced"},"1.2.3":{"deprecated":True}},
                         {"1.2.3":{"deprecated":""}},{"2.0.0":None}, None]:
            doc = dict.fromkeys(versions,{}) if isinstance(versions,list) else versions
            for f in ("","--json","--force","--tag latest","--tag=beta --json","--dry-run"):
                yield Case(f"{cmd} {f}",files=project()),route(Reply({"versions":doc}))
        for auth in ("","{AUTH_SCOPE}:_auth=YTp4","{AUTH_SCOPE}:_auth=Ong=",
                     "{AUTH_SCOPE}:username=a\n{AUTH_SCOPE}:_password=eA==","{AUTH_SCOPE}:_authToken=test",
                     "{AUTH_SCOPE}:certfile=cert\n{AUTH_SCOPE}:keyfile=key","{AUTH_SCOPE}:username=a"):
            for f in FLAGS:
                yield Case(f"{cmd} {f}",files=project()|{"home/.npmrc":auth+"\n"}),route()
        for reply in (Reply({},404),Reply({"error":"not allowed"},403),Reply({"message":"failed"},409),
                      Reply({},500),Reply({},401,{"www-authenticate":"OTP"}),Reply(b"not json"),
                      Reply({"ok":True}),Reply({"stageId":"abcd"},201,{"npm-notice":"fixture"}),
                      Reply({"stageId":123}),Reply({"stageId":None}),Reply(None)):
            for f in ("","--json","--color=always --json"):
                yield Case(f"{cmd} {f}",files=project()),route(write=reply)
                yield Case(f"{cmd} {f}",files=project()),route(get=reply)
        # CLI overrides matching keys of publishConfig. The printed tag and
        # the dist-tags key in the uploaded body can be different.
        for name in ("p","@s/p"):
            auth = {"home/.npmrc":CREDS["home/.npmrc"]+"{AUTH_SCOPE}mirror/:_authToken=fixture-mirror\n"}
            for publish in ({"registry":"{URL}mirror/"},{"registry":"{URL}no-token/"},
                            {"@s:registry":"{URL}mirror/"},{"tag":"beta","access":"private"},
                            {"tag":"one","custom":True,"@s:another":"a","access":"public"},
                            {"tag":"latest","access":"restricted"},{"tag":"1.0.0"}):
                for f in ("","--json","--dry-run --color=always","--tag=dev --access public"):
                    data = project(APP|{"name":name,"publishConfig":publish})|auth
                    yield Case(f"{cmd} {f}",files=data),route()
    yield from release_cases()


def release_cases():
    # test/lib/commands/publish.js: dry-run output without JSON and implicit
    # latest when no versions exist or a tag was supplied by the package.
    for policy in ("none","root"):
        yield Case("publish --dry-run --allow-directory="+policy,files=project()),route()
    yield Case("publish --dry-run",files=project(auth=False)),route()
    yield Case("publish",files=project()),route(get=Reply({}))
    tagged = APP|{"publishConfig":{"tag":"next"}}
    yield Case("publish",files=project(tagged)),route(get=Reply({"versions":{"2.0.0":{}}}))

    scoped = APP|{"name":"@s/p"}
    yield Case("publish --tag=@test",files=project(scoped)),route()
    # publish.js: bare _auth does not authorize a scoped registry. The
    # configuration file has a distinct earlier validation error.
    cmd = "publish --registry={URL}mirror/ --scope=@s"
    no_auth = project(scoped,auth=False)
    yield Case(cmd+" --_auth=YTp4",files=no_auth),route()
    yield Case(cmd,files=no_auth,env={"npm_config__auth":"YTp4"}),route()
    yield Case(cmd,files=no_auth|{"home/.npmrc":"_auth=YTp4\n"}),route()
    for access in ("restricted","private","public"):
        yield Case("publish --access="+access,files=project(scoped)),route()
    # Distinguish credentials at the registry root from those for /mirror/.
    for scope in (""," --scope=@s"):
        cmd = "publish --registry={URL}mirror/"+scope
        yield Case(cmd,files=project(scoped)),route()
        for auth in ("_auth=YTp4","_authToken=fixture-mirror","certfile=cert\n{AUTH_SCOPE}mirror/:keyfile=key"):
            data = project(scoped,auth=False)|{"home/.npmrc":"{AUTH_SCOPE}mirror/:"+auth+"\n"}
            yield Case(cmd,files=data),route()


def boundaries(npm,binary,isolated_env):
    count = 0
    for cmd in COMMANDS:
        for flag in ("","--json","--force","--silent"):
            item = Case(f"{cmd} --offline {flag}",files=project()),route()
            a,b = pair("publish_cli",(f"offline-{count}",item),npm,binary,isolated_env)
            expected = ("POST","/-/stage/package/p") if cmd.startswith("stage") else ("PUT","/p")
            if (a[0] or b[0]!=1 or [req[:2] for req in a[4]]!=[expected] or b[4] or a[3]!=b[3]
                    or ("--silent" not in flag and b"ENOTCACHED" not in b[2])):
                raise AssertionError((item[0],a,b))
            count+=1
    print(f"Publish offline: {count} write refusals checked independently.")


def check_publish_cli(npm,binary,isolated_env):
    check_registry_cases("publish_cli",list(cases()),npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
