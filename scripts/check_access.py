"""lib/commands/access.js and libnpmaccess. Everything runs on loopback."""
import json
from check_cli import Case
from check_membership import DATA
from check_whoami import BASIC,creds
from check_registry_cli import pair,check_registry_cases
from mock_registry import Reply

DOC={"@s/p":"read","node":"write","_dev":"write","Team":"read","team":"owner","z":"read-only"}
MANIFEST={"project/package.json":'{"name":"@s/p","version":"1.2.3"}'}
FLAGS=("", "--json", "--color=always", "--silent", "--parseable", "--json --silent")


def roles(base,method,path,headers,body):
    if path.endswith("/-/whoami"):
        return Reply({"username":"alice"})
    if path.endswith("/visibility"):
        return Reply({"public":True})
    return Reply(DOC)


def settings():
    yield "status=public"
    yield "status=private"
    for key in ("mfa","2fa"):
        for value in ("none","publish","automation"):
            yield key+"="+value


def missing(base,method,path,headers,body):
    if path.startswith(("/-/org/","/-/team/")):
        return Reply({},404)
    return roles(base,method,path,headers,body)


def cases():
    yield Case("access set 2fa=invalid",files=DATA),roles
    for cmd in ("","get","get mfa p","set","set mfa=default","set status=restricted @s/p","list","ls packages",
                "list owner","remove t p","grant","grant read","grant read-only","grant write s:t p",
                "grant read-write s:t","revoke","revoke s:t","grant read-only s pkg","grant read-write :t pkg",
                "grant read-only s: pkg","grant read-write s:t file:abc","list collaborators github:a/b",
                "set status=public pkg","set status=private ./source","get status invalid@bad@name",
                "get status @s/","set mfa=none file:./abc","list packages","get status","list collaborators"):
        for f in FLAGS:
            yield Case("access "+cmd+" "+f),roles
    for cmd in ("get status","list collaborators","set status=public","set 2fa=automation",
                "grant read-write s:t","revoke s:t"):
        for doc in ("{}","bad",'{"name":false}','{"name":null}','{"name":"p"}','{"name":"foo@2.0.0"}',
                    '{"name":"@s/p"}','{"name":"@s/other"}'):
            for flag in ("","--json","--color=always"):
                yield Case(f"access {cmd} {flag}",files=DATA|{"project/package.json":doc}),roles
    for who in ("","bob","@s","@s:t","s:t","a/b","@s/a:t/k","~user","@s:"):
        for f in ("","--json","--color=always","--offline","--otp=123456","--scope=@s"):
            for reply in (roles,missing):
                yield Case(f"access list packages {who} {f}",files=DATA),reply
    for cmd in ("list packages alice node","list packages bob missing","list packages @s:t @s/p",
                "list collaborators p user","list collaborators @s/p node","list collaborators @s/p@2",
                "get status @s/p@1","get status pkg@^1","get status @s/name@npm:foo@*","get status ^1",
                "get status pkg@latest","get status p --scope=@s","list collaborators p --scope=s",
                "grant read-only @s:dev p","grant read-write s:t @s/p","grant read-only @x:dev @s/p@1",
                "grant read-only x:t @s/p --scope=other","grant read-write x:t/a p@1 --scope=s",
                "revoke x:team @s/pkg","revoke @s:dev x@latest"):
        for f in FLAGS:
            for files in (DATA,{}):
                yield Case(f"access {cmd} {f}",files=files),roles
    for sub in settings():
        for name in ("","p","@s/p","@a/p@1.0.0","@s/name@latest"):
            for f in ("","--json","--otp=123456","--scope=s","--silent","--json --color=always"):
                yield Case(f"access set {sub} {name} {f}",files=DATA|MANIFEST),roles
    for cmd in ("list packages","list packages u:t","list collaborators @s/p","get status p",
                "grant read-write s:t p","revoke s:t pkg","set status=private @s/p","set mfa=none p"):
        for res in (Reply(),Reply(None),Reply([],200),Reply({"public":False}),Reply(b"bad json"),
                    Reply({"error":"missing"},404),Reply({},500),Reply({"error":"denied"},403),
                    Reply({},401,{"www-authenticate":"OTP"}),Reply({},401,{"www-authenticate":"Bearer"})):
            for f in ("","--json","--color=always"):
                yield Case(f"access {cmd} {f}",files=DATA),res
    for flag in FLAGS:
        yield Case(f"access list packages {flag}",files=creds(BASIC)),roles
        for doc in (["write","read"],{"foo":False,"key":3,"prop":None},"abc",{"__proto__":"a","own":"read"}):
            yield Case(f"access list packages user {flag}"),Reply(doc)
    for f in ("","--json","--color=always"):
        for cmd in ("get status pkg","list collaborators @s/p","list packages u","list packages u:t"):
            yield Case(f"access {cmd} {f} --offline",files=DATA),roles


