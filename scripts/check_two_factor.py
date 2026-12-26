"""profile enable-2fa/disable-2fa, from test/lib/commands/profile.js.
Every identity, QR and recovery code is generated for the local test registry.
"""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shlex
import tempfile

from account_terminal import account_case,paired,run
from check_cli import Case,worker_count
from check_login import prompt
from check_mfa import PROMPT,FIRST
from check_registry_cli import check_registry_cases
from check_token import error_replies
from check_web_mfa import CODE,POLL,challenge,SUCCESS
from check_whoami import TOKEN,BASIC,COMBINED,MIRROR,creds,ini
from mock_registry import Registry,Reply,compare_results
from reference import reference_command

PASSWORD=b"fixture-password"
OTP=b"424242"
NEW="fixture-issued-token"
REGISTER=b"And an OTP code from your authenticator: "
QR="otpauth://totp/vnpm%3Afixture?secret=FIXTURE&issuer=vnpm"
CODES=["r-0000","r-1111","r-2222"]
FLAGS=("","--json","--parseable","--silent","--color=always","--json --parseable")
ENABLED={"tfa":{"mode":"auth-and-writes"}}
PENDING={"tfa":{"mode":"auth-and-writes","pending":True}}
ENABLE=["enable-2fa","enable-tfa","enable2fa","enabletfa"]
DISABLE=["disable-2fa","disable-tfa","disable2fa","disabletfa"]


def route(doc=ENABLED,*,login=None,reset=None,setting=None,recovery=None,otp="",first=None):
    def reply(url,m,p,h,b):
        if p==POLL:
            return SUCCESS
        if m=="GET":
            return first or Reply(doc)
        if m!="POST":
            raise AssertionError((m,p))
        if p.endswith("/tokens"):
            return login or Reply({"token":NEW})
        tfa=json.loads(b)["tfa"]
        if isinstance(tfa,list):
            return recovery or Reply({"tfa":CODES})
        if reset and tfa.get("mode")=="disable":
            return reset
        if otp and (not h.get("npm-otp") or otp=="repeat"):
            return challenge(url) if otp=="web" else FIRST
        return setting or Reply({"tfa":{"mode":tfa["mode"]}})
    return reply


def cases():
    for option in ENABLE:
        for arg in ("","auth-only","auth-and-writes","bad","bad bad","enable","''","AUTH-only"):
            for flag in FLAGS:
                value="auth-only" if arg=="auth-only" else "auth-and-writes"
                yield Case(f"profile {option} {arg} {flag}"),route({"tfa":{"mode":value}})
    for option in DISABLE:
        for flag in FLAGS:
            for doc in (None,{},PENDING,{"tfa":False},{"tfa":None},{"tfa":0},{"tfa":""}):
                yield Case(f"profile {option} ignored arguments {flag}",files=creds()),route(doc)
    for flag in FLAGS:
        for cmd in ("enable-2fa","enable-2fa auth-only","disable-2fa","disable2fa other"):
            for reply in error_replies():
                yield Case(f"profile {cmd} {flag}",files=creds()),route(first=reply)
        for doc in (None,{},PENDING,{"tfa":{"mode":"auth-only"}},{"tfa":None}):
            yield Case(f"profile enable2fa {flag}"),route(doc)
        for args in ("enable2fa","disabletfa","enable-tfa auth-only"):
            for extra in ("--offline","--prefer-offline","--scope=s","--otp=123456"):
                yield Case(f"profile {args} {flag} {extra}",files=creds()),route()
    for auth in (BASIC,COMBINED):
        for flag in ("","--silent","--color=always","--scope=s"):
            for reply in error_replies()+[Reply(None),Reply({}),Reply({"token":""}),Reply({"token":NEW})]:
                yield Case(f"profile enable-2fa auth-only {flag}",files=creds(auth)),route(login=reply)


