"""Lifecycle, workspaces and non-directory inputs to publish and stage publish."""

import json
import shlex

from check_cli import Case
from check_ls import files
from check_pack import CALL,TRACE
from check_archive import package_bytes
from check_install_registry import route as registry
from check_publish_cli import APP,CREDS,COMMANDS,FLAGS,DONE,project,route
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply, compare_results


EVENTS = ("prepublishOnly","prepack","prepare","postpack","publish","postpublish")
AUTH = {"home/.npmrc":CREDS["home/.npmrc"]+"{AUTH_SCOPE}mirror/:_authToken=fixture-second\n"}


def scripts():
    # test/lib/commands/publish.js and libnpmpack. Execute only fixed fixture programs.
    for cmd in COMMANDS:
        for f in ("","--json","--dry-run","--silent","--no-foreground-scripts",
                  "--foreground-scripts","--no-foreground-scripts --json","--ignore-scripts"):
            for text in (TRACE,CALL,"echo out;echo warn >&2"):
                pkg = APP|{"scripts":dict.fromkeys(EVENTS+("prepublish",),text)}
                yield Case(f"{cmd} {f}",files=project(pkg)),route()
            for event in EVENTS:
                for failure in ("echo fail; echo message >&2; exit 9","kill -TERM $$"):
                    pkg = APP|{"scripts":dict.fromkeys(EVENTS,CALL)|{event:failure}}
                    yield Case(f"{cmd} {f}",files=project(pkg)),route()
            for event in ("prepublishOnly","prepare","postpack"):
                for props in ({"publishConfig":{"registry":"{URL}mirror/","tag":"next"}},
                              {"packageExtensions":{"p@1":{}}},{"private":True},
                              {"name":"@s/second","version":"1.5.0"},{"version":"3.0.0-pre"}):
                    new = APP|props|{"scripts":{"publish":CALL,"postpublish":CALL}}
                    edit = "printf '%s' " + shlex.quote(json.dumps(new)) + " > package.json"
                    pkg = APP|{"scripts":dict.fromkeys(EVENTS,CALL)|{event:edit}}
                    yield Case(f"{cmd} {f}",files=project(pkg)|AUTH),route()
        for reply in (Reply({"error":"no"},403), Reply({"error":"conflict"},409)):
            pkg = APP|{"scripts":dict.fromkeys(EVENTS,CALL)}
            yield Case(cmd+" --json",files=project(pkg)),route(write=reply)


def workspaces():
    tree = {"":APP|{"workspaces":["packages/*"]}, "packages/a":APP|{"name":"a"},
            "packages/b":APP|{"name":"@s/b","version":"1.0.0"}, "packages/c":APP|{"name":"c","private":True}}
    extra = {"project/.npmignore":"x\n","project/packages/a/x":"ignored","project/packages/b/m":"member"}
    for cmd in COMMANDS:
        for f in FLAGS:
            for args in ("--workspaces","-w a","-w @s/b -w a","-w c","-w nobody",
                         "-w a --include-workspace-root","--workspaces --include-workspace-root",
                         "--workspaces ./packages/b","--workspaces . ./missing","-w a ./missing ./packages/b"):
                yield Case(f"{cmd} {args} {f}",files=files(tree)|extra|CREDS),route()
            for props in ({"private":True},{"version":"1.0.1-alpha"},{"scripts":{"postpublish":"exit 13"}},
                          {"scripts":{"prepublishOnly":CALL}},{"packageExtensions":{}}):
                data = files(tree|{"packages/b":tree["packages/b"]|props})|CREDS
                yield Case(cmd+" --workspaces "+f,files=data),route()
            for args in ("","--no-workspaces","--workspaces","../b"):
                yield Case(f"{cmd} {args} {f}",files=files(tree)|CREDS,cwd="project/packages/a"),route()


def release_cases():
    # test/lib/commands/publish.js: preserve an explicit registry on re-read,
    # even when prepare introduces a different one in publishConfig.
    changed = APP|{"publishConfig":{"registry":"{URL}mirror/"}}
    pkg = APP|{"scripts":{"prepare":"cp new.json package.json"}}
    data = project(pkg)|AUTH|{"project/new.json":json.dumps(changed)}
    for registry in ("{URL}mirror/","{URL}"):
        yield Case("publish --no-foreground-scripts --registry="+registry,files=data),route()
    for option in (""," --no-foreground-scripts"):
        pkg = APP|{"scripts":{"prepack":"echo prepack!","postpack":"echo postpack!"}}
        yield Case("publish --dry-run"+option,files=project(pkg)),route()

    # Explicit latest allows these prereleases. A private member must still
    # be skipped and a failed PUT for a selected member must reach the caller.
    member = APP|{"name":"a","version":"1.2.3-alpha"}
    tree = {"":APP|{"workspaces":["packages/*"]},"packages/a":member,
            "packages/b":member|{"name":"@s/b"},"packages/c":member|{"name":"c","private":True}}
    for args in ("--workspaces","--workspaces --color=always","--workspaces --json","--workspace=a"):
        yield Case("publish --tag=latest "+args,files=files(tree)|CREDS),route()
    yield Case("publish --tag=latest --workspace=a",files=files(tree)|CREDS),route(write=Reply({"error":"missing"},404))


