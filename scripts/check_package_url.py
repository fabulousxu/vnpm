"""PackageUrlCommand and lib/commands/{bugs,docs,repo} at the pinned revision.

The data oracle checks getUrl (including pkgid). CLI runs exercise the real
manifest fetch and viewer paths with a private, recording xdg-open.
"""
from dataclasses import replace
from itertools import product
import json

from check_data import check_values
from check_fund import viewer_case
from check_ls import files
from check_registry_cli import check_registry_cases,pair
from mock_registry import Reply
from offline_pair import pair as local_pair

ORACLE=r"""
const pages=['bugs','docs','repo'].map(page=>[page,require('./lib/commands/'+page+'.js').prototype])
console.log(JSON.stringify(inputs.map(text=>{
  const m=JSON.parse(text)
  return pages.map(([page,p])=>{
    try {
      const url=p.getUrl('./package',m)
      return [m.name+' '+page+' available at the following URL',String(url)]
    } catch (e) {
      if (!e.pkgid) throw e
      return [e.message,e.pkgid]
    }
  })
})))
"""

PAGES=("bugs","docs","repo")
SCHEMES=("git://","git@","ssh://git@","git+ssh://git@","git+http://","git+https://","https://","http://")


def addresses():
    for host,scheme in product(["github.com","gothib.com","gitlab.com","bitbucket.org","git.sr.ht"],SCHEMES):
        sep=":" if scheme=="git@" else "/"
        yield scheme+host+sep+"foo/project.git"
    yield from [
        "owner/repository","github:o/p","gitlab:o/g/p","bitbucket:o/p","sourcehut:~o/p","gist:owner/abcd",
        "gist:abcd","https://gist.github.com/owner/abcd.git","https://gitlab.com/o/group/project.git",
        "https://github.com/o/r/tree/main/path","https://github.com/o/r/issues",
        "https://github.com/o/r?view=1","https://www.github.com/o/r","https://github.com/o/r/",
        "https://example.test/a/b.git/","https://example.test/a/../b.git","git+https://example.test:7777/o/p.git?q=1",
        "https://someone:ignored@example.test:3128/r.git?query=1","https://example.test",
        "git+http://example.test","git+https://Example.test/package.git","git://example.test/repo with spaces",
        "https://example.test/仓库.git","https://example.test/a%20b.git","ssh://git@[::1]:77/o/r.git",
        "http://user@host:2222", "git://host:50000/x.git", "git://host:66000/x.git", "git://bad host/invalid",
        "file:///tmp/repo","file://remote/x","ftp://host:21/ftp/a.git","bad url","git@unknown:path",
        "local","./local","unknown:invalid","",None,0,False,{},{"no":"url here"},
    ]


def documents():
    for url in addresses():
        for suffix in (["","#main","#feature/one","#v%202"] if isinstance(url,str) and url else [""]):
            raw=url+suffix if suffix else url
            yield {"name":"p","repository":raw}
            for directory in [None,"some/directory","/a b/é","",False,"a/b.c","a//b"]:
                yield {"name":"@s/p","repository":{"type":"git","url":raw,"directory":directory}}
    for bugs,home,repo in product([None,"",False,1,{},{"no":"url"},{"url":"https://t/bug"},
            {"email":"ABC432abc@a.b.example.net"},{"email":"address","url":"url"},
            {"url":False,"email":"a@b.test"},"https://b.test","info@e.test",{"url":[1,2]}],
            [None,False,0,"","https://example.test/a b",["x"],{}],
            [None,"o/p",{"url":"https://github.com/o/p"},"https://git.sr.ht/~o/project"]):
        yield {"name":"p","repository":repo,"homepage":home,"bugs":bugs}
    for name in [None,False,42,["a","b"],{}, "p@unknown","@scope/file",""]:
        yield {"name":name}
    yield {}


def check_urls(npm,env,binary):
    check_values(npm,env,binary,"packageUrl",list(map(json.dumps,documents())),ORACLE,deny_tcp=True)


ROOT={"name":"thispkg","version":"1.2.3","repository":"https://example.test/thispkg.git",
      "homepage":"https://example.test","bugs":"https://bugs.example.test/report"}
SUB={"name":"@org/sub","version":"2.0.0","repository":{"url":"github:o/sub#one/two","directory":"lib/part"}}
DATA=files({"":ROOT,"sub":SUB,"b":{"name":"b","version":"1.0.0"},"bad":{"homepage":"bad url"},
            "mail":{"bugs":{"email":"hello@example.test"}}})
