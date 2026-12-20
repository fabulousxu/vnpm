"""Web OTP (lib/utils/auth.js, error-message.js) over real loopback requests and terminals."""
from concurrent.futures import ThreadPoolExecutor
import os
from threading import Event
import time

from account_terminal import account_case, paired
from check_cli import worker_count
from check_login import ENTER,checked_dates,couch,SECRET,NEW
from check_mfa import COMMANDS
from check_whoami import creds
from mock_registry import Reply,compare_results

CODE="web-temporary-code"
SUCCESS=Reply({"token":CODE})
POLL="/status?poll=1"
FLAGS=("","--silent","--json","--color=always")


def challenge(url,dest=None,page=None):
    return Reply({"authUrl":page or url+"browser","doneUrl":dest or url.rstrip("/")+POLL},
                 401,{"www-authenticate":"OTP"})


def cases():
    for cmd in COMMANDS:
        for flag in FLAGS:
            for mode in ("auto","enter","disabled","pipe"):
                yield cmd,flag,mode,"success"
    for cmd in COMMANDS[:2]:
        for flag in FLAGS:
            yield cmd,flag,"cancel","success"
            for mode in ("auto","disabled"):
                for result in ("reject","invalid","null","badjson","empty","denied","retry","error"):
                    yield cmd,flag,mode,result


def session(read,endpoint,mode,result):
    pending=Event()
    responded=Event()
    count=0
    def reset():
        nonlocal count
        count=0
        pending.clear()
        responded.clear()
    action=b"\r" if mode=="enter" else b"\x03"
    def act(root,child,fd):
        if not pending.wait(8):
            raise AssertionError("missed web OTP request")
        os.write(fd,action)
        responded.set()
    steps=[(ENTER,act)] if mode in ("enter","cancel") else []
    def route(url,m,path,h,b):
        nonlocal count
        if path==POLL:
            count+=1
            pending.set()
            if steps:
                if not responded.wait(8):
                    raise AssertionError("no reply to web challenge")
                time.sleep(.22)
            if result=="retry" and count<=3:
                return Reply({},202,{"retry-after":"0.002"})
            return {"invalid":Reply({}),"empty":Reply({"token":""}),"null":Reply(None),
                    "badjson":Reply(b"oops"),"denied":Reply({"message":"access denied"},403),
                    "error":Reply({},503)}.get(result,SUCCESS)
        if read or m!="GET":
            if "npm-otp" not in h or result=="reject":
                return challenge(url)
        return endpoint(url,m,path,h,b)
    return route,steps,reset


def check_session(npm,binary,isolated_env,item):
    (cmd,read,endpoint),flag,mode,result=item
    extra="--no-browser" if mode=="disabled" else ""
    case=account_case(f"{cmd} --color=false {flag} {extra}",creds())
    route,steps,reset=session(read,endpoint,mode,result)
    tty=mode!="pipe"
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps,reset=reset,tty=tty,stdout_tty=tty)
    if cmd.startswith("dist-tag ") and tty:
        check_tag_poll(item,a,b)
        requests=b[4]
    else:
        compare_results(str((cmd,flag,mode,result)),a,b)
        requests=a[4]
    codes=[h["npm-otp"] for _,_,h,_ in requests if "npm-otp" in h]
    retry=mode not in ("cancel","pipe") and result in ("success","reject","retry")
    polls=[r for r in requests if r[1]==POLL]
    if (ea or eb or codes!=([CODE] if retry else []) or ("home/opened" in a[3])!=(mode=="enter") or
            len(polls)!=(0 if mode=="pipe" else 4 if result=="retry" else 1) or
            any("npm-otp" in h or m!="GET" for m,p,h,body in polls) or
            CODE.encode() in a[1]+a[2] or any(CODE.encode() in f[2] for f in a[3].values() if f[0]=="file")):
        raise AssertionError(("web challenge",item,a,ea,eb))
    if retry:
        actions=[(m,p,b) for m,p,h,b in requests if p!=POLL]
        if actions[-1]!=actions[-2]:
            raise AssertionError(("request changed",cmd,actions))


