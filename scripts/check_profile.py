"""Profile get/set and password confirmation against the pinned CLI and local HTTP only."""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import tempfile

from account_terminal import account_case,paired,run
from check_cli import Case,worker_count
from check_login import prompt
from check_mfa import PROMPT,FIRST
from check_registry_cli import check_registry_cases,pair
from check_token import error_replies
from check_web_mfa import CODE,POLL,challenge,SUCCESS
from check_whoami import creds,BASIC,COMBINED,MIRROR,ini
from mock_registry import Registry,Reply,compare_results

URI="/-/npm/v1/user"
USER={"tfa":{"pending":False,"mode":"auth-and-writes"},"name":"foo",
      "email":"foo@example.invalid","email_verified":True,"created":"2015-02-26T01:26:37.384Z",
      "updated":"2020-08-12T16:19:35.326Z","cidr_whitelist":None,"fullname":"Foo Bar",
      "homepage":"https://example.invalid","github":"https://example.invalid/npm"}
FLAGS=("","--json","--parseable","--silent","--color=always","--json --parseable")
OLD=b"fixture-previous"
NEW=b"fixture-next"
FAIL=b"fixture-wrong"


def route(doc=USER,first=None,posted=None,otp=""):
    def answer(url,m,p,h,b):
        if p==POLL:
            return SUCCESS
        if m=="GET":
            return first or Reply(doc)
        if m!="POST":
            raise AssertionError((m,p))
        if otp and (not h.get("npm-otp") or otp=="repeat"):
            return challenge(url) if otp=="web" else FIRST
        if posted:
            return posted
        fields=json.loads(b)
        fields.pop("password",None)
        return Reply(fields)
    answer.source=doc
    return answer


def cases():
    # profile.js: one key prints its value even with --parseable, while
    # --json still returns the full profile.
    for flag in FLAGS:
        yield Case(f"profile get name {flag}",files=creds()),route()
    for target in ("","ls","what","GET","set","set password no","set username alice","set email",
                   "set name","set tfa auth-only","set _auth test","set password extra words","set password"):
        for flag in FLAGS:
            yield Case(f"profile {target} {flag}"),route()
    data=[USER,{},{"email":"e","email_verified":False},{"name":"a","tfa":{"pending":True,"mode":"auth-only"}},
          USER|{"email_verified":False,"cidr_whitelist":["10.0.0.0/8","192.0.2.0/24"],"company":"abc"},
          USER|{"tfa":None,"email_verified":None,"location":"Taipei","roles":["developer","member"]},
          {"tfa":{},"email":None,"meta":{"first":1},"extra":False,"company":[],"fullname":"名字"},
          {"tfa":{"mode":None},"email_verified":True,"homepage":"https://alice:pass@host.invalid",
           "nested":{"value":"npm_"+"a"*36},"cidr_whitelist":[]},
          {"constructor":"x","hasOwnProperty":2,"__proto__":"not inherited","0":"number","3":None},
          {"two-factor auth":"stale","name":None,"created":False,"cidr_whitelist":False,"0a":0},
          {"tfa":True,"name":"🦊","firstname":"John","2":"test","1":"two","cidr_whitelist":"abc"},
          {"tfa":{"pending":0,"mode":"auth-only"},"email_verified":1,"name":"abc","email":12}]
    for doc in data:
        for keys in ("","name email","email,github,fullname","tfa 'two-factor auth'","name, email_verified",
                     "missing name github other","' name, email,fullname,,'","' , ,  '","__proto__ toString constructor"):
            for flag in FLAGS:
                yield Case(f"profile get {keys} {flag}",files=creds()),route(doc)
    for old in (USER,{},{"homepage":None,"email":"","fullname":"Old","name":"foo","tfa":True,"other":3},
                {"github":"username","fullname":"用户","homepage":"","email":"old@example.invalid"}):
        for args in ("email john@example.invalid","fullname 'Example Name'","FullName New Display Name",
                     "fullname ''","email ''","'  GitHub ' abc","homepage https://example.invalid/profile",
                     "github name --otp=012345","EMAIL 'First Last'"):
            for flag in FLAGS:
                yield Case(f"profile set {args} {flag}",files=creds()),route(old)
    for raw in ("get","get name","set fullname first last","set email ''"):
        for opts in ("--offline","--json --prefer-offline","--scope=s","--registry={URL}other",
                     "--registry={URL}sub/","--otp=123456"):
            for auth in ("",BASIC,COMBINED):
                yield Case(f"profile {raw} {opts}",files=creds(auth,extra=MIRROR+ini(BASIC,"mirror/"))),route()
    for failure in error_replies()+[Reply(None),Reply({}),Reply([1,2]),Reply("hello"),Reply(False),
                       Reply(USER,headers={"npm-notice":"profile notice","cache-control":"no-store"})]:
        for flag in FLAGS:
            for cmd in ("get","set email next"):
                yield Case(f"profile {cmd} {flag}",files=creds()),route(first=failure)
            yield Case(f"profile set email next {flag}",files=creds()),route(posted=failure)
    for result in ({},{"email":None},{"email":True},{"email":12},{"email":""},{"email":"contact"},
                   {"email":[0,"data"]},{"email":{"foo":1}},{"email":"npm_"+"F"*36}):
        for flag in FLAGS:
            yield Case(f"profile set email existing {flag}",files=creds()),route(posted=Reply(result))