def sessions():
    for tty in (True,False):
        # profile.js: null enrollment response and a preconfigured code on removal.
        yield tty,"enable-2fa auth-only","",TOKEN,"null"
        yield tty,"disable-2fa","--otp=123456",TOKEN,"disable"
        for flag in FLAGS:
            for cmd in DISABLE:
                for auth in (TOKEN,BASIC):
                    yield tty,cmd,flag,auth,"disable"
            if tty:
                for kind in ("cancel","otp","denied","web","repeat","disabled","disabled-otp","bad"):
                    yield tty,"disable-2fa",flag,TOKEN,kind
        for flag in ("","--silent","--color=always","--otp=123456","--scope=s","--registry={URL}sub/"):
            for cmd in ENABLE:
                for kind in ("change","qr","reset"):
                    yield tty,cmd,flag,TOKEN,kind
            for auth in (BASIC,COMBINED):
                for kind in ("change","qr","reset","denied"):
                    yield tty,"enable-2fa auth-only",flag,auth,kind
        for flag in ("","--silent","--color=always"):
            for kind in ("short","percent","mixed","length","missing","null","bad","unknown","denied",
                         "reset-fail","reset-otp","final-otp","final-denied","final-null","empty"):
                yield tty,"enable2fa",flag,TOKEN,kind
            if tty:
                for kind in ("cancel","otp","denied","web","repeat","disabled","disabled-otp","cancel-otp","auth-otp",
                             "cancel-final","retry-final","recovery"):
                    yield tty,"enable-2fa auth-only",flag,TOKEN,kind
                    yield tty,"enable-2fa auth-only",flag,BASIC,kind


