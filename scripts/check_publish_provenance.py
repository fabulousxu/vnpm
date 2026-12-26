"""Publication identity and provenance. All identities are synthetic and restricted to loopback."""

import base64
import json
import hashlib
from pathlib import Path
import tempfile

from check_archive import package_bytes

from check_cli import Case
from check_oidc import ACTIONS, API, GH
from check_publish_cli import APP, COMMANDS, project, route
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply, Registry, run_cli
from test_ports import guard


def jwt(**payload):
    value = base64.urlsafe_b64encode(json.dumps(payload).encode()).decode().rstrip("=")
    return "e30."+value+".fixture"


PUBLIC = GH | {"NPM_ID_TOKEN":jwt(repository_visibility="public")}
GITLAB = {"GITLAB_CI":"true","NPM_ID_TOKEN":jwt(project_visibility="public")}


def mock(visibility=None,token=None):
    def reply(base,method,path,headers,body):
        if path.startswith(API):
            return token or Reply({"token":"fixture-grant"})
        if path.startswith("/identity"):
            if "audience=npm" not in path:
                raise AssertionError("signing must not run in compatibility cases")
            return Reply({"value":PUBLIC["NPM_ID_TOKEN"]})
        if path.endswith("/visibility"):
            return visibility or Reply({"public":False})
        return route()(base,method,path,headers,body)
    return reply


def envelope(subjects):
    raw = json.dumps({"subject":subjects}).encode() if isinstance(subjects,list) else subjects
    return json.dumps({"dsseEnvelope":{"payload":base64.b64encode(raw).decode()}})


def cases():
    # libnpmpublish/test/publish.js, lib/utils/oidc.js. No invocation of
    # an external signer. Every generation path lacks a prerequisite or
    # encounters an inaccessible or private package first.
    s = {"name":"pkg:npm/p@1.2.3","digest":{"sha512":"wrong"}}
    for cmd in COMMANDS:
        for raw in ("","{","wrong","null","{}",'{"dsseEnvelope":{}}',envelope(b"?"),
                    envelope(b"{}"),envelope([]),envelope([s,s]),envelope([{}]),
                    envelope([s|{"name":"other"}]),envelope([s|{"digest":None}]),
                    envelope([{"name":s["name"]}]),envelope([s])):
            for flag in ("","--json","--color=always --json","--dry-run"):
                yield Case(f"{cmd} --provenance-file=../proof {flag}",files=project()|{"proof":raw}),mock()
        for arg in ("--provenance-file=missing","--provenance-file=.","--provenance --provenance-file=err",
                    "--provenance-file=err --provenance","--no-provenance --provenance-file=err"):
            for flag in ("","--json","--silent","--dry-run --json"):
                yield Case(f"{cmd} {arg} {flag}",files=project()),mock()
        for env in ({},{"CI":"false","GITHUB_ACTIONS":"true"},{"CIRCLECI":"1"},{"TRAVIS":"1"},
                    {"GITHUB_ACTIONS":"1"},{"GITLAB_CI":"true"},{"BUILDKITE":"true"}):
            for flag in ("","--json","--color=always --json","--dry-run --json","--access=public","--force"):
                yield Case(f"{cmd} --provenance {flag}",env=env,files=project()),mock()
        for name in ("p","@s/p"):
            pkg = APP|{"name":name}
            for env in (GH,PUBLIC,GITLAB,ACTIONS,GH|{"NPM_ID_TOKEN":"bad.x"},
                        GH|{"NPM_ID_TOKEN":jwt(repository_visibility="private")},
                        {"CIRCLECI":"true","NPM_ID_TOKEN":PUBLIC["NPM_ID_TOKEN"]}):
                for flag in ("","--json","--no-provenance","--provenance-file=missing","--force --json"):
                    for auth in (True,False):
                        yield Case(f"{cmd} {flag}",env=env,files=project(pkg,auth)),mock()
            for vis in (Reply({"public":True}),Reply({},404),Reply(b"{"),Reply({"error":"denied"},403),
                        Reply(None),Reply({"public":False}),Reply({"private":True})):
                for flag in ("","--json","--color=always --force"):
                    yield Case(f"{cmd} {flag}",files=project(pkg),env=PUBLIC),mock(vis)
                    if vis.body != {"public":True}:
                        for env in (ACTIONS,GITLAB|{"SIGSTORE_ID_TOKEN":"fixture-only"}):
                            yield Case(f"{cmd} --provenance {flag}",files=project(pkg),env=env),mock(vis)
        for cfg in ({"provenance":True},{"provenance-file":"proof"},
                    {"provenance":True,"provenance-file":"proof"}):
            for flag in ("","--json","--dry-run --json","--no-provenance","--provenance"):
                yield Case(f"{cmd} {flag}",files=project(APP|{"publishConfig":cfg})|{"project/proof":"{}"}),mock()
        for failed in (Reply({},401),Reply({"token":""}),Reply(b"bad"),Reply({},500)):
            for auth in (True,False):
                yield Case(f"{cmd} --json",files=project(APP,auth),env=PUBLIC),mock(token=failed)