FLAGS=("","--no-browser","--json --no-browser","--json","--silent","--color=always")


def local_cases():
    for page in PAGES:
        for flags in FLAGS:
            for args in ("",".","file:./sub","./sub","./b","./bad","./mail",". ./sub",
                         ". ./sub .","./sub ./absent","./absent .","./bad ./sub","./mail .",
                         "./sub ./b ./sub","--allow-directory=none .","--allow-directory=root ./sub",
                         "--global .","--dry-run .","--prefix=./sub","'invalid spec'","./badJSON"):
                yield viewer_case(f"{page} {args} {flags}",{**DATA,"project/badJSON/package.json":"bad"}),Reply()
        for opts in ("--browser=false","--browser","--browser=custom","--no-browser --offline",
                     "--no-browser --json","--json --no-browser","--json","--silent","--color=always"):
            for exit_code in (0,3,127):
                yield viewer_case(f"{page} . ./sub {opts}",DATA,exit_code),Reply()
        for val in ("false","custom","missing","true"):
            for status in (0,2,127):
                yield viewer_case(f"{page} ./sub --json",DATA,status,env={"npm_config_browser":val}),Reply()
        for pkg in (None,{},"bad","[1,2]","null",{"name":"pkg","bugs":None,"repository":{"no":"url"}},
                    {"repository":{"url":{"works":False}}},{"repository":"git@gothib.com:u/p"},
                    {"repository":"git://github.com/foo/hostedgit"},{"repository":"not an address"},
                    {"name":"世界","homepage":"https://h.test/你好?x=a b&y=2","bugs":{"url":"https://t.test/a b"}},
                    {"homepage":"file:///tmp/invalid","bugs":"mailto:hello@example.com"},
                    {"bugs":{"email":"a@b.test","url":"https://example.test/λ"}}):
            docs={} if pkg is None else {"project/package.json":pkg if isinstance(pkg,str) else json.dumps(pkg)}
            for flags in ("","--no-browser","--json --no-browser"):
                yield viewer_case(f"{page} {flags}",docs),Reply()
    for scheme,host,obj in product(SCHEMES,["github.com","gothib.com"],[True,False]):
        sep=":" if scheme=="git@" else "/"
        url=scheme+host+sep+"foo/test.git"
        pkg={"repository":{"url":url} if obj else url}
        yield viewer_case("repo",files({"":pkg})),Reply()


def repo_directories():
    # test/lib/commands/repo.js uses one parent with 28 distinct manifests.
    packages = {
        "": {"name": "thispkg", "version": "1.2.3", "repository": "https://example.com/thispkg.git"},
        "norepo": {"name": "norepo", "version": "1.2.3"},
        "repoobbj-nourl": {"name": "repoobj-nourl", "repository": {"no": "url"}},
        "directory": {"repository": {"type": "git",
            "url": "git+https://github.com/foo/test-repo-with-directory.git", "directory": "some/directory"}},
    }
    expected = {".": "https://example.com/thispkg",
                "directory": "https://github.com/foo/test-repo-with-directory/tree/HEAD/some/directory"}
    protocols = {"git": "git://", "gitat": "git@", "ssh": "ssh://git@", "gitssh": "git+ssh://git@",
                 "githttp": "git+http://", "githttps": "git+https://"}
    hosts = {"hosted": "github.com", "unhosted": "gothib.com"}
    for (kind, host), (label, scheme), obj in product(hosts.items(), protocols.items(), [False, True]):
        name = kind + label + ("obj" if obj else "")
        url = scheme + host + (":" if label == "gitat" else "/") + "foo/" + name
        packages[name] = {"repository": {"url": url} if obj else url}
        if kind == "unhosted" and label == "gitat":
            continue
        protocol = "http" if kind == "unhosted" and label == "githttp" else "https"
        expected[name] = f"{protocol}://{host}/foo/{name}"
    data = files(packages)
    for name in [*expected, "norepo", "repoobbj-nourl", "unhostedgitat", "unhostedgitatobj"]:
        yield name, viewer_case("repo ./" + name, data), expected.get(name)
    yield "default", viewer_case("repo", data), expected["."]