def private_status(npm,binary,isolated_env):
    # access.js: a private write uses "restricted", then reads back the visibility.
    def private(base,method,path,headers,body):
        return Reply({"ok":True} if method=="POST" else {"public":False})

    case=Case("access set status=private @s/p",files=creds())
    a,b=pair("access",("private",(case,private)),npm,binary,isolated_env)
    expected=[("POST","/-/package/@s%2fp/access",b'{"access":"restricted"}'),
              ("GET","/-/package/@s%2fp/visibility",b"")]
    if (a!=b or a[:3]!=(0,b"@s/p: private\n",b"")
            or [(m,p,d) for m,p,_,d in a[4]]!=expected):
        raise AssertionError((case,a,b))


def boundaries(npm,binary,isolated_env):
    count=0
    for flag in ("","--json","--color=always"):
        def compare(cmd):
            c=Case(f"access {cmd} {flag}",files=DATA)
            a,b=pair("access",(f"safe-{count}",(c,roles)),npm,binary,isolated_env)
            if b[4] or a[3]!=b[3]:
                raise AssertionError((cmd,a,b))
            return a,b

        for cmd,method,path,body,error in [
            ("revoke org p","DELETE","/-/team/org/undefined/package",{"package":"p"},b"team must be in format"),
            ("grant read-only s:t:z pkg","PUT","/mirror/-/team/s/t/package",
                {"package":"pkg","permissions":"read-only"},b"EINVALIDTEAM"),
            ("revoke s:.. pkg","DELETE","/mirror/-/team/package",{"package":"pkg"},b"EINVALIDTEAM"),
            ("grant read-write ..:dev pkg","PUT","/-/dev/package",
                {"package":"pkg","permissions":"read-write"},b"EINVALIDTEAM"),
            ("list packages @..","GET","/-/package",None,b"EINVALIDTEAM"),
            ("set mfa=none ^1","POST","/-/package/undefined/access",{"publish_requires_tfa":False},b"EINVALIDPACKAGENAME"),
            ("revoke s:t ^1","DELETE","/mirror/-/team/s/t/package",{},b"EINVALIDPACKAGENAME"),
            ("grant read-only s:t ^1","PUT","/mirror/-/team/s/t/package",
                {"permissions":"read-only"},b"EINVALIDPACKAGENAME"),
        ]:
            a,b=compare(cmd)
            expected=json.dumps(body,separators=(",",":")).encode() if body is not None else b""
            if (a[0]!=0 or b[0]!=1 or error not in b[2] or [(r[0],r[1],r[3]) for r in a[4]]!=[(method,path,expected)]):
                raise AssertionError((cmd,a,b))
            count+=1
        for cmd in ("grant read-write s:t p","revoke s:t p","set status=private @s/p","set 2fa=none p",
                    "set mfa=automation @s/p"):
            for opt in ("--dry-run","--offline"):
                a,b=compare(cmd+" "+opt)
                offline=opt=="--offline"
                expect=b"ENOTCACHED" if offline else b"Dry run, no access changes submitted"
                if (a[0]!=int(offline and cmd.startswith("set status")) or b[0]!=int(offline)
                        or expect not in b[2] or not a[4] or a[4][0][0] not in ("PUT","DELETE","POST")):
                    raise AssertionError((cmd,opt,a,b))
                count+=1
    print(f"Access: {count} distinct name, scope, preview and offline cases verified.")


def check_access(npm,binary,isolated_env):
    check_registry_cases("access",list(cases()),npm,binary,isolated_env)
    private_status(npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
