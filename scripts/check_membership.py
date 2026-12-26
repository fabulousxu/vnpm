"""test/lib/commands/{org,team}.js and libnpm{org,team} over synthetic HTTP."""
import json
from check_cli import Case
from check_registry_cli import pair,check_registry_cases
from check_whoami import TOKEN, MIRROR, creds, ini
from mock_registry import Reply

FLAGS=("", "--json", "--parseable", "--silent", "--color=always", "--json --parseable",
       "--json --silent","--parseable --silent")
DATA=creds(extra=MIRROR+ini("_authToken=child","mirror/"))
ROSTER={"zed":"admin","alice":"developer","bob":"owner"}
DETAIL={"org":{"name":"fixture","size":2},"user":"test","role":"admin"}


def groups(url,method,path,headers,body):
    if method=="GET":
        if path.endswith("/user"):
            return Reply(ROSTER)
        return Reply(["z","alice","abc","alice","y"])
    if "/org/" in path and path.endswith("/user") and method=="PUT":
        return Reply(DETAIL)
    return Reply({})


def cases():
    # Preserve an explicit empty argument in its original position (org.js).
    for cmd in ("org add '' username","org add orgname ''","org rm '' username"):
        yield Case(cmd,files=DATA),groups
    for cmd in ("org","org list s","org add","org rm","org set s","org rm s","org set @a b user",
                "org set s u OWNER","org set s u owner extra","org ls","org add s a","org set @s @alice",
                "org set @s ~alice developer","org add ~s bob admin","org set foo/foo a/b owner",
                "org rm @s @alice","org rm ~s ~alice","org rm s alice ignored","org ls @s",
                "org ls s alice","org ls s missing","org ls s @alice","org ls s zed extra","org ls s/f",
                "team","team delete s:t","team list s","team create @s:t","team create s:t:q",
                "team create @s:special+name","team destroy s:t","team destroy @@s:t:q",
                "team add s:t @alice","team add s:t","team rm s:t ~alice","team rm @s:t",
                "team add @s/t:t/w user","team ls @s:t","team ls s","team ls @s:","team ls abc:xyz:dev",
                "team ls @s:t user","team ls s/t","team ls @s"):
        for flag in FLAGS:
            yield Case(f"{cmd} {flag}",files=DATA),groups
    for cmd in ("org ls s","org set s a","org rm s a","team add s:t a","team rm s:t a","team create s:t",
                "team destroy s:t","team ls s","team ls s:t"):
        for flag in ("--scope=s","--scope=@other","--scope=@s --json","--otp=987654","--registry={URL}mirror/",
                     "--long","--no-description","--description","--json --color=always"):
            for files in (DATA,{}):
                yield Case(f"{cmd} {flag}",files=files),groups
        for res in (Reply({},404),Reply({"error":"denied"},403),Reply({},401,{"www-authenticate":"OTP"}),
                    Reply({},401,{"www-authenticate":"Bearer"}),Reply({},500),Reply(b"bad json"),
                    Reply(b"not json"),Reply(b""),Reply(b"",204),Reply({},202)):
            for flag in ("","--json","--color=always","--silent"):
                yield Case(f"{cmd} {flag}",files=DATA),res
    for doc in ({"z":"admin","amy":"owner"},{"user":"owner"},{},None,["amy","amy","zed"],False,[],
                {"zed":"developer","abc":False,"user":None,"foo":"","xyz":0},
                {"user":"u","__proto__":"text","constructor":"c","0":"zero","2":"two"},
                {"😀":"owner","Ｑ":"admin","Z":"developer","a":"admin","ê":"developer"},
                ["😀","Ａ","a","β","Z","a"],["",False,None,"z",3,True,{"name":"john"}]):
        for cmd in ("org ls org","org ls org user","org rm org u","team ls org","team ls org:dev"):
            for flag in ("","--json","--parseable","--color=always"):
                yield Case(f"{cmd} {flag}"),Reply(doc)
    for doc in (DETAIL,DETAIL|{"org":{"name":"x","size":1}},DETAIL|{"org":{"name":"x","size":"1"}},
                DETAIL|{"org":{}},DETAIL|{"org":None},DETAIL|{"user":None,"role":False},
                {"org":{"name":"x","size":0}},None,["a","b"],{"foo":1}):
        for flag in FLAGS:
            yield Case(f"org set test u {flag}"),Reply(doc)


