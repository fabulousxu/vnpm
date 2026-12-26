"""test/lib/commands/token.js. Synthetic token identities and loopback requests only."""
from concurrent.futures import ThreadPoolExecutor
import json

from account_terminal import account_case,paired
from check_account_cycle import cycle,rotate
from check_cli import Case,worker_count
from check_mfa import FIRST,PROMPT
from check_web_mfa import challenge,CODE,POLL,SUCCESS
from check_registry_cli import check_registry_cases,pair
from check_whoami import creds,BASIC,COMBINED,MIRROR,ini
from mock_registry import Reply,compare_results

URI="/-/npm/v1/tokens"
STAMP="2026-12-20T12:34:56.700Z"
UUID="01893720-6e1a-4a89-9a12-abcdef012345"
FRESH="npm_"+"A"*36
TOKENS=[
    {"key":"abcd1234abcd1234","token":"efgh5678efgh5678","name":"abcd001","cidr_whitelist":None,
     "readonly":False,"created":STAMP,"updated":STAMP},
    {"key":"abcd1256","token":"hgfe8765","name":"abcd002","cidr_whitelist":["192.168.1.1/32"],
     "readonly":True,"created":STAMP,"updated":STAMP},
    {"key":"a","token":"X","name":"one","created":None},
    {"key":"9876543210","token":"synth","name":"多字节","cidr_whitelist":[]},
    {"key":UUID,"token":FRESH,"name":"private","cidr_whitelist":["1.2.3.4/8","0.0.0.0/0"]}]
FLAGS=("","--parseable","--json","--silent","--color=always","--json --parseable")
CREDENTIALS=creds(extra=MIRROR+ini(BASIC,"mirror/"))
CREATED={"token":FRESH,"key":"removed-key","name":"fixture","updated":"redacted",
         "readonly":False,"cidr_whitelist":["127.0.0.1/32"],"expires":"2027-01-01"}
PASSWORD="fixture-token-password"


def route(rows=TOKENS,links=None,listing=None,delete=None,post=None,otp=""):
    def answer(url,method,path,headers,body):
        if path==POLL:
            return SUCCESS
        if method=="GET":
            if listing:
                return listing
            num=int(path.split("?page=")[1]) if "?page=" in path else 0
            group=rows[num:num+1] if links else rows
            more=None
            if links and num+1<len(rows):
                prefix=path.split(URI)[0]
                cursor=f"{URI}?page={num+1}"
                more={"full":url.rstrip("/")+prefix+cursor,
                      "root":cursor,"relative":cursor.lstrip("/")}[links]
            return Reply({"objects":group,"urls":{"next":more}})
        if otp and (not headers.get("npm-otp") or otp=="repeat"):
            return challenge(url) if otp=="web" else FIRST
        if method=="DELETE":
            return delete or Reply({})
        if method=="POST":
            return post or Reply(CREATED)
        raise AssertionError((method,path))
    answer.cache_notice=bool(listing and "npm-notice" in listing.headers
                             and "cache-control" not in listing.headers)
    return answer


def error_replies():
    return [Reply(b"bad json"),Reply({},404),Reply({"error":"unsupported"},403),
            Reply({},401,{"www-authenticate":"OTP"}),Reply({},401,{"www-authenticate":"Bearer"}),
            Reply({},401,{"www-authenticate":"Basic"}),Reply({},409),Reply({},500),Reply(b"",204)]


