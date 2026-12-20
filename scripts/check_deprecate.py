"""Deprecate and undeprecate on fresh loopback registries. No real account."""

import json
import shlex

from check_cli import Case
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply


def document(name="p"):
    versions = {v: {"name":name,"version":v,"dependencies":{"child":"*"}}
                for v in ("0.1.0", "1.0.0-alpha", "1.0.0", "1.1.0-beta.1", "1.2.3+build",
                          "1.2.3", "v1.4.1", "2.0.0-dev", "2.0.0", "3.0.0", "broken")}
    versions["1.0.0"]["deprecated"] = "was deprecated"
    return {"_id":name,"name":name,"versions":versions,"time":{"modified":"ignored"},
            "dist-tags":{"latest":"2.0.0"},"_rev":"43-local","_attachments":{"stub":{"stub":True}}}


def replies(doc=None, write=None):
    def reply(base, method, path, headers, body):
        if method == "GET":
            return doc or Reply(document())
        return write or Reply({"ok":True},201)
    return reply


def cases():
    # test/lib/commands/deprecate.js — loose range validation, includePrerelease,
    # no match, stripping deprecation, dry run and writes.
    for spec in ("p","p@*","p@1","p@1.0.0","p@1.0.0-alpha","p@^1.0.0","p@>=1 <2","p@v1.4.1",
                 "p@~1.1","p@1 || 3","p@01.0.0","p@1.x","p@1.2.3+build","p@1 - 2","p@>9",
                 "@s/p@2","@s/p","p@latest","p@foo","alias@npm:p","./a","file:p.tgz","p@1.0.0.0"):
        for flags in ("", "--dry-run", "--json", "--color=always", "--silent"):
            for cmd in [f"deprecate {shlex.quote(spec)} reason", f"deprecate {shlex.quote(spec)} ''",
                        f"undeprecate {shlex.quote(spec)}"]:
                yield Case(cmd + " " + flags), replies()
    for cmd in ["deprecate","deprecate p","deprecate '' msg","undeprecate",
                "deprecate p@1 a b", "undeprecate p ignored", "deprecate p abc --workspaces",
                "deprecate '@bad' bad", "deprecate p 'reason with spaces'", "deprecate p '🛠 use x'",
                "deprecate p 'multi\nline'","deprecate p '\"x\"\\path'","deprecate p '@some-file'"]:
        for flags in ("", "--json", "--silent", "--dry-run"):
            yield Case(cmd + " " + flags), replies()
    for v in [None,{},{"versions":None},{"versions":[]},{"versions":"bad"},{"versions":{"1.0.0":{}}},
              *[{"versions":{"0.1.0":{},"1.0.0":x,"2.0.0":{}}} for x in (None,True,42,"text",[])]]:
        for flags in ("", "--json", "--silent"):
            yield Case("deprecate p reason " + flags), replies(Reply(v))
    for error in [Reply({"error":"missing"},404), Reply({"message":"conflict"},409),
                  Reply({},500),Reply({"ok":False},403),Reply({"error":"otp"},401,{"www-authenticate":"OTP"}),
                  Reply({},401,{"www-authenticate":"Bearer"}),Reply({"error":"not logged in"},401)]:
        for opts in ("","--silent","--json","--dry-run","--color=always"):
            for get in (True,False):
                yield Case("deprecate p@1 cause " + opts), replies(error if get else None,None if get else error)
    for cmd in ["deprecate @s/p msg", "undeprecate @s/p", "deprecate p@2 msg"]:
        for opts in ("", "--otp=000012", "--json", "--dry-run", "--loglevel=warn", "--silent"):
            settings = "@s:registry={URL}mirror/\n{AUTH_SCOPE}:_authToken=fixture-only\n"
            yield Case(cmd+" "+opts,files={"home/.npmrc":settings}), replies()
            headers = {"cache-control":"no-store","npm-notice":"fixture only"}
            yield Case(cmd+" "+opts), replies(Reply(document(),headers=headers),Reply({},headers=headers))


def check_deprecate(npm, binary, isolated_env):
    check_registry_cases("deprecate",list(cases()),npm,binary,isolated_env)
    for cmd,message in [("deprecate p@1.0.0 x","x"),("undeprecate p@1.0.0","")]:
        for flags in ("","--dry-run","--json"):
            c = Case(cmd+" --offline "+flags)
            a,b = pair("deprecate",("offline",(c,replies())),npm,binary,isolated_env)
            doc = document()
            doc["versions"]["1.0.0"]["deprecated"] = message
            sent = [("GET","/p?write=true",b"")]
            if flags != "--dry-run":
                sent.append(("PUT","/p",json.dumps(doc,separators=(",",":")).encode()))
            expected = b'npm notice deprecating p@1.0.0 with message "x"\n' if message else (
                b'npm notice undeprecating p@1.0.0\n')
            if (a[:3] != (0,b"",expected) or [(m,p,d) for m,p,h,d in a[4]] != sent or
                    b[0] != 1 or b"ENOTCACHED" not in b[2] or a[3] != b[3] or b[4] or
                    (json.loads(b[1])["error"]["code"] != "ENOTCACHED" if flags=="--json" else b[1])):
                raise AssertionError((c,a,b))
    print("Deprecation offline: 6 differences verified without any vnpm requests.")
