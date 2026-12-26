"""Logout origin, password vs combined Basic and transactional failures."""
import re
import time

from check_whoami import BASIC, CERT, COMBINED, MIRROR, TOKEN, creds, ini
from check_registry_cli import check_registry_cases, pair
from check_cli import Case
from check_trace import normalize
from mock_registry import Reply


def cases():
    # test/lib/commands/logout.js, including scoped and project variants.
    for auth in ("",TOKEN,BASIC,CERT,COMBINED,BASIC+" "+COMBINED,"username=single","_password=b25seQ==",
                 TOKEN+" "+BASIC,TOKEN+" "+CERT,TOKEN+" "+COMBINED,"_authToken=@foo/","_authToken=a+%/b==",
                 "_authToken=`a_*'!()~","_authToken=env-${SYNTHETIC}","_authToken=fixture.other",
                 "email=alice@example.invalid "+CERT+" "+BASIC):
        for f in ("","--json","extra argument","--silent","--scope=s","--otp=12345","--color=always"):
            for source in ("home/.npmrc","project/.npmrc","prefix/npmrc"):
                for rest in ("","fund=true\n# comment\nsave=false\n"):
                    yield Case("logout "+f,files=creds(auth,source=source,extra=rest),env={"SYNTHETIC":"key"}),Reply()
    for opt in ("--scope=@s","--scope=s --json","--scope=missing","--registry={URL}mirror/",""):
        for auth in (TOKEN,BASIC,CERT,COMBINED,"",TOKEN+" "+BASIC):
            data = creds(TOKEN,extra=MIRROR+ini(auth.replace("sample","sub"),"mirror/")+"# comment\n")
            if not (opt in ("--scope=@s","--scope=s --json","--registry={URL}mirror/") and not auth):
                yield Case("logout "+opt,files=data),Reply()
    for obs in (Reply(b""),Reply(b"ignored payload",204),Reply({},201),Reply({},202),
                Reply({},401,{"www-authenticate":"OTP"}),Reply({},401,{"www-authenticate":"Basic"}),
                Reply({},401,{"www-authenticate":"Bearer"}),Reply({},401,{"www-authenticate":"ipaddress"}),
                Reply({"error":"one-time pass"},401)):
        for flag in ("","--json","--silent","--json --silent","--color=always"):
            yield Case("logout "+flag,files=creds()),obs
    for a in ("",BASIC,TOKEN,"_authToken=other",CERT,COMBINED):
        for b in (BASIC,TOKEN,"_authToken=extra",COMBINED):
            for flag in ("","--json","--location=project"):
                data = creds(a,extra="save=true\n")|creds(b,source="project/.npmrc",extra="fund=true\n")
                yield Case("logout "+flag,files=data),Reply()
    for auth in ("",BASIC,CERT,COMBINED,"username=none"):
        yield Case("logout --offline",files=creds(auth)),Reply()