def check_script_shell(npm,binary,isolated_env):
    # Observe the shell used by each hook without mocking @npmcli/run-script.
    events = ("prepublishOnly","publish","postpublish")
    shell = "#!/bin/sh\nprintf '%s\\n' \"$npm_lifecycle_event\" >> ../ran-shell\nexec /bin/sh \"$@\"\n"
    data = project(APP|{"scripts":dict.fromkeys(events,"exit 0")})|{"project/fixture-shell":shell}
    case = Case("publish --script-shell=./fixture-shell",files=data,executable=("project/fixture-shell",))
    a,b = pair("publish_sources",("shell",(case,route())),npm,binary,isolated_env)
    compare_results(case.args,a,b)
    if b[0] or b[3]["ran-shell"][2] != ("\n".join(events)+"\n").encode():
        raise AssertionError((case.args,b[:3],b[3].get("ran-shell")))
    print("Publish script-shell: all three hooks ran in order with the configured shell.")


def check_cache_git_head(npm,binary,isolated_env):
    # pacote reads tarball metadata under the cache. A surrounding checkout
    # can contribute its unrelated HEAD to npm's upload. Preserve both outcomes.
    head = b"a"*40
    data = CREDS|{"project/pkg.tgz":package_bytes(APP),"cache/.git/HEAD":head+b"\n",
                  "project/.git/HEAD":b"b"*40+b"\n"}
    for cmd in COMMANDS:
        case = Case(cmd+" ./pkg.tgz",files=data)
        a,b = pair("publish_sources",("cache-head-"+cmd,(case,route())),npm,binary,isolated_env)
        endpoint = ("POST","/-/stage/package/p") if cmd.startswith("stage") else ("PUT","/p")
        if (a[0] or a[:4]!=b[:4] or len(a[4])!=2 or len(b[4])!=2 or
                a[4][0]!=b[4][0] or a[4][0][:2]!=("GET","/p") or
                a[4][1][:2]!=endpoint or b[4][1][:2]!=endpoint):
            raise AssertionError(("cache Git metadata",cmd,a[:3],b[:3]))
        headers,body = a[4][1][2:]
        actual_headers,actual = b[4][1][2:]
        # Require the entire original request, including field order and length.
        prefix,key,rest = actual.partition(b'"_id":"p@1.2.3"')
        field = b'"gitHead":"'+head+b'",'
        if (not key or b'"gitHead"' in actual or body!=prefix+field+key+rest or
                json.loads(body)["versions"]["1.2.3"]["gitHead"]!=head.decode() or
                actual_headers["content-length"]!=str(len(actual)) or
                headers!=actual_headers|{"content-length":str(len(body))}):
            raise AssertionError(("cache Git metadata request",cmd))
    print(f"Publish sources: {len(COMMANDS)} cache Git metadata differences checked independently.")


def archives():
    for cmd in COMMANDS:
        for f in ("","--json","--dry-run","--force","--ignore-scripts"):
            for pkg in (APP,APP|{"bin":"bin.js","description":"test"},APP|{"name":"@s/p"},
                        APP|{"scripts":dict.fromkeys(EVENTS,CALL)},APP|{"private":True},APP|{"packageExtensions":{}},
                        APP|{"publishConfig":{"tag":"beta","registry":"{URL}mirror/"}}):
                data = {"project/pkg.tgz":package_bytes(pkg)}|AUTH
                yield Case(f"{cmd} ./pkg.tgz {f}",files=data),route()
            for data in (b"x",None):
                yield Case(f"{cmd} ./pkg.tgz {f}",files=CREDS|({"project/pkg.tgz":data} if data else {})),route()


def source(get):
    return lambda url,method,*args: get(url,method,*args) if method=="GET" else DONE


def remote():
    for cmd in COMMANDS:
        for raw in ("p","p@1.0.0","alias@npm:p","{URL}p/-/p-1.0.0.tgz"):
            for f in ("","--json","--force","--force --json","--dry-run"):
                for cache in ("no-store","max-age=500"):
                    yield Case(f"{cmd} {raw} {f}",files=CREDS),source(registry(doc_cache=cache,tar_cache=cache))