def listing_cases():
    for sub in ("","ls","list","ls abc","list extra words","rm","delete","revoke","unknown"):
        for flag in FLAGS:
            yield Case(f"token {sub} {flag}",files=creds()),route()
    for sub in ("rm abcd123","delete abcd125","revoke abcd1234 abcd1256","remove 98 01",
                "rm efgh5678efgh5678","rm hgfe8765","rm abcd1234abcd1234","rm abcd12",
                "rm abcd","remove missing","rm 98 missing","rm 98 abcd12","rm 98 98",
                "rm 01","revoke "+FRESH,"rm synthsuffix","rm 987654 --otp=123456"):
        for flag in FLAGS:
            yield Case(f"token {sub} {flag}",files=creds()),route()
    for links in ("full","root","relative"):
        for cmd in ("list","revoke abcd123 abcd125","delete abcd1","rm X"):
            for target in ("","--registry={URL}mirror/","--scope=s"):
                for flag in FLAGS:
                    yield Case(f"token {cmd} {target} {flag}",files=CREDENTIALS),route(links=links)
    for files in ({},creds(BASIC),creds(COMBINED),CREDENTIALS):
        for flag in ("--offline","--offline --json","--prefer-offline","--otp=123456",
                     "--scope=s","--registry={URL}mirror","--registry={URL}mirror/ --json",
                     "--scope=s --registry={URL}different/"):
            for cmd in ("list","rm 987"):
                yield Case(f"token {cmd} {flag}",files=files),route()
    for data in [[],TOKENS[:2],TOKENS+TOKENS,[{"key":"sixsix"}],[{"key":"abcd12"},{"key":"abcd1234"}],
                 [{"key":"digit0123","id":"old","created":234,"token":"tp","readonly":"no"}],
                 [{"key":"a","name":None,"token":None}],[{"key":None}],[None],[{}],[{"key":2}],[False],
                 [{"key":"duplication"},{"key":"duplication"}],[{"key":"k","cidr_whitelist":"invalid"}],
                 [{"key":"longer-than-six"},{}],[{"key":"longer-than-six"},{"key":123}]]:
        for flag in FLAGS:
            for cmd in ("list","rm missing"):
                yield Case(f"token {cmd} {flag}",files=creds()),route(data)
    for response in error_replies()+[Reply({}),Reply(None),Reply({"objects":[]}),Reply({"objects":[],"urls":None}),
                      Reply({"objects":{},"urls":{}}),Reply({"urls":{}}),
                      Reply({"objects":[],"urls":{}},200,{"npm-notice":"token notice"})]:
        for flag in FLAGS:
            for cmd in ("list","revoke 98"):
                yield Case(f"token {cmd} {flag}",files=creds()),route(listing=response)
            yield Case(f"token revoke 98 abcd123 {flag}",files=creds()),route(delete=response)