def identity_cases():
    # publish.js: selected registry, workspace fallback, and the five fixed
    # cases where a token's claims give no automatic provenance information.
    private = jwt(repository_visibility="private")
    scoped = project(APP|{"name":"@s/p"},auth=False)|{"home/.npmrc":"@s:registry={URL}\n"}
    yield Case("publish --registry=http://localhost/",files=scoped,env=ACTIONS),private,[("@s/p","fixture-grant")]
    for fallback in (False,True):
        tree = project(APP|{"workspaces":["ws/*"]},auth=fallback)
        for key in ("a","b"):
            tree["project/ws/"+key+"/package.json"] = json.dumps(APP|{"name":"workspace-"+key})
        expected = [("workspace-a","fixture-grant"),("workspace-b","fixture-only" if fallback else None)]
        yield Case("publish --workspaces",files=tree,env=ACTIONS),private,expected
    for value in ("x.invalid-jwt.x","x.invalid-jwt.","x.invalid-jwt","x.","x"):
        yield Case("publish",files=project(),env=ACTIONS),value,[("p","fixture-grant")]


def check_identities(npm,binary,isolated_env):
    samples = list(identity_cases())
    for i,(case,identity,packages) in enumerate(samples):
        def reply(base,method,path,headers,body):
            if path.startswith("/identity"):
                if "audience=npm" not in path:
                    raise AssertionError("unexpected signing request")
                return Reply({"value":identity})
            if path==API+"workspace-b":
                return Reply({"message":"No trusted publisher configured"},404)
            return mock()(base,method,path,headers,body)

        a,b = pair("publish_provenance",(f"selection-{i}",(case,reply)),npm,binary,isolated_env)
        requests,lines = [],[]
        for name,credential in packages:
            path = name.replace("/","%2f")
            requests += [("GET","/identity?x=a+b&n=%7E&f=&audience=npm%3A127.0.0.1","Bearer fixture-request"),
                         ("POST",API+path,"Bearer "+identity)]
            if credential is not None:
                lines.append(f"+ {name}@1.2.3\n")
                requests += [(method,"/"+path,"Bearer "+credential) for method in ("GET","PUT")]
        failed = packages[-1][1] is None
        if (a!=b or a[:2]!=(int(failed),"".join(lines).encode()) or (b"ENEEDAUTH" in a[2])!=failed
                or [(m,p,h.get("authorization")) for m,p,h,d in a[4]]!=requests):
            raise AssertionError(("publish identity selection",i,a,b))
        host = a[4][0][2]["host"]
        if not host.startswith("127.0.0.1:") or any(h["host"]!=host for m,p,h,d in a[4]):
            raise AssertionError(("unexpected registry",i))
        for m,p,h,d in a[4]:
            if m=="PUT":
                name = p[1:].replace("%2f","/")
                if list(json.loads(d)["_attachments"])!=[name+"-1.2.3.tgz"]:
                    raise AssertionError(("unexpected attachment",i,name))
            elif d:
                raise AssertionError(("unexpected lookup body",i,p))
        home = "home/.npmrc"
        if home in case.files:
            expected = case.files[home].replace("{URL}","http://"+host+"/").replace("{AUTH_SCOPE}","//"+host+"/")
            if a[3][home][2]!=expected.encode():
                raise AssertionError(("registry settings changed",i))
        elif home in a[3]:
            raise AssertionError(("unexpected stored configuration",i))
    print(f"Publish: {len(samples)} scoped registry, workspace fallback and claim cases match.")