def dialogue(npm,binary,isolated_env,item):
    tty,cmd,flag,auth,kind=item
    removing=cmd.startswith("disable")
    path="sub/" if "sub/" in flag else ""
    extra="--no-browser" if kind in ("disabled","disabled-otp") else ""
    argv=f"profile {cmd} --color=false {flag} {extra}"
    case=account_case(argv,creds(auth,path,extra=MIRROR))
    doc=ENABLED if removing else PENDING if kind.startswith("reset") else {}
    otp={"otp":"otp","auth-otp":"otp","disabled":"web","disabled-otp":"otp","web":"web","repeat":"repeat","cancel-otp":"otp"}.get(kind,"")
    reset={"reset":Reply({}),"reset-fail":Reply({},403),"reset-otp":FIRST}.get(kind)
    recovery={"final-otp":FIRST,"final-denied":Reply({},403),"final-null":Reply(None)}.get(kind)
    uri={"short":"otpauth://foo?secret=1234","percent":"otpauth://totp/user?s%65cret=a%2Bb%3D",
         "mixed":"otpauth://totp/abc?other=x&secret=key%3D%3D#note",
         "length":QR+"&label="+"A"*350}.get(kind,QR)
    scan=kind in ("qr","reset","short","percent","mixed","length","final-otp","final-null",
                  "final-denied","cancel-final","auth-otp","retry-final","recovery")
    setting={"missing":Reply({}),"null":Reply({"tfa":None}),"bad":Reply(None),"unknown":Reply({"tfa":{}}),
             "denied":Reply({"error":"unauthorized"},403),"empty":Reply({"tfa":""})}.get(kind)
    if scan:
        setting=Reply({"tfa":uri})
    handler=route(doc,reset=reset,setting=setting,recovery=recovery,otp=otp)
    steps=[(prompt(b"npm password: ",tty),b"\x03" if kind=="cancel" else PASSWORD+b"\n")]
    if otp and otp!="web":
        steps.append((PROMPT,b"\x03" if kind=="cancel-otp" else b"123 456\n"))
    if scan:
        if kind=="retry-final":
            steps.append((prompt(REGISTER,tty),b"abc\n"))
        msg=REGISTER+(b"(abc) " if kind=="retry-final" else b"")
        value={"recovery":b"aB"*32+b"\n","cancel-final":b"\x03"}.get(kind,b"42 42 42\n")
        steps.append((prompt(msg,tty),value))
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,handler,steps,tty=tty,stdout_tty=tty)
    if kind=="final-null":
        newline=b"\r\n" if tty else b"\n"
        premature=(b"2FA successfully enabled. Below are your recovery codes, please print these out."+newline+
                   b"You will need these to recover access to your account if you lose your authentication device."+newline)
        if a[0]!=1 or b[0]!=1 or a[1]!=b[1]+premature or a[2:]!=b[2:] or b"successfully enabled" in b[1]:
            raise AssertionError(item)
    else:
        compare_results(str(item),a,b)
    ok=kind in ("change","disable","qr","reset","short","percent","mixed","length","otp","web",
                "disabled","disabled-otp","auth-otp","retry-final","recovery") or (kind=="bad" and removing)
    if ((a[0]==0)!=ok or ea or eb or any(secret in a[1]+a[2] for secret in
            (PASSWORD,NEW.encode(),CODE.encode()))):
        raise AssertionError((item,a[:3],ea,eb))
    if ok and scan and (b"2FA successfully enabled" not in a[1] or
                       any(a[1].count(v.encode())!=1 for v in CODES)):
        raise AssertionError(item)
    if not ok and (b"successfully enabled" in b[1] or
                   (kind!="final-null" and b"successfully enabled" in a[1])):
        raise AssertionError(item)
    if auth!=TOKEN and not removing:
        record=a[3]["home/.npmrc"]
        if record[1]!=0o600 or NEW.encode() not in record[2] or b"_password" in record[2]:
            raise AssertionError((item,record))
    sequence=[]
    for method,p,h,body in a[4]:
        if p==POLL:
            sequence.append("poll")
            continue
        if (h.get("authorization","").startswith("Basic ")!=(auth!=TOKEN) or
            not p.startswith("/"+path+"-/npm/v1/")):
            raise AssertionError((item,method,p,h))
        if method=="GET":
            sequence.append("get")
            continue
        data=json.loads(body)
        if p.endswith("/tokens"):
            sequence.append("token")
            if data!={"password":"fixture" if auth==BASIC else "two:fields","readonly":False,"cidr_whitelist":[]}:
                raise AssertionError(data)
        elif isinstance(data["tfa"],list):
            sequence.append("final")
            code="aB"*32 if kind=="recovery" else OTP.decode()
            if data!={"tfa":[code]} or h.get("npm-otp")!=("123456" if flag=="--otp=123456" else None):
                raise AssertionError((item,data,h))
        else:
            mode=data["tfa"]["mode"]
            if data!={"tfa":{"password":PASSWORD.decode(),"mode":mode}}:
                raise AssertionError((item,data))
            sequence.append(mode)
    intent="disable" if removing else "auth-only" if "auth-only" in cmd else "auth-and-writes"
    order=["get"]+(["token"] if auth!=TOKEN and not removing else [])
    if kind.startswith("reset"):
        order+=["disable"]
    if kind not in ("cancel","reset-fail","reset-otp"):
        order+=[intent]
        if otp and kind!="cancel-otp":
            order+=(["poll"] if otp=="web" else [])+[intent]
        if scan and kind!="cancel-final":
            order+=["final"]
    if sequence!=order:
        raise AssertionError((item,sequence,order))
    if kind=="null" and cmd=="enable-2fa auth-only":
        if b"Unknown error enabling two-factor authentication. Expected otpauth URL, got: null" not in a[2]:
            raise AssertionError((item,a[:3]))
    if removing and flag=="--otp=123456":
        if (b"Two factor authentication disabled." not in a[1] or b"Enter OTP" in a[1]+a[2]
                or a[4][-1][2].get("npm-otp")!="123456"):
            raise AssertionError((item,a[:3]))