def creation_cases():
    pwd="--password="+PASSWORD
    # token.js: display a read-only response with and without the matching flag.
    for flag in ("","--read-only"):
        case=Case(f"token create {pwd} --name=example {flag}",files=creds())
        yield case,route(post=Reply({"token":"fixture-issued","access":"read-only"}))
    options=("--name=example --orgs=@fixture --packages=@fixture/pkg --scopes=@fixture "
             "--orgs-permission=read-write --packages-and-scopes-permission=read-only --packages-all "
             "--token-description='test token' --cidr=10.0.0.0/8 --cidr=192.168.1.0/24 "
             "--expires=1000 --bypass-2fa")
    result={"token":"fixture-issued","cidr_whitelist":["10.0.0.0/8","192.168.1.0/24"],"expires":STAMP}
    yield Case(f"token create {pwd} {options}",files=creds()),route(post=Reply(result))
    for opt in ("","--name=test","--read-only","--name=''","--bypass-2fa","--packages-all --bypass-2fa",
                "--expires=0","--expires=15","--expires=21.125","--expires=0.5","--expires=-1",
                "--name='示例' --token-description='two words' --scopes=s --orgs=myteam",
                "--scopes=one --scopes=@two --packages=abc --packages=@scope/test --orgs=myorg --orgs=another",
                "--scopes= --packages='' --orgs=''","--otp=012345","--registry={URL}nested/",
                "--scope=s","--registry={URL}mirror/ --scope=s","extra ignored"):
        for flag in FLAGS:
            yield Case(f"token create {pwd} {opt} {flag}",files=CREDENTIALS),route()
    for perm in ("no-access","read-only","read-write","read-write-stage-only"):
        for orgs in ("no-access","read-only","read-write"):
            for bypass in ("","--bypass-2fa"):
                opt=(f"--packages-and-scopes-permission={perm} --orgs-permission={orgs} --name=workflow "
                     f"--packages=one --packages=@scope/a --scopes=@scope --orgs=myteam --expires=28 "
                     f"--cidr=10.0.0.0/8 --cidr=127.0.0.1/32 {bypass}")
                for flag in FLAGS:
                    yield Case(f"token create {pwd} {opt} {flag}",files=creds()),route()
    for opt in ("--cidr=1.2.3.4/0","--cidr=1.2.3.4/32","--cidr=1.2.3.4/00","--cidr=255.255.255.255/32",
                "--cidr=0.0.0.0/0","--cidr=::/128","--cidr=2001:db8::/64","--cidr=2001::1%en1/64","--cidr=::/129",
                "--cidr=::ffff:1.2.3.4/32","--cidr=255.2.3.4/33","--cidr=1.2.3.4","--cidr=1.2.3.256/32",
                "--cidr=01.2.3.4/0","--cidr=apple/cider","--cidr=","--cidr='127.0.0.0/8,  1.2.3.4/25'",
                "--cidr='127.0.0.0/8,1.2.3.4/25' --cidr=1.2.3.4/16","--cidr=1.2.3.4/32,",
                "--cidr='1.2.3.4/32 ,0.0.0.0/0'","--cidr=::1/128 --packages-and-scopes-permission=read-write"):
        for flag in FLAGS:
            yield Case(f"token create {pwd} {opt} {flag}",files=creds()),route()
    for response in error_replies()+[Reply(None),Reply({}),Reply([1,2]),Reply("hello"),
                    Reply({"token":"short","cidr_whitelist":"bad"}),Reply({"token":"short","cidr_whitelist":[]}),
                    Reply({"token":"n3wt0k3n","key":"secret","extra":{"x":True},"updated":"time"}),
                    Reply({"token":"short","expires":0,"cidr_whitelist":None}),
                    Reply(CREATED,headers={"npm-notice":"token response"})]:
        for flag in FLAGS:
            yield Case(f"token create {pwd} {flag}",files=creds()),route(post=response)
    for opt in ("--expires=bad","--packages-and-scopes-permission=bad","--orgs-permission=bad",
                "--expires=1e-3","--expires=07","--read-only=false","--name=admin --no-bypass-2fa"):
        for flag in FLAGS:
            yield Case(f"token create {pwd} {opt} {flag}"),route()
    for extra in ("name=user\ntoken-description=token description\n","packages[]=a\npackages[]=b\n",
                  "packages-all=true\nbypass-2fa=true\n","orgs[]=org\nscopes[]=scoped\n",
                  "expires=14\ncidr=127.0.0.1/32, 10.0.0.0/24\n","password="+PASSWORD+"\n"):
        for flag in FLAGS:
            yield Case(f"token create {pwd} {flag}",files=creds(extra=extra)),route()
    for flag in FLAGS:
        for opt in ("","--cidr=not-ipv4","--password=","--packages-and-scopes-permission=read-write"):
            yield Case(f"token create {opt} {flag}",files=creds()),route()


def token_data(npm,env,binary):
    from check_data import check_values
    import random
    rng=random.Random(75)
    groups=[[],["key"],["","key"],["abcdef","abcdefg","abcdefgh"],["dup","dup","duplicate"],
            ["abcd1234abcd1234","abcd1256"],["abcdef1234","abcdef1234","abcdef12345"]]
    for i in range(432):
        stem="".join(rng.choices("abcde",k=i%14))
        groups.append([stem+"".join(rng.choices("abcde",k=rng.randrange(13))) for _ in range(2+i%19)])
    check_values(npm,env,binary,"tokenIds",[json.dumps(group) for group in groups],"""
const Token = require('./lib/commands/token.js')
console.log(JSON.stringify(inputs.map(input => {
  const rows = JSON.parse(input).map(key => ({key}))
  Token.prototype.generateTokenIds(rows, 6)
  return rows.map(row => row.id)
})))""",deny_tcp=True)
    addresses=["","0.0.0.0","127.0.0.1","0.0.1.01","1.2.3.4.5","1.000.3.4","1.2.3","-1.0.0.0",
               "255.255.255.255","256.0.0.0","1.2.3.255","1.2.3.256","1.1.1.1 "," 10.0.0.1","1.1.0.1/2",
               "::","::1","::ffff:192.0.2.1","::1%en8","::ffff%0","::1%a-b","fe80::ff%eth0","fe80::0%eth5",
               "2::1","a:b:c:d:e:f:10:2","1:2:3:4:5:6:1.2.3.4","1:2:3:4:5:6::1.2.3.4",
               "f::ffff:1.2.3.4","1:2:3:4:5:6:7::","::1:2:3:4:5:6:7:8","1:2::3:4::5","1:::2",
               "aBaA:bBaa::aB","fffff::",":::",":::1","::0:",":::ffff:255.255.255.255"]
    for n in range(0,260):
        addresses.append(f"0.1.{n}.1")
    addresses.extend(":".join(["a"]*i)+"::"+":".join(["b"]*j) for i in range(9) for j in range(9))
    widths=("","-1","0","00","1","03","9","15","30","31","32","33","64","99","100","119","120","127","128","129","256")
    values=[addr+"/"+bits for addr in addresses for bits in widths]+addresses
    check_values(npm,env,binary,"cidr",values,"""
import('is-cidr').then(({default: parse}) => console.log(JSON.stringify(inputs.map(s => parse(s)))))
""",deny_tcp=True)