def check_membership(npm,binary,isolated_env):
    check_registry_cases("membership",list(cases()),npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
    cycle(npm,binary,isolated_env)


def boundaries(npm,binary,isolated_env):
    count=0
    for f in ("","--json","--color=always"):
        for command,path in (("org ls ..","/-/user"),("org rm @ user","/-/org//user"),("org set . foo","/-/org/user"),
                ("team ls .","/-/org/team?format=cli"),("team destroy .:q","/-/team/q"),
                ("team rm s:.. test","/-/team/user"),("team create o:","/-/org/o/team"),
                ("team ls","/-/org//team?format=cli")):
            c=Case(f"{command} {f}",files=DATA)
            a,b=pair("membership",(f"unsafe-{count}",(c,Reply(DETAIL))),npm,binary,isolated_env)
            error=b"EINVALIDORG" if command.startswith("org") else b"EINVALIDTEAM"
            if (a[0]!=0 or [r[1] for r in a[4]]!=[path]*(2 if "org rm" in command else 1) or
                    b[0]!=1 or b[4] or a[3]!=b[3] or error not in b[2]):
                raise AssertionError((command,a,b))
            count+=1
        for cmd in ("team create","team destroy one","team add invalid user","team rm :bad user"):
            c=Case(f"{cmd} {f}",files=DATA)
            a,b=pair("membership",(f"invalid-{count}",(c,groups)),npm,binary,isolated_env)
            if (a[0]!=1 or b[0]!=1 or a[3:]!=b[3:] or a[4] or b"libnpmteam" not in a[2]
                    or b"libnpmteam" in b[2] or any(b"EINVALIDTYPE" not in r[2] or
                      b"Expected string but got null" not in r[2] for r in (a,b))):
                raise AssertionError((cmd,a,b))
            count+=1
        for cmd in ("org set org user","org rm org user","team create org:dev","team add org:dev user",
                    "team rm org:dev user","team destroy org:dev"):
            for option in ("--dry-run","--offline"):
                c=Case(f"{cmd} {f} {option}",files=DATA)
                a,b=pair("membership",(f"simulation-{count}",(c,Reply(DETAIL))),npm,binary,isolated_env)
                offline=option=="--offline"
                expected=int(offline and cmd.startswith("org rm"))
                message=b"ENOTCACHED" if offline else b"Dry run, no membership changes submitted"
                if (a[0]!=expected or b[0]!=int(offline) or a[3]!=b[3] or b[4] or not a[4]
                        or a[4][0][0] not in ("PUT","DELETE") or message not in b[2]):
                    raise AssertionError((cmd,c,a,b))
                count+=1
    print(f"Membership: {count} distinct path, JavaScript stack, dry-run and offline cases verified.")


class Directory:
    def __init__(self):
        self.org={"lead":"owner"}
        self.teams={}

    def __call__(self,url,method,path,headers,body):
        if headers.get("authorization")!="Bearer sample-token":
            raise AssertionError((method,path,headers))
        if method!="GET" and headers.get("npm-otp")!="123456":
            return Reply({},401,{"www-authenticate":"OTP"})
        data=json.loads(body) if body else {}
        if path=="/-/org/org/user":
            if method=="GET":
                return Reply(self.org)
            user=data["user"]
            if method=="PUT":
                self.org[user]=data["role"]
                return Reply({"org":{"name":"org","size":len(self.org)},"role":data["role"],"user":user})
            if method=="DELETE" and all(user not in s for s in self.teams.values()):
                del self.org[user]
                return Reply({})
        if path=="/-/org/org/team?format=cli" and method=="GET":
            return Reply(["org:"+name for name in self.teams])
        if path=="/-/org/org/team" and method=="PUT":
            self.teams[data["name"]]=[]
            return Reply({})
        if path=="/-/team/org/dev" and method=="DELETE":
            del self.teams["dev"]
            return Reply({})
        if path=="/-/team/org/dev/user?format=cli" and method=="GET":
            return Reply(self.teams["dev"])
        if path=="/-/team/org/dev/user" and data["user"] in self.org:
            members=self.teams["dev"]
            if method=="PUT":
                members.append(data["user"])
            elif method=="DELETE":
                members.remove(data["user"])
            else:
                raise AssertionError((method,path))
            return Reply({})
        raise AssertionError((method,path,data))


def cycle(npm,binary,isolated_env):
    from pathlib import Path
    import shlex
    import shutil
    import subprocess
    import tempfile
    from check_cli import fixture,snapshot
    from mock_registry import Registry,compare_results
    from reference import reference_command
    from test_ports import guard

    commands=[
        "org ls org --json","org add org zed","org ls org zed", "org set @org @alice admin --parseable",
        "org ls org --json","team create @org:dev","team add org:dev zed --json","team add org:dev alice",
        "team ls org","team ls org:dev --json","team rm org:dev zed --parseable",
        "org rm org zed --json","org ls @org","team ls @org:dev --parseable","team destroy org:dev",
        "org rm @org @alice","team ls org --json","org ls org --json",
    ]
    state=Directory()
    expected=[]
    with Registry(lambda *args:state(*args)) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root=Path(tmp)/"fixture"
        for mode in range(4):
            state=Directory()
            root.mkdir()
            conf=server.url.removeprefix("http:")+":_authToken=sample-token\n"
            cwd,env=fixture(Case("",files={"home/.npmrc":conf}),root,isolated_env)
            env.update(server.env())
            for i,cmd in enumerate(commands):
                server.requests.clear()
                args=shlex.split(cmd)+["--otp=123456"]
                use_lean=mode if mode<2 else (mode+i)%2
                tool=[binary] if use_lean else reference_command(npm,args)
                run=subprocess.run(guard([server.server.server_port],[*tool,*args]),cwd=cwd,env=env,
                                   capture_output=True,timeout=40)
                result=run.returncode,run.stdout,run.stderr,snapshot(root),list(server.requests)
                if run.returncode or run.stderr:
                    raise AssertionError((cmd,run))
                if i==9 and json.loads(run.stdout)!=["alice","zed"]:
                    raise AssertionError(result)
                if i==11 and (json.loads(run.stdout)!={"user":"zed","org":"org","userCount":2,"deleted":True}
                              or [r[0] for r in server.requests]!=["DELETE","GET"]):
                    raise AssertionError(result)
                if mode==0:
                    expected.append(result)
                else:
                    compare_results(f"membership mode {mode} step {i} {cmd}",expected[i],result)
            if state.org!={"lead":"owner"} or state.teams or json.loads(run.stdout)!=state.org:
                raise AssertionError("incomplete round trip")
            shutil.rmtree(root)
    print(f"Membership: {4*len(commands)} steps across role assignments, team changes and removals match.")