def pending_invalid(npm,binary,isolated_env):
    # profile.js: a pending setup is cleared before receiving the invalid
    # protocol. The CLI error must identify the problem and vnpm hides the URL.
    case=account_case("profile enable-2fa auth-only --color=false --otp=123456",creds(TOKEN))
    uri="http://host.invalid/fixture?secret=FIXTURE"
    handler=route(PENDING,reset=Reply({}),setting=Reply({"tfa":uri}))
    steps=[(b"npm password: ",PASSWORD+b"\n")]
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,handler,steps,tty=False,stdout_tty=False)
    prefix=(b"npm notice profile Enabling two factor authentication for auth-only\n"
            b"npm error Unknown error enabling two-factor authentication. Expected otpauth URL, got: ")
    suffix=b"\nnpm error Log files were not written due to the config logs-max=0\n"
    expected=[("GET","/-/npm/v1/user",None)]+[
        ("POST","/-/npm/v1/user",{"tfa":{"password":PASSWORD.decode(),"mode":mode}})
        for mode in ("disable","auth-only")]
    if (ea or eb or a[:2]!=(1,b"npm password: \n") or a[:2]!=b[:2] or a[3:]!=b[3:]
            or a[2]!=prefix+b"'"+uri.encode()+b"'"+suffix or b[2]!=prefix+b"***"+suffix
            or any(h.get("npm-otp")!="123456" for m,p,h,d in a[4])
            or [(m,p,json.loads(d) if d else None) for m,p,h,d in a[4]]!=expected):
        raise AssertionError("pending profile setup, invalid protocol or private diagnostic")


def check_two_factor(npm,binary,isolated_env):
    check_registry_cases("two_factor",list(cases()),npm,binary,isolated_env)
    pending_invalid(npm,binary,isolated_env)
    items=list(sessions())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda it:dialogue(npm,binary,isolated_env,it),items))
    rejected=sum(it[-1]=="final-null" for it in items)
    print(f"Two-factor: {len(items)-rejected} password, migration, reset, QR and confirmation sessions match.")
    print(f"Two-factor: {rejected} premature success diagnostics verified separately.")
    safeguards(npm,binary,isolated_env)


def guard_items():
    for flag in ("","--silent","--color=always"):
        for kind in ("enable-dry","disable-dry","project","project-migrate","changed-key","ambiguous","injected",
                     "invalid","scheme","userinfo","empty","duplicate","missing","nonascii","control","conflict",
                     "absent","codes","types","mirror","echo","retry","redirect","mismatched"):
            yield flag,kind