def check_listing(npm,binary,isolated_env):
    same=[]
    private=0
    for c,cb in listing_cases():
        if not cb.cache_notice:
            same.append((c,cb))
            continue
        a,b=pair("token",(f"private-{private}",(c,cb)),npm,binary,isolated_env)
        notice=(b"" if "--silent" in c.args else
                b"\x1b[1mnpm\x1b[22m \x1b[96mnotice\x1b[39m token notice\n" if "--color" in c.args else
                b"npm notice token notice\n")
        cached={k:v for k,v in a[3].items() if k.startswith("cache/_cacache")}
        if (a[0]!=int("revoke" in c.args) or len(a[4])!=1 or a[4][0][:2]!=("GET",URI) or
                not cached or set(cached)&b[3].keys() or b[3]|cached!=a[3] or
                not any(f[0]=="file" and b'"objects":[]' in f[2] for f in cached.values())):
            raise AssertionError((c,a,b))
        compare_results("private listing "+str(c.args),(a[0],a[1],notice+a[2],b[3],a[4]),b)
        private+=1
    if private!=12:
        raise AssertionError(private)
    print(f"Token lists: {private} independent private cache and notice differences verified.")
    check_registry_cases("token",same,npm,binary,isolated_env)


def dialogs():
    for flag in FLAGS:
        for cmd in ("create","create --packages-and-scopes-permission=read-write",
                    "rm 987","revoke abcd123 abcd125"):
            for mode in ("success","ctrl-c","otp","cancel","repeat","web","disabled"):
                if mode=="ctrl-c" and not cmd.startswith("create"):
                    continue
                yield cmd,flag,mode


def terminal(npm,binary,isolated_env,item):
    cmd,flag,mode=item
    steps=[]
    creating=cmd.startswith("create")
    if creating:
        steps.append((b"npm password: \x1b[15G",b"\x03" if mode=="ctrl-c" else PASSWORD.encode()+b"\n"))
    if mode in ("otp","cancel","repeat"):
        steps.extend([(PROMPT,b"\x03" if mode=="cancel" else b"001 234\n")]*(
            2 if cmd.startswith("revoke") and mode=="otp" else 1))
    opts="--no-browser" if mode=="disabled" else ""
    case=account_case(f"token {cmd} --color=false {flag} {opts}",creds())
    handler=route(otp="" if mode in ("success","ctrl-c") else "web" if mode=="disabled" else mode)
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,handler,steps)
    compare_results(str(item),a,b)
    codes=[h["npm-otp"] for _,_,h,_ in a[4] if "npm-otp" in h]
    approved=mode in ("otp","repeat","web","disabled")
    count=2 if cmd.startswith("revoke") and mode!="repeat" else 1
    expected=[CODE if mode in ("web","disabled") else "001234"]*count if approved else []
    if (ea or eb or codes!=expected or a[0]!=int(mode in ("ctrl-c","cancel","repeat")) or
            PASSWORD.encode() in a[1]+a[2] or CODE.encode() in a[1]+a[2]):
        raise AssertionError((item,codes,expected,a[:3]))


def check_token(npm,binary,isolated_env):
    check_listing(npm,binary,isolated_env)
    check_registry_cases("token",list(creation_cases()),npm,binary,isolated_env)
    items=list(dialogs())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(lambda item:terminal(npm,binary,isolated_env,item),items))
    print(f"Tokens: {len(items)} password, OTP and revocation dialogs match.")
    safety(npm,binary,isolated_env)
    rotate(npm,binary,isolated_env)
    cycle(npm,binary,isolated_env)


