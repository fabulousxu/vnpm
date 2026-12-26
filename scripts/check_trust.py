"""test/lib/commands/trust/*.js, lib/trust-cmd.js and command-specific flags."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import pty
import select
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_whoami import creds, MIRROR, ini
from check_registry_cli import check_registry_cases, pair
from mock_registry import Registry, Reply, compare_results
from reference import reference_command
from test_ports import guard

U="01893720-6e1a-4a89-9a12-abcdef012345"
V="01234567-89AB-cdef-CAbC-000000000001"
G="github pkg --repo org/repo --file ci.yml --allow-publish"
L="gitlab @s/pkg --project org/sub/r --file=.ci.yaml --allow-staged-publish"
C=(f"circleci pkg --org-id {U} --project-id {V} --pipeline-definition-id {V} "
   f"--vcs-origin github.com/org/repo --context-id {U} --allow-publish")
DATA=creds(extra=MIRROR+ini("_authToken=other","mirror/"))
FLAGS=("","--json","--silent","--color=always","--json --color=always")
ROWS=[
    {"id":U,"type":"github","claims":{"workflow_ref":{"file":"ci.yml"},"repository":"o/r","environment":"dev"},
     "permissions":["createPackage","createStagedPackage","unknown"]},
    {"id":"other","type":"gitlab","claims":{"ci_config_ref_uri":{"file":"build.yaml"},"project_path":"g/p"},
     "permissions":["createStagedPackage"]},
    {"id":V,"type":"circleci","claims":{"oidc.circleci.com/"+k:v for k,v in
        [("org-id",U),("project-id",V),("pipeline-definition-id",U),
         ("vcs-origin","github.com/o/r"),("context-ids",[U,V])]},"permissions":["createPackage"]},
    {"id":"other","type":"unknown","claims":{"should":"not appear"},"permissions":[]},
]


def echo(url,method,path,headers,body):
    if method=="POST":
        return Reply([{"id":V}|v for v in json.loads(body)])
    if method=="DELETE":
        return Reply(b"",204)
    return Reply(ROWS)


def cases():
    # trust/{list,revoke,circleci}.js: distinguish a missing manifest from a nameless one.
    nameless=DATA|{"project/package.json":'{"version":"1.0.0"}'}
    for cmd in ("list","revoke --id=test-id",C.replace("circleci pkg","circleci")+" --yes"):
        yield Case("trust "+cmd,files=nameless),echo
    yield Case("trust revoke --id=test-id",files=DATA),echo
    for cmd in (G,L,C,C.replace(" --context-id "+U,""),C+" --context-id="+V,
                G.replace("--repo org/repo","--repository=org/repo")+" --environment prod --allow-stage-publish",
                L+" --env=test --allow-publish",G.replace("pkg","@s/name@1.0.0")+" --otp=123456",
                G+" --allow-publish=false --allow-staged-publish",L+" --project=g/p --registry={URL}mirror/",
                G+" --file='另 一.yml' --environment='test prod'",G.replace("pkg","@s/pkg")):
        for mode in ("--dry-run","-y","--no-yes"):
            for flag in FLAGS:
                yield Case(f"trust {cmd} {mode} {flag}",files=DATA),echo
    # Repeated and conflicting flags, wrong providers and bad UUIDs.
    for cmd in ("", "list","list a b c","list a --bogus","revoke","revoke pkg","revoke pkg --id",
                G+" --repository=also/repo",G+" --env=x --environment=y",G+" --file=second.yml",
                G+" --bogus",G+" --allow-stage-publish --allow-staged-publish",G+" extra",
                G+" --loglevel warn",G+" --no-allow-publish",G+" --no-file",G+" --file",
                L.replace("--project","--repo"),L.replace("--project","--repository"),
                "github","github --allow-publish","github pkg --allow-publish","gitlab pkg --allow-publish",
                "circleci --allow-publish","circleci pkg --allow-publish",
                C.replace(" --org-id "+U,""),C.replace(" --project-id "+V,""),
                C.replace(" --pipeline-definition-id "+V,""),C.replace(" --vcs-origin github.com/org/repo",""),
                C.replace(U,"invalid",1),C.replace(V,"bad",1),C.replace("definition-id "+V,"definition-id bad"),
                C+" --context-id=1",C.replace("github.com","https://github.com"),C.replace("org/repo","repo"),
                G.replace("org/repo","invalid"),G.replace("org/repo","org/sub/repo"),L.replace("org/sub/r","r"),
                G+" --file=ci.YML",G+" --file=dir/ci.yml",L+" --file=x",L+" --file=dir/x.yaml",
                G.replace("--repo org/repo",""),L.replace("--project org/sub/r","")):
        for flag in FLAGS:
            yield Case(f"trust {cmd} --dry-run {flag}",files=DATA),echo
    for repo in ("org/repo","github:org/repo","gitlab:g/sub/p","bitbucket:a/b",
                 {"type":"git","url":"git+ssh://git@github.com/foo/repo.git"}, None, "invalid"):
        files=DATA|{"project/package.json":json.dumps({"name":"pkg","repository":repo})}
        for cmd in ("list","revoke --id=a","github --file test.yml --allow-publish",
                    "gitlab --file=abc.yml --allow-stage-publish",G,G.replace("pkg ",""),
                    G.replace("--repo org/repo","").replace("pkg","other"),L.replace("@s/pkg","pkg"),
                    C.replace("pkg ","")):
            for flag in ("","--json","--color=always"):
                yield Case(f"trust {cmd} --yes {flag}",files=files),echo
    for cmd in ("revoke pkg --id=abc","revoke pkg --id="+U,"revoke @s/pkg --id a/b+c","revoke @s/p --id='x y 中文'",
                "revoke pkg@2 --id="+"x"*300,"revoke @s/p --id=abc --otp=123456",
                "revoke pkg --id=abc --registry={URL}mirror/","list @s/pkg","list name@latest","list name --offline"):
        for mode in ("--dry-run",""):
            for flag in FLAGS:
                yield Case(f"trust {cmd} {mode} {flag}",files=DATA),echo
    for body in ([],[None],None,{},[{},{}],ROWS[0],ROWS,False,"x",{"type":"circleci","permissions":[False,12,None]},
                 {"type":"github","permissions":"bad"},{"type":"x","length":0}):
        for cmd in ("list pkg",G+" -y",L+" -y",C+" -y"):
            for flag in FLAGS:
                yield Case(f"trust {cmd} {flag}",files=DATA),Reply(body)
    for reply in (Reply({},404),Reply({"error":"no access"},403),Reply({},401,{"www-authenticate":"OTP"}),
                  Reply({},401,{"www-authenticate":"Bearer"}),Reply({},500),Reply({"reason":"stale"},409),
                  Reply(b"bad json"),Reply(b""),Reply(b"",204)):
        for cmd in ("list pkg","revoke @s/p --id=abc",G+" --yes"):
            for flag in FLAGS:
                yield Case(f"trust {cmd} {flag}",files=DATA),reply
    for cmd in (G,L,C):
        for flag in FLAGS:
            yield Case(f"trust {cmd} --registry=https://registry.npmjs.org/ --dry-run {flag}",files=DATA),echo


def interactive(npm,binary,isolated_env):
    def one(item):
        cmd,flag,answer=item
        args=shlex.split(f"trust {cmd} {flag}")
        outputs=[]
        with Registry(echo) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root=Path(tmp)/"fixture"
            for program in (reference_command(npm,args),[binary]):
                root.mkdir()
                cwd,env=fixture(Case(args,env=server.env(),files={}),root,isolated_env)
                server.requests.clear()
                master,slave=pty.openpty()
                try:
                    with subprocess.Popen(guard([server.server.server_port],program+args),cwd=cwd,env=env,
                                          stdin=slave,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as child:
                        try:
                            prompt=bytearray()
                            while not prompt.endswith(b"Do you want to proceed? (y/N) (n) "):
                                if not select.select([child.stdout],[],[],10)[0]:
                                    raise TimeoutError((item,bytes(prompt)))
                                chunk=os.read(child.stdout.fileno(),16384)
                                if not chunk:
                                    raise AssertionError((item,bytes(prompt),child.stderr.read()))
                                prompt.extend(chunk)
                            if server.requests:
                                raise AssertionError(("request before approval",item,server.requests))
                            os.write(master,(answer+"\n").encode())
                            tail,err=child.communicate(timeout=15)
                            outputs.append((child.returncode,bytes(prompt)+tail,err,snapshot(root),list(server.requests)))
                        finally:
                            if child.poll() is None:
                                child.kill()
                                child.wait()
                finally:
                    os.close(master)
                    os.close(slave)
                shutil.rmtree(root)
            compare_results(item,*outputs)
            accepted=answer.lower() in ("y","yes")
            for result in outputs:
                if result[0]!=int(not accepted) or [x[0] for x in result[4]]!=(["POST"] if accepted else []):
                    raise AssertionError((item,result))
    items=[(cmd,flag,answer) for cmd in (G,L,C) for flag in FLAGS
           for answer in ("","y","YES","yeS","no","yes please"," y","y ","n")]
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(one,items))
    print(f"Trust confirmation: {len(items)} real terminal decisions and HTTP exchanges match.")


def boundaries(npm,binary,isolated_env):
    count=0
    for flag in ("","--json","--color=always"):
        def redirect(url,method,path,headers,body):
            if path!="/other":
                return Reply({},307,{"location":"/other"})
            return echo(url,method,path,headers,body)
        for cmd,files,route,method,path,error,redirected in [
            (G+" -y --offline",DATA,echo,"POST","/-/package/pkg/trust",b"ENOTCACHED",False),
            ("revoke pkg --id=abc --offline",DATA,echo,"DELETE","/-/package/pkg/trust/abc",b"ENOTCACHED",False),
            ("revoke pkg --id=.",DATA,echo,"DELETE","/-/package/pkg/trust/",b"ETRUSTUNSAFE",False),
            ("revoke pkg --id=..",DATA,echo,"DELETE","/-/package/pkg/",b"ETRUSTUNSAFE",False),
            ("revoke ^1 --id=abc",DATA,echo,"DELETE","/-/package/undefined/trust/abc",b"ETRUSTUNSAFE",False),
            (G.replace("pkg","^1")+" -y",DATA,echo,"POST","/-/package/undefined/trust",b"ETRUSTUNSAFE",False),
            (G,DATA|{"project/.npmrc":"yes=true\n"},echo,"POST","/-/package/pkg/trust",b"User cancelled",False),
            (G.replace("org/repo","../repo")+" -y",DATA,echo,"POST","/-/package/pkg/trust",
             b"Invalid trusted publishing configuration",False),
            (C.replace("github.com","user@github.com")+" -y",DATA,echo,"POST","/-/package/pkg/trust",
             b"Invalid vcs-origin",False),
            ("revoke pkg --id=abc",DATA,redirect,"DELETE","/-/package/pkg/trust/abc",b"EUNSAFEREDIRECT",True),
            (G+" -y",DATA,redirect,"POST","/-/package/pkg/trust",b"EUNSAFEREDIRECT",True),
            ("list pkg",DATA,redirect,"GET","/-/package/pkg/trust",b"EUNSAFEREDIRECT",True),
        ]:
            item=(Case(f"trust {cmd} {flag}",files=files),route)
            a,b=pair("trust",(f"guard-{count}",item),npm,binary,isolated_env)
            steps=[(method,path)]+([(method,"/other")] if redirected else [])
            if (a[0]!=0 or b[0]!=1 or error not in b[2] or a[3]!=b[3]
                    or [(r[0],r[1]) for r in a[4]]!=steps or b[4]!=(a[4][:1] if redirected else [])):
                raise AssertionError((cmd,flag,a,b))
            count+=1
    print(f"Trust: {count} separate offline, redirection, identifier and consent safeguards verified.")


def check_trust(npm,binary,isolated_env):
    check_registry_cases("trust",list(cases()),npm,binary,isolated_env)
    interactive(npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