def sessions():
    for tty in (False,True):
        for flag in FLAGS:
            for kind in ("success","retry","missing","rejected","unauthorized","badreply","expired"):
                yield tty,"password",flag,kind
            if tty:
                for kind in ("old","new","again","otp","repeat","cancel","web","disabled"):
                    yield tty,"password",flag,kind
                for kind in ("otp","repeat","cancel","web","disabled"):
                    yield tty,"email",flag,kind


def steps(tty,kind):
    current=prompt(b"Current password: ",tty)
    new=prompt(b"New password: ",tty)
    again=prompt(b"Again: ",tty)
    if kind=="old":
        return [(current,b"\x03")]
    actions=[(current,OLD+b"\n")]
    if kind=="new":
        return actions+[(new,b"\x03")]
    if kind=="again":
        return actions+[(new,NEW+b"\n"),(again,b"\x03")]
    if kind=="retry":
        actions.extend([(new,NEW+b"\n"),(again,FAIL+b"\n")])
    actions.extend([(new,NEW+b"\n"),(again,NEW+b"\n")])
    return actions


def dialogue(npm,binary,isolated_env,item):
    tty,key,flag,kind=item
    command="password" if key=="password" else "email new@example.invalid"
    extra="--no-browser" if kind=="disabled" else ""
    case=account_case(f"profile set {command} --color=false {flag} {extra}",creds())
    get={"missing":Reply({},404),"unauthorized":FIRST}.get(kind)
    post={"badreply":Reply(None),"rejected":Reply({"error":"denied"},403),
          "expired":Reply({},401,{"www-authenticate":"Bearer"})}.get(kind)
    otp={"otp":"otp","repeat":"repeat","cancel":"otp","web":"web","disabled":"web"}.get(kind,"")
    handler=route(first=get,posted=post,otp=otp)
    actions=steps(tty,kind) if key=="password" else []
    if otp and otp!="web":
        actions.append((PROMPT,b"\x03" if kind=="cancel" else b"012 345\n"))
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,handler,actions,tty=tty,stdout_tty=tty)
    compare_results(str(item),a,b)
    if (ea or eb or any(secret in a[1]+a[2] for secret in (OLD,NEW,FAIL,CODE.encode())) or
            (a[0]==0)!=(kind in ("success","retry","otp","web","disabled"))):
        raise AssertionError((item,a[:3],ea,eb))
    methods=[m for m,p,h,b in a[4]]
    if kind in ("old","new","again"):
        expected=[]
    elif kind in ("missing","unauthorized"):
        expected=["GET"]
    else:
        expected=["GET","POST"]
        if otp and kind!="cancel":
            expected+=(["GET"] if otp=="web" else [])+["POST"]
    if expected!=methods:
        raise AssertionError((item,methods,expected))
    for m,p,h,b in a[4]:
        if m!="POST":
            continue
        obj=json.loads(b)
        if (set(obj)-{"email","fullname","github","password","homepage"} or
                (key=="password" and obj.get("password")!={"old":OLD.decode(),"new":NEW.decode()}) or
                (key=="email" and obj.get("email")!="new@example.invalid")):
            raise AssertionError((item,obj))
        if FAIL in b:
            raise AssertionError("submitted an unconfirmed password")


def check_profile(npm,binary,isolated_env):
    same=[]
    urls=0
    for case,cb in cases():
        if ("--json" in case.args and isinstance(cb.source,dict) and
                cb.source.get("homepage")=="https://alice:pass@host.invalid"):
            a,b=pair("profile",(f"url-{urls}",(case,cb)),npm,binary,isolated_env)
            if (a[0]!=0 or a[1].count(b"https://alice:pass@host.invalid")!=1 or
                    a[1].replace(b"alice:pass@",b"alice:***@")!=b[1] or a[2:]!=b[2:] or b[0]!=0):
                raise AssertionError((case,a,b))
            urls+=1
        else:
            same.append((case,cb))
    if urls!=18:
        raise AssertionError(urls)
    print(f"Profile: {urls} independent URL credential redactions verified.")
    check_registry_cases("profile",same,npm,binary,isolated_env)
    items=list(sessions())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda it:dialogue(npm,binary,isolated_env,it),items))
    print(f"Profile: {len(items)} password and OTP sessions match.")
    private_cases(npm,binary,isolated_env)