def safety_cases():
    options="create --password="+PASSWORD
    yield options+" --dry-run",route(),creds(),0,b"Dry run, no token created",[("POST",URI)]
    yield options+" --offline",route(),creds(),0,b"ENOTCACHED",[("POST",URI)]
    key=URI+"/token/9876543210"
    yield "rm 987 --dry-run",route(),creds(),1,b"Dry run, no tokens revoked",[("GET",URI),("DELETE",key)]
    for config in ("password="+PASSWORD,"bypass-2fa=true","packages-and-scopes-permission=read-write",
                   "packages-all=true","name=project","orgs-permission=read-write","cidr=127.0.0.1/32"):
        args="create" if config.startswith("password") else options
        yield args,route(),creds()|{"project/.npmrc":config+"\n"},0,b"ETOKEN",[("POST",URI)]
    for part,expanded in (("..",URI+"/"),(".",URI+"/token/"),("ok/extra",URI+"/token/ok/extra"),
                          ("ok?param",URI+"/token/ok?param"),("ok#fragment",URI+"/token/ok")):
        handler=route(TOKENS+[{"key":part,"token":"X"}])
        yield "rm 987 "+part,handler,creds(),1,b"Refusing an unsafe token",[
            ("GET",URI),("DELETE",key),("DELETE",expanded)]
    yield "rm ''",route(TOKENS[3:4]),creds(),1,b"Refusing an unsafe token",[("GET",URI),("DELETE",key)]
    for mode,error in (("link",b"ETOKENPAGE"),("redirect",b"EUNSAFEREDIRECT"),("repeat",b"ETOKENPAGE")):
        visits=0
        def follow(url,m,p,h,b,mode=mode):
            nonlocal visits
            visits+=1
            if visits%2==1:
                if mode=="redirect":
                    return Reply({},307,{"location":url+"other"})
                return Reply({"objects":TOKENS,"urls":{"next":url+("other" if mode=="link" else URI[1:])}})
            return Reply({"objects":[],"urls":{}})
        # A repeated cursor ends at the next response in the npm fixture.
        yield "list",follow,creds(),1,error,[("GET",URI),("GET",URI if mode=="repeat" else "/other")]


def safety(npm,binary,isolated_env):
    count=0
    for flag in ("","--json","--color=always"):
        for cmd,handler,files,limit,error,expected in safety_cases():
            case=Case(f"token {cmd} {flag}",files=files)
            a,b=pair("token",(f"guard-{count}",(case,handler)),npm,binary,isolated_env)
            if (a[0]!=0 or b[0]!=int("--dry-run" not in cmd) or error not in b[2] or a[3]!=b[3] or
                    [(m,p) for m,p,h,d in a[4]]!=expected or b[4]!=a[4][:limit] or PASSWORD.encode() in b[1]+b[2]):
                raise AssertionError((cmd,flag,expected,a[:3],b[:3],a[4],b[4]))
            if cmd.startswith("create") and json.loads(a[4][0][3])["password"]!=PASSWORD:
                raise AssertionError(("missing npm baseline password",cmd))
            count+=1
    for flag in ("--json","--parseable"):
        for pwd in (PASSWORD,'fixture"password'):
            for kind in ("data","error","notice"):
                response={"data":Reply(CREATED|{"password":pwd}),
                          "error":Reply({"message":"reflected "+pwd},403),
                          "notice":Reply(CREATED,headers={"npm-notice":pwd})}[kind]
                c=Case(["token","create","--password="+pwd,flag],files=creds())
                a,b=pair("token",(f"password-{count}",(c,route(post=response))),npm,binary,isolated_env)
                raw=json.dumps(pwd)[1:-1].encode() if flag=="--json" and kind=="data" else pwd.encode()
                if (a[3:]!=b[3:] or a[0]!=b[0] or a[0]!=int(kind=="error") or raw not in a[1]+a[2]
                        or pwd.encode() in b[1]+b[2] or raw in b[1]+b[2]):
                    raise AssertionError((flag,kind,a[:3],b[:3]))
                count+=1
    print(f"Tokens: {count} separate pagination, grant, revocation and secret handling differences checked.")
