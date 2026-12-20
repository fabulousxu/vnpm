"""lib/utils/auth.js otplease and read-user-info.js readOTP with real terminal I/O."""
from concurrent.futures import ThreadPoolExecutor
import signal
from pathlib import Path
import tempfile

from account_terminal import account_case, paired, run
from check_cli import worker_count
from check_whoami import creds
from check_membership import groups
from check_trust import G,echo
from check_stage import ID,route as stages
from check_deprecate import replies
from check_dist_tag import route as tags
from check_owner import registry as owners
from mock_registry import Registry,Reply,compare_results

PROMPT=b"Enter OTP: \x1b[12G"
FIRST=Reply({},401,{"www-authenticate":"OTP"})
COMMANDS=[
    ("trust list pkg",True,echo),
    ("trust revoke pkg --id=abc",False,echo),
    ("trust "+G+" --yes",False,echo),
    ("org ls org",True,groups),
    ("org add org test",False,groups),
    ("team ls org:ops",True,groups),
    ("team create org:ops",False,groups),
    ("access set mfa=publish pkg",False,groups),
    ("access grant read-write org:ops pkg",False,groups),
    ("owner add bob pkg",False,owners()),
    ("stage approve "+ID,False,stages()),
    ("stage reject "+ID,False,stages()),
    ("dist-tag add p@2 beta",False,tags()),
    ("dist-tag rm p old",False,tags()),
    ("deprecate p@1 note",False,replies()),
    ("undeprecate p@1",False,replies()),
]


def cases():
    for cmd,read,reply in COMMANDS:
        for flag in ("","--json","--silent"):
            for answer in (b"001 234\r",b"F5"*32+b"\n",b"\x03",b"bad\n",b"009876\r"):
                yield cmd,read,reply,flag,answer,FIRST
    for cmd,read,reply in COMMANDS[:2]:
        for first in (Reply(b"one-time pass",401),Reply({},401,{"www-authenticate":"OTP, Basic"}),
                      Reply({},401,{"www-authenticate":"otp"}),Reply({},401,{"www-authenticate":"Bearer"}),
                      Reply({},403),Reply({},401,{"www-authenticate":"ipaddress"})):
            yield cmd,read,reply,"",b"001 234\r" if (first.status==401 and
                first.headers.get("www-authenticate") not in ("ipaddress","Bearer")) else None,first


def check_one(npm,binary,isolated_env,item):
    cmd,read,reply,flag,answer,first=item
    def route(url,method,path,headers,body):
        if read or method!="GET":
            if not headers.get("npm-otp") or answer==b"009876\r":
                return first
        return reply(url,method,path,headers,body)
    steps=[(PROMPT,answer)] if answer else []
    if answer==b"bad\n":
        steps.append((b"Enter OTP: (bad) \x1b[18G",b"12 34\n"))
    case=account_case(f"{cmd} --color=false {flag}",creds())
    (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps)
    compare_results(str((cmd,flag,answer,first)),a,b)
    if ea or eb:
        raise AssertionError((ea,eb))
    expected={b"bad\n":"1234",b"\x03":None,None:None}.get(answer,(answer or b"").strip().replace(b" ",b"").decode())
    values=[r[2]["npm-otp"] for r in a[4] if "npm-otp" in r[2]]
    if (values!=([expected] if expected else []) or (expected and a[4][-1][0:2]!=a[4][-2][0:2])
            or (expected and a[4][-1][3]!=a[4][-2][3])):
        raise AssertionError((cmd,flag,expected,values,a))


def signals(npm,binary,isolated_env):
    for sig in (signal.SIGINT,signal.SIGHUP,signal.SIGTERM,signal.SIGQUIT,signal.SIGPIPE):
        with Registry(lambda *_:FIRST) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            case=account_case("trust revoke pkg --id=abc --color=false",creds())
            result,echoed=run([binary],case,Path(tmp)/"tree",isolated_env,server,[(PROMPT,sig)],check_restore=True)
            if result[0]!=-sig or len(result[4])!=1 or echoed:
                raise AssertionError((result,echoed))
    print("OTP terminal: settings restored after 5 signals with no retry.")


def check_mfa(npm,binary,isolated_env):
    items=list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(lambda item:check_one(npm,binary,isolated_env,item),items))
    print(f"Interactive OTP: {len(items)} prompt, cancel, header, retry and rejection cases match.")
    signals(npm,binary,isolated_env)
    releases(npm,binary,isolated_env)


def releases(npm,binary,isolated_env):
    from check_publish_cli import route as publish,project
    from check_unpublish import route as unpublish
    def check(item):
        i,(cmd,flag,answer,phase)=item
        source=unpublish() if cmd.startswith("unpublish") else publish()
        def route(url,method,path,headers,body):
            when="read" if method=="GET" else ("tar" if ".tgz/" in path else "write")
            if when==phase and "pacote-pkg-id" not in headers and "npm-otp" not in headers:
                return FIRST
            return source(url,method,path,headers,body)
        case=account_case(f"{cmd} --color=false {flag}",project())
        steps=[] if answer is None else [(PROMPT,answer)]
        (a,ea),(b,eb)=paired(npm,binary,isolated_env,case,route,steps,cache_log=f"release-{i}")
        compare_results(str(item),a,b)
        if ea or eb or a[0]!=int(answer in (None,b"\x03")):
            raise AssertionError((item,a,ea,eb))
        codes=[r[2]["npm-otp"] for r in a[4] if "npm-otp" in r[2]]
        if (answer==b"123456\n" and not codes) or any(code!="123456" for code in codes):
            raise AssertionError((item,codes))
    rows=[(cmd,flag,answer,phase) for flag in ("","--json","--silent")
          for cmd in ("publish","stage publish","unpublish p --force","unpublish p@1.0.0")
          for phase in (["write","read","tar"] if cmd=="unpublish p@1.0.0" else ["write"])
          for answer in ([None] if cmd=="stage publish" else [b"123456\n",b"\x03"])]
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(rows)))
    print(f"Release OTP: {len(rows)} publish, stage and unpublish dialogs and transactions match.")