def check_logout(npm,binary,isolated_env):
    check_registry_cases("logout",list(cases()),npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
    descriptions(npm,binary,isolated_env)


def descriptions(npm, binary, isolated_env):
    """logout.js #1-3, #5-6. Check both entire traces, including intentional privacy differences."""
    fund = "fund=true\n"
    user = creds(extra=fund)
    scoped = TOKEN.replace("sample", "sub")
    project = TOKEN.replace("sample", "project")
    both = user | creds(project, source="project/.npmrc", extra=fund)
    tests = [
        ("default", "", user, TOKEN, fund),
        ("scoped", "s", creds(extra=MIRROR + ini(scoped, "mirror/")), scoped, ini(TOKEN)),
        ("basic", "", creds(BASIC, extra=fund), None, fund),
        ("missing", "missing", user, TOKEN, fund),
        # Make the nearest project root explicit. A lone .npmrc is not a
        # project marker, and a temporary directory may have package ancestors.
        ("parent-root", "", both | {"package.json": '{"name":"parent"}'}, TOKEN, fund),
        ("project", "", both | {"package.json": '{"name":"parent"}',
                                "project/package.json": '{"name":"project"}'},
         project, user["home/.npmrc"]),
    ]
    for kind, scope, files, revoked, retained in tests:
        args = "logout --loglevel=verbose" + (f" --scope={scope}" if scope else "")
        # Preserve the mock URL independently of the streams, even for a local-only operation.
        case = Case(args, files=files | {"expected-url": "{URL}"})
        start = time.time()
        a, b = pair("logout", ("verbose-" + kind, (case, Reply())), npm, binary, isolated_env)
        end = time.time()
        if a[:2] != (0, b"") or b[:2] != a[:2] or b[3:] != a[3:]:
            raise AssertionError((kind, "logout status, stdout, configuration or requests"))
        url = a[3]["expected-url"][2]
        if not re.fullmatch(rb"http://127\.0\.0\.1:\d+/", url):
            raise AssertionError((kind, "expected a loopback registry"))
        saved = {"home/.npmrc": retained}
        if "project/.npmrc" in files:
            saved["project/.npmrc"] = fund if kind == "project" else files["project/.npmrc"]
        for path, text in saved.items():
            data = text.replace("{AUTH_SCOPE}", url.decode().removeprefix("http:")).encode()
            if a[3][path][2] != data:
                raise AssertionError((kind, "logout configuration cleanup", path))
        base = url + (b"mirror/" if scope == "s" else b"")
        what = b"token" if revoked else b"user credentials"
        notice = b"npm verbose logout clearing " + what + b" for " + base + b"\n"
        # Keep the original bytes in a/b. Only the checked log filename timestamp varies.
        expected, actual = [normalize((*result[:4], start, end))[2] for result in (a, b)]
        heading = b'npm verbose title npm logout\nnpm verbose argv "logout" "--loglevel" "verbose"'
        heading += (f' "--scope" "{scope}"'.encode() if scope else b"") + b"\n"
        hidden = b'npm verbose title npm ***\nnpm verbose argv "***"\n'
        if (expected.count(heading) != 1 or actual.count(hidden) != 1 or
                expected.count(notice) != 1 or actual.count(notice) != 1 or
                b"/-/user/token/" in actual or len(a[4]) != int(bool(revoked))):
            raise AssertionError((kind, "logout description, privacy or request count"))
        # Reconstruct npm's full stderr from vnpm's public fields and verify npm's
        # private DELETE line against the observed request. Never print either stream.
        reconstructed = actual.replace(hidden, heading)
        if revoked:
            method, path, headers, body = a[4][0]
            value = revoked.partition("=")[2].encode()
            target = base + b"-/user/token/" + value
            if (method != "DELETE" or body or value in actual or
                    ("http://" + headers["host"] + path).encode() != target):
                raise AssertionError((kind, "logout revocation or disclosure"))
            line = rb"npm http fetch DELETE 200 " + re.escape(target) + rb" (\d+)ms\n"
            match = re.search(line, expected)
            if not match or int(match[1]) > int((end-start)*1000) + 2:
                raise AssertionError((kind, "logout reference request or duration"))
            reconstructed = reconstructed.replace(notice, notice + match[0])
        if reconstructed != expected:
            raise AssertionError((kind, "logout verbose trace mismatch"))
    print(f"Logout: {len(tests)} registry descriptions, private traces and saved configurations checked.")


def boundary_cases():
    regular = "/-/user/token/sample-token"
    yield "dry","--dry-run",creds(),{},Reply(),[regular]
    yield "basic","--dry-run",creds(BASIC),{},Reply(),[]
    yield "offline","--offline",creds(),{},Reply(),[regular]
    yield "parent","--scope=s",creds(extra=MIRROR),{},Reply(),["/mirror"+regular]
    yield "mixed","--registry={URL}mirror",creds(extra=ini("_authToken=child","mirror/")),{},Reply(),["/mirror"+regular]
    yield "shadow","",creds(extra=ini("_authToken=child","-/user/token/")),{},Reply(),[regular]
    yield "link","",creds(source="scratch",extra="fund=true\n"),{"home/.npmrc":"../scratch"},Reply(),[regular]
    yield "dot","",creds("_authToken=."),{},Reply(),["/-/user/token/"]
    yield "up","",creds("_authToken=.."),{},Reply(),["/-/user/"]
    def redirect(url,method,path,headers,body):
        return Reply({},307,{"location":"/other"}) if path==regular else Reply()
    yield "redirect","",creds(),{},redirect,[regular,"/other"]
    for status in (400,401,403,404,500):
        res=Reply({"error":"echo secret+key"},status,{"npm-notice":"secret+key"})
        yield status,"",creds("_authToken=secret+key"),{},res,["/-/user/token/secret%2Bkey"]
    for path in ("project/.npmrc","prefix/npmrc"):
        yield "mode","",creds(source=path,extra=ini("_authToken=kept","mirror/")),{},Reply(),[regular]


def boundaries(npm,binary,isolated_env):
    count=0
    for flag in ("","--json","--color=always"):
        for kind,options,files,links,route,paths in boundary_cases():
            c = Case(f"logout {options} {flag}",files=files,links=links)
            a,b = pair("logout",(f"safe-{count}",(c,route)),npm,binary,isolated_env)
            if ([r[1] for r in a[4]]!=paths or any(r[0]!="DELETE" or r[3] for r in a[4])
                    or any(secret in b[1]+b[2] for secret in (b"secret+key",b"secret%2Bkey",b"sample-token"))):
                raise AssertionError((kind,c,a,b))
            target = next(iter(files))
            expected = dict(b[3])
            if kind=="mode":
                mode = expected[target]
                if mode[:2]!=("file",0o600) or not mode[2].endswith(b"mirror/:_authToken=kept\n"):
                    raise AssertionError((kind,c,a,b))
                expected[target]=("file",0o666,mode[2])
                if a!=(0,b"",b"",expected,b[4]) or b[:3]!=(0,b"",b""):
                    raise AssertionError((kind,c,a,b))
            elif isinstance(kind,int):
                if (a[0]!=1 or b[0]!=1 or a[3:]!=b[3:] or b"secret%2Bkey" not in a[2] or
                        b"secret+key" not in a[2] or f"E{kind}".encode() not in b[2]
                        or b"secret+key" not in b[3][target][2]):
                    raise AssertionError((kind,c,a,b))
            else:
                code = {"offline":b"ENOTCACHED","redirect":b"EUNSAFEREDIRECT",
                        "dry":b"","basic":b""}.get(kind,b"ELOGOUTUNSAFE")
                if (a[:3]!=(0,b"",b"") or b[0]!=int(bool(code)) or code not in b[2] or
                        b[4]!=(a[4][:1] if kind=="redirect" else []) or
                        (kind in ("mixed","shadow") and a[4][0][2]["authorization"]!="Bearer child")):
                    raise AssertionError((kind,c,a,b))
                old=expected.pop(target)
                # Recover the fixture's ephemeral port, then compare the full unedited bytes.
                scope=old[2].split(b":_",1)[0].split(b":username",1)[0].decode()
                raw=files[target].replace("{AUTH_SCOPE}",scope).replace("{URL}","http:"+scope)
                if (not scope.startswith("//127.0.0.1:") or not scope.split(":")[1].removesuffix("/").isdigit()
                        or old!=("file",0o644,raw.encode())):
                    raise AssertionError((kind,c,a,b))
                if kind=="link":
                    expected[target]=("file",0o600,b"fund=true\n")
                if kind in ("parent","mixed","shadow"):
                    expected[target]=("file",0o600,old[2].splitlines(keepends=True)[int(kind!="parent")])
                if expected!=a[3]:
                    raise AssertionError((kind,c,a,b))
            count+=1
    print(f"Logout: {count} independent token, scope, preview, redirect and file safeguards checked.")