def check_tag_poll(item,a,b):
    # npm forwards the whole mutation to the status endpoint. Keep both
    # complete transcripts, and separately require a read-only poll.
    (cmd,_,_),flag,mode,_=item
    adding=cmd.startswith("dist-tag add")
    verb,tag,body=("PUT","beta",b'"2"') if adding else ("DELETE","old",b"")
    base="/-/package/p/dist-tags"
    h0,h1=a[4][0][2],a[4][1][2]
    listing=("GET",base,h0,b"")
    update=(verb,base+"/"+tag,h1,body)
    granted=(verb,base+"/"+tag,{**h1,"npm-otp":CODE},body)
    expected=[listing,update,(verb,POLL,h1,body),granted]
    readonly=[listing,update,("GET",POLL,h0,b""),granted]
    if (a[0]!=0 or a[4]!=expected or "npm-otp" in h0 or "npm-otp" in h1 or
            h0.get("authorization")!="Bearer sample-token" or h1.get("authorization")!="Bearer sample-token"):
        raise AssertionError((cmd,flag,mode,a[4],expected))
    compare_results("dist-tag GET-only verification "+str(item),(*a[:4],readonly),b)


def check_web_mfa(npm,binary,isolated_env):
    rows=list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda it:check_session(npm,binary,isolated_env,it),rows))
    tags=sum(cmd.startswith("dist-tag ") and mode!="pipe" for (cmd,_,_),_,mode,_ in rows)
    print(f"Web OTP: {len(rows)-tags} sessions match, {tags} dist-tag GET-only differences verified.")
    extra(npm,binary,isolated_env)


def guarded(npm,binary,isolated_env,item):
    flag,kind=item
    def route(url,method,path,headers,body):
        poll=url+"mirror/status"
        if method=="GET":
            if kind=="redirect" and path.endswith("/status"):
                return Reply({},307,{"location":url+"mirror/final"})
            if kind=="invalid":
                return Reply({"token":"bad value"})
            if kind=="reserved":
                return Reply({"token":"false"})
            return SUCCESS
        if "npm-otp" in headers:
            return Reply({})
        if kind=="escape":
            poll=url+"mirror2/status"
        if kind=="alternate":
            poll=url+"mirror/%73tatus"
        if kind=="fragment":
            poll+="#key"
        page=url.replace("://","://user:private@")+"open" if kind=="credentials" else url+"open"
        return challenge(url,poll,page)
    case=account_case("trust revoke pkg --id=abc --color=false --registry={URL}mirror/ "+flag+
                      " --no-browser",creds(extra="@s:registry={URL}\n"))
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,[])
    expected={"invalid":"bad value","reserved":"false"}.get(kind,CODE)
    path="/mirror/-/package/pkg/trust/abc"
    status={"escape":"/mirror2/status","alternate":"/mirror/%73tatus"}.get(kind,"/mirror/status")
    polls=[status,"/mirror/final"] if kind=="redirect" else [status]
    rows=[("DELETE",path,None),*(("GET",p,None) for p in polls),("DELETE",path,expected)]
    count=2 if kind in ("redirect","invalid","reserved") else 1
    error={"redirect":b"EUNSAFEREDIRECT","invalid":b"E200","reserved":b"E200"}.get(kind,b"EOTP")
    if (ea or eb or a[0]!=0 or b[0]!=1 or b[3]!=a[3] or b[4]!=a[4][:count] or
            [(m,p,h.get("npm-otp")) for m,p,h,_ in a[4]]!=rows or
            (flag!="--silent" and error not in b[2]) or b"private" in b[1]+b[2] or
            CODE.encode() in b[1]+b[2]):
        raise AssertionError((item,a,b))


