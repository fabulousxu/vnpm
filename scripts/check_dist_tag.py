"""dist-tag aliases, workspace selection, mutations and errors on loopback."""

from pathlib import Path
import re
import shutil
import tempfile

from check_cli import Case
from check_registry_cli import check_registry_cases, pair
from check_trace import normalize
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN, reference_command
from test_ports import guard


TAGS = {"next":"2.0.0","Alpha":"0.0.1","latest":"1.0.0","_etag":"hash","old":"0.1.0"}


def route(get=None, write=None, failing=""):
    def reply(url,method,path,headers,body):
        if method != "GET":
            return write or Reply({"ok": True},201)
        if failing and failing in path:
            return Reply({"error":"missing"},404)
        return get or Reply(TAGS)
    return reply


def cases():
    # test/lib/commands/dist-tag.js. Name alone, ls, no args, global and command usage.
    flags = ("","--json","--color=always","--silent","--offline")
    for raw in ("ls p", "list p", "sl @s/p@1", "l p", "p", "p@1", "ls .", "ls .@1",
                "ls ./a", "ls p@npm:b", "ls p@beta", "ls @s/p@^1", "ls p --global", "ls p a b",
                "one two", "ls @bad", "ls @s/p@invalid:spec"):
        for f in flags:
            yield Case(f"dist-tag {raw} {f}"),route()
    for m in (None,'{}','{"name":"me"}','{"name":"@s/p","version":"1.0.0"}','{"x":?}'):
        for raw in ("", "ls", "l", "list", "ls --global", "--json", "--silent"):
            yield Case("dist-tag "+raw, files={"project/package.json":m} if m else {}),route()
    # Mutation aliases, raw versions, bad tags, default tag and no-op.
    for raw in ("add @s/p@7.7.7 --tag=","add @tag"):
        yield Case("dist-tag "+raw),route()
    for raw in ("add p@2 beta","a @s/p@1","s p@2.0.0 next","set p@1.0.0","add @s/p@next latest",
                "add p@2 --tag dev","add p@^3 dev","add p@~1 latest extra","add p@1 2","add p@1 v1.2.3",
                "add p@2 ' >3.2.0 '","add p@1 ''","add p@2 ' x '","add p@1 'bad tag'","add p@1 a/b",
                "add p@2 'npm:alias'","add p@2 'a@b'","add p@2 ':oops'","add p@2 'a+b'","add p@2 'a~!*()'",
                "add p@2 'alpha!'","add p@2 '🛠'","add p","add ./x","add .","add","rm","rm ./x","r p",
                "rm p unknown","del p old","d @s/p latest","remove p latest extra","rm p@^1 next"):
        for f in flags:
            yield Case(f"dist-tag {raw} {f}"),route()
    for reply in [Reply({"_etag":"skip"}), Reply(None), Reply(False), Reply(0), Reply(True),
                  Reply({"q":0,"a":True,"α":[1,{},3],"𐀀":"astral","\ue000":"bmp","_etag":"skip","a0":"order"}),
                  Reply(["hi","bar"]), Reply({"latest":None}), Reply({"latest":"   "}),
                  Reply({"latest":[3,None]}), Reply({"latest":{}}),Reply({"latest":False}),
                  Reply({"latest":1}),Reply({"latest":""}),Reply({"extra":1,"_etag":"skip"})]:
        for cmd in ("ls p","add p@2 latest","rm p latest"):
            yield Case("dist-tag "+cmd),route(reply)
    for raw in ("ls p@npm:@a/pkg@1","ls p@file:./a","ls ./x","ls https://x.invalid/p.tgz",
                "ls a/b","ls git+file:///repo#semver:1","ls gitlab:a/p","ls gist:ab12","ls bitbucket:a/b"):
        for f in ("","--json","--color=always"):
            yield Case(f"dist-tag {raw} {f}"),route(Reply({}))
    for reply in [Reply({},404), Reply({"error":"gone"},410), Reply({"message":"invalid"},400),
                  Reply({"error":"bad signature"},403), Reply({"error":"conflict"},409),Reply({},500),
                  Reply({},401,{"www-authenticate":"OTP"}), Reply({},401,{"www-authenticate":"Bearer"})]:
        for cmd in ("ls @s/p@2","p","add p@2 beta","rm p latest"):
            for f in ("","--json","--silent","--color=always"):
                yield Case(f"dist-tag {cmd} {f}"),route(reply)
                if cmd.startswith(("add","rm")):
                    yield Case(f"dist-tag {cmd} {f}"),route(write=reply)
    for raw in ("@s/p","add @s/p@1.2.3","rm @s/p next","add p@2 --tag=a","rm p old"):
        for f in ("","--otp=011011","--json","--color=always","--offline"):
            creds = "@s:registry={URL}mirror/\n{AUTH_SCOPE}:_authToken=fixture-only\n"
            yield Case(f"dist-tag {raw} {f}",files={"home/.npmrc":creds}),route()
    files = {"project/package.json":'{"name":"root","workspaces":["ws/*"]}',
             "project/ws/a/package.json":'{"name":"a"}',"project/ws/b/package.json":'{"name":"@s/b"}',
             "project/ws/c/package.json":'{"name":"c","private":true}'}
    for raw in ("","ls",".",".@1","ls .","l .@1","sl","list","ls @s/p","p","add p@1 next","rm p old","u v"):
        for f in ("--workspaces","--workspaces --json","--workspaces --include-workspace-root",
                  "-w @s/b","--workspaces --color=always","-w missing"):
            for failing in ("","/@s%2fb/"):
                yield Case(f"dist-tag {raw} {f}",files=files),route(failing=failing)
        yield Case(f"dist-tag {raw}",cwd="project/ws/a",files=files),route()


