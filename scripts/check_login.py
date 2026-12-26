"""test/lib/commands/login.js and npm-profile web and Couch protocols on loopback."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path
import json
import os
import re
import signal
import tempfile
import time

from account_terminal import account_case, paired, run
from check_cli import worker_count
from check_registry_cli import check_registry_cases, pair
from check_whoami import creds, ini, BASIC, COMBINED, MIRROR, TOKEN
from mock_registry import Registry, Reply, compare_results
from reference import BIN

NEW="fixture-session-token"
TOKEN_REPLY=Reply({"token":NEW})
FLAGS=("","--json","--silent","--color=always","--loglevel=warn")
AUTH=creds(extra=MIRROR+ini(BASIC,"mirror/"))
FILE="home/.npmrc"
SECRET=b"fixture-password"
ENTER=b"Press ENTER to open in the browser...\x1b[38G"


def web(post=None,final=TOKEN_REPLY,wait=0,done="local",delay=0,login="enter"):
    count=0
    def session(url,method,path,headers,body):
        nonlocal count
        if method=="POST":
            count=0
            if post:
                return post
            directory=path.split("/-/v1/login")[0]
            target={"local":url.rstrip("/")+directory+"/done?poll=sample",
                    "canonical":"https://registry.npmjs.org/done?check=val%20ue",
                    "prefixed":"https://registry.npmjs.org"+directory+"/done?check=a+b",
                    "similar":"https://registry.npmjs.org/mirror2/status?query=1",
                    "outside":url+"other/poll","insecure":url+"poll"}.get(done,done)
            return Reply({"loginUrl":url+login,"doneUrl":target})
        if method!="GET":
            raise AssertionError((method,path))
        if delay:
            time.sleep(delay)
        if count<wait:
            count+=1
            return Reply({},202,{"retry-after":"0.002"})
        return final
    return session


def cases():
    for files in ({},creds(),creds(BASIC),creds(COMBINED),AUTH,
                  creds(extra="{AUTH_SCOPE}:email=acct@example.invalid\n"),
                  {FILE:"# preferences\ncolor=false\n_token=previous\n"},
                  {FILE:"registry={URL}\n{AUTH_SCOPE}:_authToken=old\n{AUTH_SCOPE}:always-auth=true\n"},
                  {FILE:"audit=false\n@other:registry={URL}other/\n{AUTH_SCOPE}other/:_authToken=other\n"}):
        for cmd in ("login","login --scope=s","login --scope=@s --registry={URL}",
                    "login --scope=team","login --scope=@other --registry={URL}mirror/",
                    "login --registry={URL}mirror/","login --no-browser","login extra words"):
            for flag in FLAGS:
                yield account_case(f"{cmd} {flag}",files),web()
    for mode in ("local","canonical","prefixed","similar"):
        for cmd in ("login","login --scope=s","login --registry={URL}mirror/"):
            for flag in FLAGS:
                for wait in (0,1,3):
                    yield account_case(f"{cmd} {flag}",AUTH),web(wait=wait,done=mode,login="web?v=x%20y")
    for fail in [Reply({}),Reply(None),Reply(b"bad json"),Reply(b""),Reply(b"",204),Reply({"token":"abc"},201),
                 Reply({"doneUrl":"file:///tmp/p","loginUrl":"data:stuff"}),Reply({"token":""}),
                 Reply({"loginUrl":"https://example.invalid/"}),Reply({"doneUrl":"https://example.invalid/"}),
                 *[Reply({"error":"unavailable"},s) for s in (400,401,403,404,405,409,418,429,499,500,501,503)]]:
        for flag in FLAGS:
            yield account_case("login "+flag,AUTH),web(post=fail)
            yield account_case("login "+flag,AUTH),web(final=fail)
    for auth in ("--auth-type legacy","--otp=123456","--auth-type=web --otp=123456"):
        for files in ({},creds(BASIC),creds(COMBINED),AUTH):
            for flag in FLAGS:
                yield account_case(f"login {auth} {flag}",files),web()


def check_login(npm,binary,isolated_env):
    check_registry_cases("login",list(cases()),npm,binary,isolated_env)
    login_dialogs(npm,binary,isolated_env)


def checked_dates(label):
    def decode(rows,start,end,side):
        directory=BIN.parent/"login-raw"/str(label)/side
        directory.mkdir(parents=True,exist_ok=True)
        (directory/"times").write_text(f"{start} {end}\n")
        out=[]
        expected=None
        for i,(method,path,headers,body) in enumerate(rows):
            if method=="PUT":
                (directory/f"{i}-put.json").write_bytes(body)
                stamp=json.loads(body)["date"]
                raw=stamp.encode()
                match=re.fullmatch(rb"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z",raw)
                when=datetime.strptime(stamp,"%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc)
                ms=round(when.timestamp()*1000)
                segment=b'"date":"'+raw+b'"'
                if (not match or not start<=ms<=end or body.count(segment)!=1 or
                        int(headers["content-length"])!=len(body)):
                    raise AssertionError((label,side,start,end,body))
                if "/-rev/" not in path:
                    expected=stamp
                if stamp!=expected:
                    raise AssertionError((label,"revision date changed",stamp,expected))
                body=body.replace(segment,b'"date":"<validated-ms-utc>"')
            out.append((method,path,headers,body))
        return out
    return decode


def couch(conflict=False,answer=TOKEN_REPLY,challenge="",profile=None):
    def route(url,method,path,headers,body):
        if method=="POST":
            return Reply({},404)
        phase="read" if method=="GET" else ("update" if "/-rev/" in path else "initial")
        if phase==challenge and not headers.get("npm-otp"):
            return Reply({},401,{"www-authenticate":"OTP"})
        if conflict and phase=="initial":
            return Reply({},409)
        if phase=="read":
            return profile or Reply({"_id":"org.couchdb.user:alice","_rev":"3-xyz","name":"alice",
                                     "password":"overwritten","roles":["member"],"other":"value"})
        return answer
    return route


def prompt(text,tty):
    return (text+f"\x1b[{len(text)+1}G".encode()) if tty else text


def legacy_cases():
    for tty in (True,False):
        user=prompt(b"Username: ",tty)
        password=prompt(b"Password: ",tty)
        steps=[(user,b"alice\n"),(password,SECRET+b"\n")]
        # login.js: retain the existing email and respect a configured scope.
        email=creds(extra="{AUTH_SCOPE}:email=acct@example.invalid\n")
        yield "--auth-type=legacy","",email,tty,steps,couch()
        yield "--auth-type=legacy --scope=@s","",{FILE:MIRROR},tty,steps,couch()
        for flag in ("","--json","--silent","--color=always"):
            for extra in ("--auth-type=legacy","--otp=000123","--auth-type=legacy --scope=a",""):
                for data in ({},creds()):
                    for conflict in (False,True):
                        yield extra,flag,data,tty,steps,couch(conflict)
            for answer in (Reply({},400),Reply({"error":"denied"},403),Reply({},404),Reply({},500),
                           Reply({},503),Reply(None),Reply({}),Reply(b"bad json"),Reply(b"",204)):
                yield "--auth-type=legacy",flag,{},tty,steps,couch(answer=answer)
            for old,person in ((BASIC,"alice"),(COMBINED,"bob")):
                initial=prompt(f"Username: ({person}) ".encode(),tty)
                hidden=prompt(b"Password: (<default hidden>) ",tty)
                for use in (True,False):
                    send=[(initial,b"\n" if use else b"carol\n"),(hidden,b"\n" if use else SECRET+b"\n")]
                    yield "--auth-type=legacy",flag,creds(old),tty,send,couch()
            for invalid in ("","ALICE","x y",".dot","a'b","alice/one"):
                hint=prompt(f"Username: ({invalid}) ".encode(),tty) if invalid else user
                yield "--auth-type=legacy",flag,{},tty,[(user,invalid.encode()+b"\n"),(hint,b"alice\n"),
                    (password,SECRET+b"\n")],couch()
            if tty:
                for phase in ("initial","read","update"):
                    for otp in (b"123 456\n",b"\x03"):
                        yield "--auth-type=legacy",flag,{},tty,steps+[(b"Enter OTP: \x1b[12G",otp)],couch(True,challenge=phase)
                for send in ([(user,b"\x03")],[(user,b"alice\n"),(password,b"\x03")],
                             [(user,b"x\x7falice\n"),(password,b"x\x7f"+SECRET+b"\n")]):
                    yield "--auth-type=legacy",flag,{},tty,send,couch()
            else:
                yield "--auth-type=legacy",flag,{},tty,steps,couch(challenge="initial")


def compare_legacy(npm,binary,isolated_env,item):
    i,(mode,flag,files,tty,steps,route)=item
    case=account_case(f"login --color=false {mode} {flag}",files)
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps,tty=tty,stdout_tty=tty,
                          decode_requests=checked_dates(i))
    compare_results(str((i,case.args,tty,steps)),a,b)
    if ea or eb or any(x in a[1]+a[2] for x in (SECRET,NEW.encode())):
        raise AssertionError(("leaked credential",i,a[:3]))
    if a[0]==0 and (a[3][FILE][1]!=0o600 or NEW.encode() not in a[3][FILE][2]):
        raise AssertionError((i,"missing credentials",a[3][FILE]))


def browser_cases():
    for flag in ("","--json","--silent","--color=always"):
        for browser in ("","--browser=custom","--no-browser"):
            for action in ([None] if browser=="--no-browser" else [None,b"\r",b"\x03"]):
                for poll in (TOKEN_REPLY,Reply({"error":"unavailable"},503)):
                    yield flag,browser,action,poll


def compare_browser(npm,binary,isolated_env,item):
    from threading import Event
    flag,browser,action,reply=item
    polling,submitted=Event(),Event()
    def reset():
        polling.clear()
        submitted.clear()
    def respond(url,m,p,h,b):
        if m=="GET":
            polling.set()
            if action:
                if not submitted.wait(8):
                    raise AssertionError("no terminal reply")
                time.sleep(.23)
            else:
                time.sleep(.06)
            return reply
        return web()(url,m,p,h,b)
    def key(root,child,source):
        if not polling.wait(8):
            raise AssertionError("polling did not start")
        os.write(source,action)
        submitted.set()
    steps=[(ENTER,key)] if action else []
    case=account_case(f"login --color=false {flag} {browser}",creds())
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,respond,steps,reset=reset)
    compare_results(str(item),a,b)
    if ea or eb or ("home/opened" in a[3])!=(action==b"\r") or NEW.encode() in a[1]+a[2]:
        raise AssertionError(("browser invocation",item,a[:3],a[3].get("home/opened")))


def redirect(phase):
    def route(url,m,path,h,b):
        if m==phase and path!="/final":
            return Reply({},307,{"location":url+"final"})
        return web()(url,m,path,h,b)
    return route


def page(url,method,path,headers,body):
    if method=="POST":
        return Reply({"loginUrl":url.replace("://","://user:private@")+"enter","doneUrl":url+"check"})
    return TOKEN_REPLY


def web_guards():
    for flag in ("","--json","--silent"):
        for opts,route,count,code in (
                ("--dry-run",web(),0,""),("--offline",web(),0,"ENOTCACHED"),
                ("--registry={URL}nested",web(),0,"ELOGINUNSAFE"),
                ("--registry={URL}mirror/",web(done="outside"),1,"E200"),
                ("",page,1,"E200"),("",redirect("POST"),1,"EUNSAFEREDIRECT"),
                ("",redirect("GET"),2,"EUNSAFEREDIRECT")):
            yield account_case(f"login {flag} {opts}"),route,count,code,FILE,None,3 if code=="EUNSAFEREDIRECT" else 2
        project={"project/.npmrc":"@foo:registry={URL}mirror/\n"}
        yield account_case("login --scope=foo "+flag,project),web(),0,"ELOGINUNSAFE",FILE,None,2
        for t in ("null","true","false","${HOST}","a b","\nbad"):
            yield account_case("login "+flag),web(final=Reply({"token":t})),2,"E200",FILE,t.encode(),2
        for parent in (True,False):
            name,key,target=("home/safe/config","home/path","safe") if parent else ("home/other",FILE,"other")
            opt=" --userconfig=../home/path/config" if parent else ""
            case=account_case("login "+flag+opt,{name:"# ex\n"},links={key:target})
            yield case,web(),0,"EAUTHCONFIG",name,None,2


def check_web_guard(npm,binary,isolated_env,item):
    case,route,count,code,file,token,expected=item
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,[],tty=False,stdout_tty=False)
    data=a[3].get(file)
    if a[0]!=0 or ea or not data or len(a[4])!=expected or (token or NEW.encode()).replace(b"\n",b"\\n") not in data[2]:
        raise AssertionError(("npm baseline",case.args,a[:3],data,a[4]))
    if b[0]!=int(bool(code)) or eb or len(b[4])!=count or b[4]!=a[4][:count] or b"private" in b[1]+b[2]:
        raise AssertionError(("login guard",case.args,b[:3],b[4]))
    if "--silent" not in case.args and code.encode() not in b[2]:
        raise AssertionError((case.args,code,b[:3]))
    if file!=FILE:
        if b[3][file][2]!=b"# ex\n" or not all(b[3][key]==("link",target) for key,target in case.links.items()):
            raise AssertionError(("foreign config changed",case.args,b[3]))
    elif FILE in b[3]:
        raise AssertionError(("wrote credentials",case.args,b[3][FILE]))


def credential_cases():
    def stale(root,child,source):
        (root/FILE).write_text("audit=false\n")
        os.write(source,SECRET+b"\n")
    for flag in ("","--json","--color=always"):
        def item(kind,route,files=None,action=SECRET+b"\n",web_case=False):
            case=account_case(f"login {flag}"+("" if web_case else " --auth-type=legacy"),files)
            steps=[] if web_case else [(b"Username: ",b"alice\n"),(b"Password: ",action)]
            return kind,case,route,steps
        for old in ({"name":"bob","_rev":"3-xyz"},{"name":"alice"},{"_rev":"a/b"},{"_rev":None},
                    {"_id":"org.couchdb.user:bob","_rev":"123"}):
            yield item("identity",couch(conflict=True,profile=Reply(old)))
        yield item("stale",couch(),{FILE:"fund=true\n"},stale)
        yield item("echo",couch())
        reflected={"npm-notice":SECRET.decode()}
        yield item("password",couch(answer=Reply({"error":"bad "+SECRET.decode()},403,reflected)))
        yield item("headers",couch(answer=Reply({"token":NEW},200,reflected)))
        yield item("token",web(final=Reply({"token":NEW},200,{"npm-notice":NEW})),web_case=True)


def check_credential_guard(npm,binary,isolated_env,indexed):
    i,(kind,case,route,steps)=indexed
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps,tty=kind=="echo",stdout_tty=False,
                         decode_requests=checked_dates(f"guard-{i}"))
    def fail():
        raise AssertionError((kind,case.args,a[:3],b[:3],ea,eb,a[3].get(FILE),b[3].get(FILE)))
    if eb or SECRET in b[1]+b[2] or NEW.encode() in b[1]+b[2]:
        fail()
    if b[4]!=a[4][:len(b[4])] or a[0]!=int(kind=="password"):
        fail()
    if kind=="identity":
        if (len(b[4])!=2 or len(a[4])!=3 or b[0]!=1 or FILE in b[3] or b"ELOGIN" not in b[2]
                or NEW.encode() not in a[3][FILE][2] or a[4][-1][0]!="PUT"):
            fail()
    elif kind=="stale":
        if (NEW.encode() not in a[3][FILE][2] or len(b[4])!=1 or b[3][FILE][2]!=b"audit=false\n"
                or b[0]!=1 or b"EAUTHCONFIG" not in b[2]):
            fail()
    else:
        if a[0]!=b[0] or a[3:]!=b[3:]:
            fail()
        if kind=="echo":
            compare_results("redirected stdout",a,b)
            if SECRET not in ea:
                fail()
        elif (NEW.encode() if kind=="token" else SECRET) not in a[2]:
            fail()
        if kind=="password" and "--json" in case.args:
            prompts=b"Username: Password: "
            if (not b[1].startswith(prompts) or json.loads(b[1][len(prompts):])["error"]["code"]!="E403"
                    or SECRET not in a[1]):
                fail()


def login_dialogs(npm,binary,isolated_env):
    def check(fn,items):
        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            return len(list(pool.map(lambda it:fn(npm,binary,isolated_env,it),items)))
    a=check(compare_legacy,enumerate(legacy_cases()))
    b=check(compare_browser,browser_cases())
    print(f"Login dialogs: {a} Couch sessions and {b} browser terminal sessions match.")
    w=check(check_web_guard,web_guards())
    c=check(check_credential_guard,enumerate(credential_cases()))
    print(f"Login: {w+c} separate credential, endpoint, preview and terminal safeguards verified.")