def check_visibility_fallback(npm, binary, isolated_env):
    # test/lib/commands/publish.js "provenance visibility check failure".
    # Pair the diagnostic probes for thrown JS values with two real CLI
    # failures of the optional lookup. Both must complete without a bundle.
    pkg = {"name": "@npmcli/test-package", "version": "1.0.0"}
    path = "@npmcli%2ftest-package"
    case = Case("publish", files=project(pkg), env=PUBLIC)
    for n, failure in enumerate((Reply({"error": "denied"}, 403), Reply(b"{"))):
        a, b = pair("publish_provenance", (f"visibility-{n}", (case, mock(failure))),
                    npm, binary, isolated_env)
        if a != b or a[:2] != (0, b"+ @npmcli/test-package@1.0.0\n"):
            raise AssertionError(("visibility lookup fallback", n, a[:3], b[:3]))
        requests = [(method, url, headers.get("authorization")) for method, url, headers, _ in a[4]]
        if requests != [("POST", API + path, "Bearer " + PUBLIC["NPM_ID_TOKEN"]),
                        ("GET", "/-/package/" + path + "/visibility", "Bearer fixture-grant"),
                        ("GET", "/" + path, "Bearer fixture-grant"),
                        ("PUT", "/" + path, "Bearer fixture-grant")]:
            raise AssertionError(("visibility lookup sequence", n, requests))
        body = json.loads(a[4][-1][3])
        if list(body["_attachments"]) != ["@npmcli/test-package-1.0.0.tgz"]:
            raise AssertionError(("unexpected provenance attachment after lookup failure", n))
    print("Publish: 2 optional visibility failures preserve the exchanged grant and CLI success.")


def check_publish_provenance(npm,binary,isolated_env):
    check_registry_cases("publish_provenance",list(cases()),npm,binary,isolated_env)
    check_identities(npm,binary,isolated_env)
    check_visibility_fallback(npm, binary, isolated_env)
    boundaries(npm,binary,isolated_env)


def boundaries(npm,binary,isolated_env):
    count = 0
    for cmd in COMMANDS:
        for flag in ("","--json"):
            for files,links,options in [
                ({"proof":"{}"},{"project/proof":"../proof"},"--provenance-file=proof"),
                ({"extra/file":"{}"},{"project/link":"../extra"},"--provenance-file=link/file"),
                (project(APP|{"publishConfig":{"provenance-file":"../proof"}})|{"proof":"{}"},{},""),
            ]:
                case = Case(f"{cmd} {flag} {options}",files=project()|files,links=links)
                a,b = pair("publish_provenance",(f"guard-{count}",(case,mock())),npm,binary,isolated_env)
                if (a[0]!=1 or b[0]!=1 or b"No dsseEnvelope" not in a[2] or b"EPROVENANCE" not in b[2]
                        or a[3:]!=b[3:] or [r[:2] for r in b[4]]!=[("GET","/p")]):
                    raise AssertionError((case,a,b))
                count += 1
    print(f"Provenance files: {count} refusals of links or untrusted outside paths verified separately.")

    # Supply a bundle matching the exact tgz but lacking a signature.
    # Neither absent providers nor an identity error may lead to a write.
    tgz = package_bytes(APP)
    proof = envelope([{"name":"pkg:npm/p@1.2.3","digest":{"sha512":hashlib.sha512(tgz).hexdigest()}}])
    count = 0
    for cmd in COMMANDS:
        for kind in ("signature","offline","identity","redirect","missing-signer"):
            def reply(base,method,path,headers,body):
                if kind=="redirect":
                    return Reply({},302,{"location":base+"other"})
                if kind=="missing-signer":
                    return Reply({"value":"fixture-signer"})
                return Reply({"error":"no identity"},401)
            with Registry(reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as temp:
                files = {"data.tgz":tgz,"proof":proof,
                         "home/.npmrc":server.url.removeprefix("http:")+":_authToken=fixture-registry\n"}
                if kind=="signature":
                    env, options = {}, "--provenance-file=../proof"
                else:
                    env = {k:v.replace("{URL}",server.url) for k,v in ACTIONS.items()}
                    # Skip registry token exchange so only the signing identity is requested.
                    env["NPM_ID_TOKEN"] = "invalid token"
                    options = "--provenance --access=public" + (" --offline" if kind=="offline" else "")
                case = Case(f"{cmd} ../data.tgz --json --force {options}",env=env,files=files)
                run = run_cli(server, Path(temp)/"fixture",case,guard([server.server.server_port],[binary]),isolated_env)
                missing = b"Sigstore 5.0.0 runtime missing or invalid"
                expected = {"signature":missing,"offline":b"ENOTCACHED","missing-signer":missing}.get(kind,b"ESIGSTORE")
                if (run.code!=1 or expected not in run.stderr or expected not in run.stdout
                        or b"fixture-" in run.stdout+run.stderr):
                    raise AssertionError((kind,run))
                if kind in ("signature","offline"):
                    if run.requests:
                        raise AssertionError((kind,run.requests))
                else:
                    (method,path,headers,body), = run.requests
                    if (method!="GET" or path!="/identity?x=a+b&n=%7E&f=&audience=sigstore" or body
                            or headers.get("authorization")!="Bearer fixture-request" or
                            any(k.startswith("npm-") for k in headers)):
                        raise AssertionError((kind,run.requests))
                count += 1
    print(f"Provenance identity: {count} provider failures and offline refusals without publication.")