def private_cases(npm,binary,isolated_env):
    count=0
    for flag in FLAGS:
        for kind in ("read","cached","dry","write","redirect","password","echo","notice"):
            command={"read":"get","cached":"get","dry":"set email next --dry-run","write":"set email next",
                     "redirect":"set email next"}.get(kind,"set password")
            extra={"password":OLD.decode(),"token":"fixture-private",
                   "tfa":{"mode":"auth-only","pending":False,"secret":"secret-value"}}
            request={"password":{"old":OLD.decode(),"new":NEW.decode()}}
            response={"password":Reply(request),"echo":Reply({"error":"failure: "+OLD.decode()},403),
                      "notice":Reply({},headers={"npm-notice":NEW.decode()})}.get(kind)
            doc=USER|extra if kind in ("read","write") else USER
            first=Reply(USER,headers={"cache-control":"public,max-age=300"}) if kind=="cached" else None
            source=route(doc,first=first,posted=response)
            def handler(url,method,path,h,b):
                if kind=="redirect" and method=="POST" and path==URI:
                    return Reply({},307,{"location":url+"other"})
                return source(url,method,path,h,b)
            cmd=account_case(f"profile {command} --color=false {flag}",creds())
            actions=steps(False,"success") if command=="set password" else []
            (a,ea),(b,eb)=paired(npm,binary,isolated_env,cmd,handler,actions,tty=False,stdout_tty=False,
                                 cache_log=f"profile-{count}" if kind=="cached" else None)
            def fail():
                raise AssertionError((flag,kind,a[:3],b[:3],a[4],b[4]))
            if (ea or eb or a[0]!=int(kind=="echo") or b[0]!=int(kind in ("echo","redirect")) or
                    any(s in b[1]+b[2] for s in (OLD,NEW,b"fixture-private",b"secret-value"))):
                fail()
            if kind=="cached":
                cache={k:v for k,v in a[3].items() if k.startswith("cache/_cacache")}
                if (not cache or set(cache)&b[3].keys() or b[3]|cache!=a[3] or a[:3]!=b[:3] or a[4]!=b[4] or
                        not any(v[0]=="file" and b"foo@example.invalid" in v[2] for v in cache.values())):
                    fail()
            elif a[3]!=b[3]:
                fail()
            if kind=="read":
                if a[4]!=b[4] or OLD not in a[1] or b"fixture-private" not in a[1]:
                    fail()
                if "--json" in flag and (b"secret-value" not in a[1] or json.loads(b[1])["tfa"]!={"mode":"auth-only","pending":False}):
                    fail()
            elif kind=="write":
                if a[:3]!=b[:3] or len(a[4])!=2 or a[4][0]!=b[4][0] or len(b[4])!=2:
                    fail()
                am,ap,ah,ab=a[4][1]
                bm,bp,bh,bb=b[4][1]
                other=b'"password":"'+OLD+b'",'
                if ((am,ap)!=(bm,bp) or ab.count(other)!=1 or ab.replace(other,b"")!=bb or
                        ah|{"content-length":str(len(bb))}!=bh or ah["content-length"]!=str(len(ab))):
                    fail()
            elif kind=="dry":
                if ([m for m,*_ in a[4]]!=["GET","POST"] or b[4] or b[1] or
                        (flag!="--silent" and b"Dry run" not in b[2])):
                    fail()
            elif kind=="redirect":
                if len(a[4])!=3 or a[4][-1][:2]!=("POST","/other") or b[4]!=a[4][:2]:
                    fail()
            elif kind in ("password","echo","notice"):
                if a[4]!=b[4] or json.loads(a[4][-1][3])["password"]!=request["password"]:
                    fail()
                if kind=="password" and "--parseable" not in flag and OLD not in a[1]:
                    fail()
                if kind=="echo" and flag!="--silent" and OLD not in a[2]:
                    fail()
                if kind=="notice" and flag!="--silent" and NEW not in a[2]:
                    fail()
            count+=1
    print(f"Profile: {count} cache, redirect, preview, password and data isolation scenarios checked.")