def check_repo_directories(npm, binary, isolated_env):
    rows = list(repo_directories())
    if len({name for name, _, _ in rows}) != 29 or sum(url is not None for _, _, url in rows) != 25:
        raise AssertionError("expected 24 directory URLs, the default package and four failures")
    for name, case, url in rows:
        a, b = local_pair(npm, binary, isolated_env, case, "repo-" + name)
        if a != b:
            raise AssertionError(("repository directory", name, a, b))
        code, out, err, state = a
        if url is not None:
            if code or out or err or state["home/opened"][2] != f"open:{url}\n".encode():
                raise AssertionError(("repository viewer", name, url, a))
        else:
            reason = b"npm error no repository"
            if name.startswith("unhosted"):
                reason += b": could not get url"
            if code != 1 or out or not err.startswith(reason + b"\n") or "home/opened" in state:
                raise AssertionError(("unknown repository", name, a))
    print("Repository directories: 25 single viewer calls and 4 rejections match.")


def workspaces():
    sub={"name":"a","version":"1.0.0","homepage":"http://docs.workspace-a/","repository":"http://repo.workspace-a/"}
    docs=files({"":{**ROOT,"workspaces":["packages/*"]},"packages/a":sub,
               "packages/b":{"name":"b","version":"1.0.0","repository":"https://github.com/npm/workspace-b"}})
    docs["project/packages/c"]="ignored"
    for page,opts,flags in product(PAGES,["--workspaces","--workspaces --include-workspace-root","-w a",
            "-w b -w a","-w nope","-w nope .","-w a ./packages/b","-w a -w a","--no-workspaces",
            "--workspaces --global"],["","--no-browser","--json --no-browser"]):
        yield viewer_case(f"{page} {opts} {flags}",docs),Reply()
    for page,opts in product(PAGES,["",".","--workspaces","--no-workspaces","-w b","./packages/b"]):
        yield replace(viewer_case(f"{page} {opts} --no-browser",docs),cwd="project/packages/a"),Reply()


def archives():
    from check_archive import package_bytes
    for page,flags in product(PAGES,["","--json --no-browser","--no-browser","--allow-file=root","--allow-file=none"]):
        for content in [None,b"bad archive",package_bytes(ROOT),package_bytes(SUB,False)]:
            data={} if content is None else {"project/local.tgz":content}
            yield viewer_case(f"{page} ./local.tgz {flags}",data),Reply()


def local():
    return [*local_cases(),*workspaces(),*archives()]


def route(store=False):
    from urllib.parse import unquote
    from check_archive import package_bytes
    headers={"cache-control":"public,max-age=600" if store else "no-store","npm-notice":"URL fixture"}
    def registry(url,method,path,req,body):
        if method!="GET" or body:
            raise AssertionError((method,path))
        if path.endswith("p.tgz"):
            return Reply(package_bytes(ROOT),headers=headers)
        if path.endswith("/404"):
            return Reply({"error":"missing"},404,headers)
        if path.endswith("/bad"):
            return Reply(b"{",headers=headers)
        name=unquote(path.split("/")[-1])
        releases={
            "1.0.0":{**ROOT,"name":name,"version":"1.0.0"},
            "1.2.0":{"name":name,"version":"1.2.0","bugs":{"email":"demo@example.test"}},
            "2.0.0":{**SUB,"name":name,"version":"2.0.0"},
        }
        stamps={"1.0.0":"2012-02-01","1.2.0":"2014-02-10","2.0.0":"2021-01-01"}
        return Reply({"name":name,"versions":releases,"time":stamps,"dist-tags":{"latest":"2.0.0","old":"1.0.0"}},
                     headers=headers)
    return registry


def registry_cases():
    for page,opts in product(PAGES,["p","p@1","p@1.0.0","p@old","p@3","p@no-such","alias@npm:p@1",
             "p q p@1","p p .","@scope/pkg","p@old ./sub","p 404","404 p","p bad","p@1.0.0 404 p",
             "-w invalid p","p --before=2013-01-01","p --tag=old","--offline p","--allow-registry=none p",
             "p --allow-registry=root","{URL}p.tgz","{URL}p.tgz --allow-remote=none",
             "{URL}p.tgz --allow-remote=root","--@scope:registry={URL}custom/ @scope/pkg"]):
        for flags in ("","--json --no-browser","--no-browser","--silent","--json"):
            yield viewer_case(f"{page} {opts} {flags}",DATA),route()
    for page,opts in product(PAGES,["p p","p p --prefer-online","p p --prefer-offline",
              "p@old p@latest","@s/p @s/p","p@1 p@2","{URL}p.tgz {URL}p.tgz"]):
        for flags in ["","--json --no-browser"]:
            yield viewer_case(f"{page} {opts} {flags}",{"home/.npmrc":"{AUTH_SCOPE}:_authToken=fake-url-token\n"}),route(True)



