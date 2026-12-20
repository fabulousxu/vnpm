"""Identity reads, exact config scopes and two sequential accounts on a loopback registry."""

import base64
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply, Registry
from reference import reference_command
from test_ports import guard

TOKEN = "_authToken=sample-token"
BASIC = "username=alice _password=Zml4dHVyZQ=="
CERT = "certfile=local.crt keyfile=local.key"
COMBINED = "_auth=" + base64.b64encode("bob:two:fields".encode()).decode()
MIRROR = "@s:registry={URL}mirror/\n"
OK = Reply({"username":"fixture-user"})


def ini(fields,scope=""):
    return "".join("{AUTH_SCOPE}"+scope+":"+item+"\n" for item in fields.split())


def creds(fields=TOKEN,scope="",source="home/.npmrc",extra=""):
    return {source:ini(fields,scope)+extra}


def cases():
    # test/lib/commands/whoami.js and config.getCredentialsByURI:
    # token has precedence, paired password fields precede combined auth.
    for auth in ("",TOKEN,BASIC,COMBINED,CERT,"username=alice","_password=Yg==","keyfile=only",
                 "certfile=only","_auth=OmRlZmF1bHQ=","_auth=YWxpY2U=","email=alice@example.invalid",
                 f"{COMBINED} {BASIC}",f"{TOKEN} {COMBINED} {BASIC}",f"{TOKEN} {CERT}",f"{BASIC} {CERT}",
                 "username=中文 _password=bw==","username=user _password=%%%","_auth=//86ew==",
                 "_auth=YWxpY2U6Og== certfile=a keyfile=b"):
        for flag in ("","--json","--silent","--offline","--offline --json","--color=always","extra argument"):
            for source in ("home/.npmrc","project/.npmrc","prefix/npmrc"):
                yield Case("whoami "+flag,files=creds(auth,source=source)),OK
    for root in ("",BASIC,TOKEN):
        for sub in ("",TOKEN.replace("sample","child"),COMBINED,CERT):
            for flag in ("--registry={URL}mirror/","--registry={URL}mirror","--scope=s","--scope=@s --json",
                         "--registry={URL}mirror/nested/","--registry={URL}mirror/ --json","--otp=123456"):
                data = creds(root,extra=MIRROR+ini(sub,"mirror/"))
                yield Case("whoami "+flag,files=data),OK
    for user in ("","tester","alice bob",None,42,[],{},False,True,"中文","x\ny","ab\"cd",
                 "1de6f3db-2ed9-4d72-b3dd-8f0e2b474a2f","npm_"+"a"*36,"https://me:fixture@host.invalid"):
        for flag in ("","--json","--color=always","--json --silent"):
            yield Case("whoami "+flag,files=creds()),Reply({"username":user})
    for res in (Reply({}),Reply(None),Reply(b"bad json"),Reply({},404),Reply({"error":"denied"},403),
                Reply({},401,{"www-authenticate":"OTP"}),Reply({},401,{"www-authenticate":"basic"}),Reply({},500),
                Reply({"username":"example"},200,{"npm-notice":"synthetic"})):
        for flag in ("","--json","--color=always","--silent"):
            yield Case("whoami "+flag,files=creds()),res
    yield Case("whoami",files=creds(TOKEN,extra=ini("_authToken=leaf","-/whoami"))),OK
    yield Case("whoami",files=creds(TOKEN)|creds(COMBINED,source="project/.npmrc")),OK


def rotate(npm,binary,isolated_env):
    def reply(base,method,path,headers,body):
        name = {"Bearer fixture-a":"a","Bearer fixture-b":"b"}[headers["authorization"]]
        if method!="GET" or path!="/-/whoami" or body:
            raise AssertionError((method,path,body))
        return Reply({"username":name},headers={"cache-control":"public,max-age=300"})

    with Registry(reply) as server,tempfile.TemporaryDirectory(dir=npm.parent) as td:
        for client in ("npm","vnpm"):
            root=Path(td)/"fixture"
            root.mkdir()
            cwd,env=fixture(Case(""),root,isolated_env)
            env.update(server.env())
            server.requests.clear()
            results=[]
            for name in ("a","b"):
                user=root/"home/.npmrc"
                user.write_text(server.url.removeprefix("http:")+":_authToken=fixture-"+name+"\n")
                args=shlex.split("whoami --json")
                cmd=reference_command(npm,args) if client=="npm" else [binary]
                run=subprocess.run(guard([server.server.server_port],[*cmd,*args]),cwd=cwd,env=env,
                                   capture_output=True,timeout=40)
                if run.returncode or run.stderr:
                    raise AssertionError((client,run))
                results.append(json.loads(run.stdout))
            files=snapshot(root)
            auth=[r[2]["authorization"] for r in server.requests]
            entries=[v for k,v in files.items() if "/_cacache/" in k and v[0]=="file"]
            if any(b"fixture-" in v[2] for v in entries):
                raise AssertionError("credential retained in cache")
            if client=="vnpm":
                if results!=["a","b"] or auth!=["Bearer fixture-a","Bearer fixture-b"] or entries:
                    raise AssertionError((client,results,auth,entries))
            elif results!=["a","a"] or auth!=["Bearer fixture-a"] or not entries:
                raise AssertionError((client,results,auth,entries))
            shutil.rmtree(root)
    print("Whoami: rotated synthetic credentials do not reuse the first account's cached identity.")


def check_whoami(npm,binary,isolated_env):
    same=[]
    count=0
    for c,res in cases():
        notice = "npm-notice" in res.headers
        url = isinstance(res.body,dict) and res.body.get("username")=="https://me:fixture@host.invalid"
        if not notice and not (url and "--json" in c.args):
            same.append((c,res))
            continue
        a,b=pair("whoami",(f"sensitive-{count}",(c,res)),npm,binary,isolated_env)
        if a[0]!=0 or b[0]!=0 or a[4]!=b[4] or len(b[4])!=1:
            raise AssertionError((c,a,b))
        if notice:
            expected = (b"" if "--silent" in c.args else
                        b"\x1b[1mnpm\x1b[22m \x1b[96mnotice\x1b[39m synthetic\n" if "--color" in c.args else
                        b"npm notice synthetic\n")
            cache={k:v for k,v in a[3].items() if k.startswith("cache/_cacache")}
            if (not cache or b[3]|cache!=a[3] or set(cache)&b[3].keys() or a[1]!=b[1] or a[2] or b[2]!=expected):
                raise AssertionError((c,a,b))
        elif (a[2:]!=b[2:] or a[1]!=b'"https://me:fixture@host.invalid"\n' or
              b[1]!=b'"https://me:***@host.invalid"\n'):
            raise AssertionError((c,a,b))
        count+=1
    if count!=6:
        raise AssertionError(count)
    print("Whoami: 6 independent URL redaction and cache/notice differences checked.")
    check_registry_cases("whoami",same,npm,binary,isolated_env)
    rotate(npm,binary,isolated_env)