def check_guard(npm,binary,isolated_env,item):
    flag,kind=item
    mode="disable-2fa" if kind=="disable-dry" else "enable-2fa auth-only"
    early=("project","project-migrate","changed-key","ambiguous","injected","enable-dry","disable-dry")
    dry=kind.endswith("-dry")
    basic=kind in ("enable-dry","project-migrate","changed-key","ambiguous","injected")
    extra="--dry-run" if dry else ""
    files=creds(BASIC if basic else TOKEN)
    if kind in ("project","project-migrate"):
        files=creds(BASIC if basic else TOKEN,source="project/.npmrc")
    elif kind=="changed-key":
        files=creds(BASIC,extra=ini(TOKEN,"-/npm/v1/tokens"))
    elif kind=="ambiguous":
        files=creds(BASIC+" "+COMBINED)
    cmd=account_case(f"profile {mode} --color=false {flag} {extra}",files)
    malformed={"scheme":"http://host.invalid/fixture?secret=FIXTURE",
               "userinfo":"otpauth://user:pass@totp/fixture?secret=FIXTURE",
               "empty":"otpauth://totp/fixture?secret=","duplicate":QR+"&secret=SECOND",
               "missing":"otpauth://totp/fixture?issuer=fixture","nonascii":QR+"&note=中文",
               "control":"otpauth://totp/fixture?secret=foo%0Abad",
               "conflict":"otpauth://totp/fixture?secret="+PASSWORD.decode()}
    final={"absent":{},"codes":{"tfa":[]},"types":{"tfa":[True,"demo"]},
           "mirror":{"tfa":[PASSWORD.decode(),"reflected"]}}
    scan=kind in final or kind in ("retry","echo")
    setting={"invalid":Reply({"tfa":{"secret":"not-for-diagnostics"}}),
             "mismatched":Reply({"tfa":{"mode":"auth-and-writes"}})}.get(kind)
    if scan or kind in malformed:
        setting=Reply({"tfa":malformed.get(kind,QR)})
    login=Reply({"token":"${PROFILE_FIXTURE}"}) if kind=="injected" else None
    recovery=Reply(final[kind]) if kind in final else None
    if kind in ("retry","echo"):
        reflected=OTP.decode() if kind=="retry" else PASSWORD.decode()
        recovery=Reply({"error":"denied "+reflected},403)
    original=route(login=login,setting=setting,recovery=recovery)

    def respond(url,m,p,h,b):
        if kind=="redirect" and m=="POST" and p!="/other":
            return Reply({},307,{"location":url+"other"})
        return original(url,m,p,h,b)

    results=[]
    with Registry(respond) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        for i,program in enumerate([reference_command(npm,shlex.split(cmd.args)),[binary]]):
            steps=[] if i and kind in early else [(b"npm password: ",PASSWORD+b"\n")]
            if scan or (i==0 and kind in malformed and kind!="scheme"):
                steps.append((REGISTER,OTP+b"\n"))
            a,e=run(program,cmd,Path(tmp)/str(i),isolated_env,server,steps,tty=False,stdout_tty=False,
                    check_restore=bool(i))
            if e:
                raise AssertionError((item,e))
            results.append(a)
    a,b=results
    def fail():
        raise AssertionError((item,a[0],b[0],a[1][-100:],a[2][:165],b[1][-100:],b[2][:165],
                              a[3].get("home/.npmrc"),b[3].get("home/.npmrc"),
                              [(m,p) for m,p,h,body in a[4]],[(m,p) for m,p,h,body in b[4]]))
    if (b[0]!=int(not dry) or a[0]!=int(kind in ("scheme","invalid","absent","echo","retry")) or
            any(v in b[1]+b[2] for v in (PASSWORD,NEW.encode(),b"not-for-diagnostics",OTP,b"successfully enabled")) or
            b[4]!=a[4][:len(b[4])]):
        fail()
    rc="home/.npmrc"
    if kind in early:
        expected={"changed-key":1,"ambiguous":1,"injected":2}.get(kind,0)
        if (len(b[4])!=expected or len(a[4])!=(3 if basic else 2) or b[1] or
            (flag!="--silent" and (b"Dry run" if dry else b"EAUTHCONFIG") not in b[2])):
            fail()
        if basic:
            issued=b"${PROFILE_FIXTURE}" if kind=="injected" else NEW.encode()
            if issued not in a[3][rc][2] or issued in b[3].get(rc,(None,None,b""))[2]:
                fail()
        if {k:v for k,v in a[3].items() if k!=rc}!={k:v for k,v in b[3].items() if k!=rc}:
            fail()
        return
    if b[3]!=a[3] or len(b[4])!=(3 if scan else 2):
        fail()
    if kind in malformed or kind in ("invalid","mismatched"):
        if b"Scan into" in b[1] or b"FIXTURE" in b[2]:
            fail()
        if kind in ("scheme","invalid"):
            if flag!="--silent" and (b"FIXTURE" if kind=="scheme" else b"not-for-diagnostics") not in a[2]:
                fail()
        elif kind=="mismatched":
            if b"mode changed" not in a[1]:
                fail()
        elif len(a[4])!=3 or b"successfully enabled" not in a[1]:
            fail()
    if kind=="redirect" and (len(a[4])!=3 or a[4][2][1]!="/other" or a[4][2][3]!=a[4][1][3]):
        fail()
    if kind in final and (b"successfully enabled" not in a[1] or a[4]!=b[4] or
                          (flag!="--silent" and b"E2FARECOVERY" not in b[2])):
        fail()
    if kind in ("retry","echo") and (a[4]!=b[4] or (flag!="--silent" and reflected.encode() not in a[2])):
        fail()


def safeguards(npm,binary,isolated_env):
    items=list(guard_items())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda x:check_guard(npm,binary,isolated_env,x),items))
    print(f"Two-factor: {len(items)} independent enrollment, credential and recovery safeguards checked.")