def browser_options():
    for val in ["false","0","1","true","custom","null","0.0","0x0","no","False"]:
        for source in ["home","project","environment"]:
            env={"npm_config_browser":val} if source=="environment" else {}
            data=DATA if env else {**DATA,source+"/.npmrc":"browser="+val+"\n"}
            for cmd in ["get browser","config get browser","docs --json"]:
                yield viewer_case(cmd,data,code=3,env=env),Reply()
    for page,flags in product(["issues","home","reP","do","bug","docs"],["","--no-browser","--json"]):
        yield viewer_case(f"{page} . ./sub {flags}",DATA,code=127),Reply()
    for contents in ["true","false","0","1",'"hi"','""']:
        yield viewer_case("docs --json --no-browser",{"project/package.json":contents}),Reply()
    for value in ["0","false","true","0.0","0x0","null","custom"]:
        yield viewer_case(f"docs --json --browser={value}",DATA,code=3),Reply()
    for page,next_arg in product(PAGES,[".","./sub","./absent","./bad","./mail","./b","404"]):
        yield viewer_case(f"{page} . {next_arg} --json",DATA,code=127),route()


def git_cases(repo,commits):
    url="git+"+repo.as_uri()
    for page,policy,ref in product(PAGES,["none","root","all"],["","#v1.0.0","#path:sub","#semver:^1",
                                                                    "#missing","#"+commits[1]]):
        yield f"{page} --ignore-scripts --allow-git={policy} {url}{ref} --json --no-browser"


def check_git(npm,binary,isolated_env):
    from check_git_source import source,pair as git_pair
    from check_cli import snapshot,worker_count
    from mock_registry import compare_results
    from concurrent.futures import ThreadPoolExecutor
    from pathlib import Path
    import tempfile
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        repo=Path(td)/"source"
        commits=source(repo,isolated_env(Path(td)))
        before=snapshot(repo)
        cases=list(git_cases(repo,commits))
        def compare(item):
            key,args=item
            a,b=git_pair(npm,binary,isolated_env,(f"urls-{key}",args))
            compare_results(args,(*a,[]),(*b,[]))
        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            list(pool.map(compare,enumerate(cases)))
        if before!=snapshot(repo):
            raise AssertionError("git package URL changed the source repository")
    print(f"Git package URLs: {len(cases)} CLI matches.")



def safeguards(npm,binary,isolated_env):
    count=0
    for (page,key),secret,opts in product([("docs","homepage"),("bugs","bugs")],
            ["u:synthetic-pass@example.test/path","example.test/npm_"+"A"*36],
            ["","--json","--no-browser","--json --no-browser"]):
        pkg={"name":"sample",key:"https://"+secret}
        case=viewer_case(page+" "+opts,files({"":pkg}))
        a,b=pair("package_url",("private-"+str(count),(case,Reply())),npm,binary,isolated_env)
        if a[0] or b[0]!=1 or b"EUNSAFEURL" not in b[2] or a[4] or b[4]:
            raise AssertionError((page,opts,a[:3],b[:3]))
        if secret.encode() in b[1]+b[2] or "home/opened" in b[3]:
            raise AssertionError("URL credentials disclosed")
        if "--no-browser" in opts:
            # The text mode explicitly disables redaction. npm's JSON
            # buffer masks npm_ tokens but leaves URL passwords visible.
            title=f"sample {page} available at the following URL"
            if "--json" in opts:
                target="example.test/npm_***" if "/npm_" in secret else secret
                output=json.dumps({"title":title,"url":"https://"+target},indent=2)+"\n"
            else:
                output=f"{title}:\nhttps://{secret}\n"
            if a[1]!=output.encode() or a[2] or "home/opened" in a[3]:
                raise AssertionError(("npm URL display",a[:3]))
        elif a[3]["home/opened"][2]!=f"open:https://{secret}\n".encode() or a[1] or a[2]:
            raise AssertionError("expected npm browser argument")
        expected={"error":{"code":"EUNSAFEURL","summary":"Refusing to open a package URL containing credentials",
                           "detail":""}}
        if b[1]!=((json.dumps(expected,indent=2)+"\n").encode() if "--json" in opts else b""):
            raise AssertionError(("vnpm URL diagnostic",b[:3]))
        count+=1
    print(f"Package URL safeguards: {count} separate cases rejecting credentials in package metadata.")


def check_package_url(npm,binary,isolated_env):
    check_repo_directories(npm, binary, isolated_env)
    cases=local()+list(browser_options())+list(registry_cases())
    check_registry_cases("package_url",cases,npm,binary,isolated_env)
    check_git(npm,binary,isolated_env)
    safeguards(npm,binary,isolated_env)