def login_mfa(npm,binary,isolated_env,indexed):
    i,(at,flag,browser)=indexed
    service=couch(conflict=True)
    def route(url,m,p,h,b):
        if p==POLL:
            return SUCCESS
        phase="read" if m=="GET" else "update" if "/-rev/" in p else "initial"
        if phase==at and "npm-otp" not in h:
            return challenge(url)
        return service(url,m,p,h,b)
    case=account_case(f"login --auth-type=legacy --color=false {flag} {browser}")
    steps=[(b"Username: \x1b[11G",b"alice\r"),(b"Password: \x1b[11G",SECRET+b"\r")]
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps,
                         decode_requests=checked_dates(f"web-{i}"))
    compare_results(str(indexed),a,b)
    requests=a[4]
    polls=[idx for idx,r in enumerate(requests) if r[1]==POLL]
    codes=[h.get("npm-otp") for m,p,h,body in requests]
    if (ea or eb or a[0] or len(polls)!=1 or any(s in a[1]+a[2] for s in (SECRET,NEW.encode(),CODE.encode()))
            or codes!=[None]*(polls[0]+1)+[CODE]*3 or requests[polls[0]][2].get("authorization")
            or NEW.encode() not in a[3]["home/.npmrc"][2]):
        raise AssertionError((indexed,codes,a[:3]))


def extra(npm,binary,isolated_env):
    guards=[(flag,kind) for flag in FLAGS for kind in
            ("escape","credentials","redirect","invalid","reserved","alternate","fragment")]
    logins=[(at,flag,browser) for at in ("initial","read","update")
            for flag in FLAGS for browser in ("","--no-browser")]
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda row:guarded(npm,binary,isolated_env,row),guards))
        list(pool.map(lambda row:login_mfa(npm,binary,isolated_env,row),enumerate(logins)))
    rows=list(release_rows())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda row:release(npm,binary,isolated_env,row),enumerate(rows)))
    print(f"Web OTP: {len(logins)} login and {len(rows)} publish/unpublish sessions match. {len(guards)} independent refusals verified.")


def release_rows():
    for cmd in ("publish","stage publish","unpublish p --force","unpublish p@1.0.0"):
        for phase in (["write","read","tar"] if cmd=="unpublish p@1.0.0" else ["write"]):
            for flag in ("","--json","--silent"):
                for browser in ("","--no-browser"):
                    yield cmd,phase,flag,browser


def release(npm,binary,isolated_env,indexed):
    from check_publish_cli import route as publish,project
    from check_unpublish import route as unpublish
    i,(cmd,phase,flag,browser)=indexed
    endpoint=unpublish() if cmd.startswith("unpublish") else publish()
    def route(url,m,p,h,b):
        if p==POLL:
            return SUCCESS
        at="read" if m=="GET" else "tar" if ".tgz/" in p else "write"
        if at==phase and "pacote-pkg-id" not in h and "npm-otp" not in h:
            return challenge(url)
        return endpoint(url,m,p,h,b)
    case=account_case(f"{cmd} --color=false {flag} {browser}",project())
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,[],cache_log=f"web-release-{i}")
    compare_results(str(indexed),a,b)
    stage=cmd.startswith("stage")
    polling=[idx for idx,r in enumerate(a[4]) if r[1]==POLL]
    codes=[h["npm-otp"] for m,p,h,body in a[4] if "npm-otp" in h]
    if (ea or eb or a[0]!=int(stage) or len(polling)!=int(not stage) or bool(codes)==stage or
            any(x!=CODE for x in codes)):
        raise AssertionError((indexed,a[:3],codes,polling))
    if not stage:
        pos=polling[0]
        if (a[4][pos][0]!="GET" or a[4][pos][3] or "npm-otp" in a[4][pos][2] or
                (cmd.startswith("unpublish") and a[4][pos+1][0]!="GET")):
            raise AssertionError((indexed,"unexpected approval or restart path",a[4]))
