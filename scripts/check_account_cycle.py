"""Exchange account state across both binaries using only ephemeral fixtures."""
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from account_terminal import account_case
from check_cli import fixture,snapshot
from mock_registry import Registry,Reply,compare_results
from reference import reference_command
from test_ports import guard


class Directory:
    def __init__(self):
        self.reset()

    def reset(self):
        self.user=None
        self.tokens=[]
        self.serial=0

    def __call__(self,url,m,path,h,b):
        uri="/-/npm/v1/tokens"
        auth=h.get("authorization")
        if path=="/-/v1/login" and m=="POST":
            if auth or json.loads(b)!={} or self.user:
                raise AssertionError("unexpected login state")
            return Reply({"loginUrl":url+"enter","doneUrl":url+"ready"})
        if path=="/ready" and m=="GET":
            if auth or self.user or b:
                raise AssertionError("unexpected approval")
            self.user="fixture-session"
            return Reply({"token":self.user})
        if not self.user or auth!="Bearer "+self.user:
            raise AssertionError("wrong session")
        if path=="/-/whoami" and m=="GET":
            return Reply({"username":"alice"})
        if path==uri and m=="GET":
            return Reply({"objects":self.tokens,"urls":{}})
        if path==uri and m=="POST":
            data=json.loads(b)
            if data!={"name":f"job-{self.serial}","password":"synthetic",
                      "packages_and_scopes_permission":"read-write-stage-only"}:
                raise AssertionError(data)
            entry={"key":f"shared{self.serial}abcdef","name":data["name"],"token":f"hint-{self.serial}",
                   "created":"2026-12-20T12:00:00.000Z","cidr_whitelist":[],"readonly":False}
            self.serial+=1
            self.tokens.append(entry)
            return Reply(entry|{"token":entry["token"]+"-new"})
        if path.startswith(uri+"/token/") and m=="DELETE":
            key=path.removeprefix(uri+"/token/")
            entry=next(row for row in self.tokens if row["key"]==key)
            if key.endswith("1abcdef") and len(self.tokens)==1:
                self.tokens.remove(entry)
            elif key.endswith("0abcdef") and len(self.tokens)==2:
                self.tokens.remove(entry)
            else:
                raise AssertionError("wrong token removed")
            return Reply({})
        if path=="/-/user/token/"+self.user and m=="DELETE":
            if self.tokens:
                raise AssertionError("unrevoked tokens")
            self.user=None
            return Reply({})
        raise AssertionError((m,path))


def execute(npm,binary,server,cwd,env,cmd,lean):
    args=shlex.split(cmd)
    program=[binary] if lean else reference_command(npm,args)
    server.requests.clear()
    result=subprocess.run(guard([server.server.server_port],[*program,*args]),cwd=cwd,env=env,
                          stdin=subprocess.DEVNULL,capture_output=True,timeout=40)
    return result.returncode,result.stdout,result.stderr,snapshot(cwd.parent),list(server.requests)


def cycle(npm,binary,isolated_env):
    issue="token create --password=synthetic --packages-and-scopes-permission=read-write-stage-only --name=job-"
    commands=["login --no-browser","whoami --json","token ls --json",issue+"0",issue+"1",
              "token ls --json","token rm shared","token revoke shared0 missing","token rm shared0",
              "token ls --json","token delete shared","token ls --json","logout","whoami"]
    state=Directory()
    gold=[]
    with Registry(state,accept_order=True) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        for mode in range(4):
            state.reset()
            root=Path(tmp)/"fixture"
            root.mkdir()
            cwd,env=fixture(account_case("",{"home/.npmrc":"fund=false\n"}),root,isolated_env)
            env.update(server.env())
            for i,cmd in enumerate(commands):
                lean=mode if mode<2 else (mode+i)%2
                row=execute(npm,binary,server,cwd,env,cmd,lean)
                code,out,err,fs,requests=row
                if code!=int(i in (6,7,13)) or b"synthetic" in out+err or b"fixture-session" in out+err:
                    raise AssertionError((cmd,mode,row))
                if i in (6,7) and [m for m,*_ in requests]!=["GET"]:
                    raise AssertionError("a failed batch revoked a credential")
                if i==13 and requests:
                    raise AssertionError("whoami sent a request after logout")
                if i in (2,5,9,11):
                    ids={2:[],5:["shared0","shared1"],9:["shared"],11:[]}
                    if [x["id"] for x in json.loads(out)]!=ids[i]:
                        raise AssertionError((cmd,mode,i,out))
                saved=fs["home/.npmrc"]
                if saved[1]!=0o600 or (b"fixture-session" in saved[2])!=(i<12) or b"hint-" in saved[2]:
                    raise AssertionError(("credential state",mode,cmd,saved))
                if mode==0:
                    gold.append(row)
                else:
                    compare_results(f"Account cycle mode {mode} step {i} {cmd}",gold[i],row)
            if state.user is not None or state.tokens:
                raise AssertionError("account state not cleared")
            shutil.rmtree(root)
    print(f"Account cycle: {len(commands)*4} login, identity, issuance, revocation and logout steps match.")


def rotate(npm,binary,isolated_env):
    def route(url,m,path,h,b):
        name={"Bearer auth-one":"first","Bearer auth-two":"second"}[h["authorization"]]
        if (m,path,b)!=("GET","/-/npm/v1/tokens",b""):
            raise AssertionError((m,path,b))
        return Reply({"objects":[{"key":name,"token":name+"-hint"}],"urls":{}},
                     headers={"cache-control":"public,max-age=300"})
    with Registry(route) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        for lean in (False,True):
            root=Path(tmp)/"fixture"
            root.mkdir()
            cwd,env=fixture(account_case(""),root,isolated_env)
            env.update(server.env())
            names,requests=[],[]
            for credential in ("one","two"):
                data=server.url[5:]+":_authToken=auth-"+credential+"\n"
                (root/"home/.npmrc").write_text(data)
                code,out,err,fs,reqs=execute(npm,binary,server,cwd,env,"token ls --json",lean)
                if code!=0 or err:
                    raise AssertionError((code,out,err))
                names.append(json.loads(out)[0]["key"])
                requests.extend(h["authorization"] for _,_,h,_ in reqs)
            cached=[v[2] for k,v in fs.items() if "/_cacache/" in k and v[0]=="file"]
            if lean:
                if names!=["first","second"] or requests!=["Bearer auth-one","Bearer auth-two"] or cached:
                    raise AssertionError(("account reuse",names,requests,cached))
            elif names!=["first","first"] or requests!=["Bearer auth-one"] or not any(b"first-hint" in v for v in cached):
                raise AssertionError(("changed cache baseline",names,requests,cached))
            shutil.rmtree(root)
    print("Token lists: switched accounts never reuse a cached token listing.")