def checked_trace(obs, url):
    # The fixture cannot be cached. Keep every byte except the validated
    # invocation timestamp and the one measured GET duration.
    err = normalize((*obs.result()[:4],obs.start/1000,(obs.end+1)/1000))[2]
    start = re.escape(f"GET 200 {url} ".encode())
    match, = re.finditer(start+rb"(\d+)ms \(cache skip\)\n",err)
    if int(match[1]) > obs.end-obs.start+2:
        raise AssertionError(("dist-tag request duration",match[0],obs.start,obs.end))
    return err[:match.start(1)],err[match.end(1):]


def diagnostics(npm,binary,isolated_env):
    # dist-tag.js: compare verbose add/remove messages and missing-tag info.
    path = "/-/package/@s%2fp/dist-tags"
    samples = [
        ("rm @s/p old","verbose",b"-old: @s/p@0.1.0\n",b"dist-tag del old from @s/p",
         [("DELETE",path+"/old",b"")]),
        ("add @s/p@1.2.3 beta","verbose",b"+beta: @s/p@1.2.3\n",b"dist-tag add beta to @s/p@1.2.3",
         [("PUT",path+"/beta",b'"1.2.3"')]),
        ("set @s/p@2.0.0 next","verbose",b"",b"dist-tag add next is already set to version 2.0.0",[]),
        ("rm @s/p absent","info",b"",b"dist-tag del absent is not a dist-tag on @s/p",[]),
    ]
    for i,(args,level,out,message,write) in enumerate(samples):
        case = Case(f"dist-tag {args} --loglevel={level}")
        outputs = []
        with Registry(route()) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp)/"fixture"
            for label,cmd in [("npm",reference_command(npm,["dist-tag"])),("vnpm",[binary])]:
                obs = run_cli(server,root,case,guard([server.server.server_port],cmd),isolated_env)
                raw = BIN.parent/"dist_tag-raw"/f"trace-{i}-{label}"
                raw.mkdir(parents=True,exist_ok=True)
                (raw/"stderr").write_bytes(obs.stderr)
                (raw/"time").write_text(f"{obs.start} {obs.end}\n")
                if (obs.code!=int(args.endswith(" absent")) or obs.stdout!=out or obs.stderr.count(message)!=1
                        or [(m,p,d) for m,p,h,d in obs.requests]!=[("GET",path,b"")]+write):
                    raise AssertionError((label,args,obs.result()))
                trace = checked_trace(obs,server.url.rstrip("/")+path)
                outputs.append((obs.code,obs.stdout,trace,obs.files,obs.requests))
                shutil.rmtree(root)
        compare_results(case.args,*outputs)
    print(f"Distribution tags: {len(samples)} complete command diagnostics and HTTP sequences match.")


def safety(npm,binary,isolated_env):
    tags = Reply({**TAGS,".":"1","..":"2","":"3"})
    scenarios = [("add p@1.2.3 .","PUT","p/dist-tags/",b'"1.2.3"',b"+.: p@1.2.3\n"),
                 ("rm p ..","DELETE","p/",b"",b"-..: p@2\n"),
                 ("rm p ''","DELETE","p/dist-tags/",b"",b"-: p@3\n")]
    for f in (" --dry-run"," --dry-run --silent"," --dry-run --json"):
        scenarios.extend([("add p@1.2.3 beta"+f,"PUT","p/dist-tags/beta",b'"1.2.3"',b"+beta: p@1.2.3\n"),
                          ("rm @s/p latest"+f,"DELETE","@s%2fp/dist-tags/latest",b"",b"-latest: @s/p@1.0.0\n")])
    for raw,method,url,body,out in scenarios:
        case = Case("dist-tag "+raw)
        a,b = pair("dist_tag",("guard",(case,route(tags))),npm,binary,isolated_env)
        path = "/-/package/"+url
        listing = "/-/package/"+url.split("/")[0]+"/dist-tags"
        if (a[:3] != (0,out,b"") or a[3] != b[3] or [(m,p,d) for m,p,h,d in a[4]] !=
                [("GET",listing,b""),(method,path,body)] or b[4] != a[4][:1]):
            raise AssertionError((raw,a,b))
        if "--dry-run" in raw:
            msg = b"" if "--silent" in raw else b"npm warn dist-tag Dry run, no tag changed\n"
            expected = (0,out,msg)
        else:
            expected = (1,b"",b"npm error code EINVALIDTAGNAME\nnpm error Invalid dist-tag path component\n"
                        b"npm error Log files were not written due to the config logs-max=0\n")
        if b[:3] != expected:
            raise AssertionError((raw,b))


def check_dist_tag(npm,binary,isolated_env):
    check_registry_cases("dist_tag",list(cases()),npm,binary,isolated_env)
    diagnostics(npm,binary,isolated_env)
    safety(npm,binary,isolated_env)
    print("Distribution tag writes: 6 previews and 3 rejected path differences checked.")