def metadata():
    for cmd in COMMANDS:
        for f in ("","--json","--force","--prefer-online","--no-prefer-online","--dry-run"):
            for args in ["--allow-file=root","--allow-file=none","--allow-file=all"]:
                yield Case(f"{cmd} {args} ./pkg.tgz {f}",files=CREDS|{"project/pkg.tgz":package_bytes(APP)}),route()
            for props,fs in [
              ({}, {"package/README.md":"# Example\n\nA description","package/AUTHORS":"Me <x@example.invalid>\n","package/index.d.ts":""}),
              ({"name":"fs","version":"v1.2.3","bin":"./cli"}, {"package/cli":"#!/bin/sh\n"}),
              ({"name":"n","directories":{"bin":"bin","man":"man"}}, {"package/bin/b":"", "package/man/p.1":""}),
              ({"funding":"http://localhost","repository":"github:user/project","_id":"forged"}, {}),
              ({"version":"1.2.3-beta","publishConfig":{"access":"public","tag":"beta"}},{}),
              ({}, {"package/binding.gyp":"hello"}),
            ]:
                yield Case(f"{cmd} ./pkg.tgz {f}",files=CREDS|{"project/pkg.tgz":package_bytes(APP|props,extra=fs)}),route()
            for raw in ("{URL}p/-/p-1.0.0.tgz --allow-remote=all","{URL}p/-/p-1.0.0.tgz --allow-remote=root",
                        "p --allow-registry=root", "p --allow-registry=none"):
                yield Case(f"{cmd} {raw} {f}",files=CREDS),source(registry())


def cases():
    for flags in ("","--dry-run","--json","--silent","--prefer-online"):
        yield Case("pack {URL}p/-/p-1.0.0.tgz --allow-remote=all "+flags),registry()
    yield from metadata()
    yield from scripts()
    yield from workspaces()
    yield from archives()
    yield from remote()
    yield from release_cases()


def inconsistent():
    from check_archive import tar_bytes
    for cmd in COMMANDS:
        for props,code in [({"private":True},"EPRIVATE"),({"packageExtensions":{}},"EPACKAGEEXTENSIONS")]:
            replace = lambda pkg: "printf '%s' " + shlex.quote(json.dumps(pkg)) + " > package.json"
            scripts = {"prepare":replace(APP|props),"postpack":replace(APP)}
            yield Case(f"{cmd} --force --json",files=project(APP|{"scripts":scripts})),route(),code
        duplicate = tar_bytes({"x/package.json":json.dumps(APP|{"private":True}),
                               "package/package.json":json.dumps(APP)})
        yield Case(f"{cmd} ./both.tgz --json",files=CREDS|{"project/both.tgz":duplicate}),route(),"TAR_BAD_ARCHIVE"
        for when in (0,1,2,3):
            def changing(when):
                count = 0
                def reply(base,method,path,headers,body):
                    nonlocal count
                    if method!="GET":
                        return DONE
                    index = count%4
                    count+=1
                    return Reply(package_bytes(APP|{"note":index==when}))
                return reply
            yield Case(f"{cmd} --json {{URL}}p.tgz --allow-remote=all --force",files=CREDS),changing(when),"RETRY" if when==2 else "EINTEGRITY"


def independent(npm,binary,isolated_env):
    import base64
    from check_install_registry import integrity
    count=0
    for case,handler,code in inconsistent():
        a,b=pair("publish_sources",(f"boundary-{count}",(case,handler)),npm,binary,isolated_env)
        endpoint = ("POST","/-/stage/package/p") if case.args.startswith("stage") else ("PUT","/p")
        if a[0] or a[4][-1][:2]!=endpoint or a[3]!=b[3] or "p" not in json.loads(a[1]):
            raise AssertionError((case,a,b))
        if code=="RETRY":
            # The third download changed. npm uploads that change. vnpm
            # fetches again and only accepts bytes matching the first read.
            # Message and interpolation from pacote/lib/fetcher.js tarballStream.
            url = "http://"+a[4][0][2]["host"]+"/p.tgz"
            sri = integrity(package_bytes(APP|{"note":False}))
            warning = f"npm warn tarball tarball data for {url} ({sri}) seems to be corrupted. Trying again.\n"
            if (b[0] or b[4][:-1]!=a[4][:-1]+[a[4][0]] or b[4][-1][:2]!=endpoint
                    or b[2]!=a[2].replace(b"npm notice ",warning.encode()+b"npm notice ",1)
                    or b[2].count(warning.encode())!=1):
                raise AssertionError((case,a,b))
            for r,changed in [(a,True),(b,False)]:
                data=package_bytes(APP|{"note":changed})
                doc=json.loads(r[4][-1][3])
                if (base64.b64decode(doc["_attachments"]["p-1.2.3.tgz"]["data"],validate=True)!=data
                        or doc["versions"]["1.2.3"]["dist"]["integrity"]!=integrity(data)
                        or json.loads(r[1])["p"]["integrity"]!=integrity(data)):
                    raise AssertionError((case,r))
        elif (b[0]!=1 or b[4]!=a[4][:-1] or json.loads(b[1])["error"]["code"]!=code
              or code.encode() not in b[2] or any(req[0]!="GET" for req in b[4])):
            raise AssertionError((case,a,b))
        count+=1
    print(f"Publish sources: {count} archive protections and verified retries checked independently.")


def check_publish_sources(npm,binary,isolated_env):
    check_registry_cases("publish_sources",list(cases()),npm,binary,isolated_env)
    check_script_shell(npm,binary,isolated_env)
    check_cache_git_head(npm,binary,isolated_env)
    independent(npm,binary,isolated_env)
