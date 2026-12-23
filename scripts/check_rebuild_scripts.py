"""Rebuild hooks and policy preflight. All programs are controlled fixture scripts."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from offline_pair import pair

EVENTS=("preinstall","prepare","install","postinstall")
TRACE='echo "$npm_package_name:$npm_lifecycle_event" >> calls'
META='''printf '%s\\n' "$npm_package_name|$npm_package_version|$npm_package_optional|$npm_package_dev|$npm_package_peer|$npm_package_dev_optional|$npm_package_resolved|$npm_package_integrity|$npm_command|$npm_lifecycle_event|$npm_package_json|$INIT_CWD|$PWD" >> meta'''


def pkg(name,body=TRACE,events=EVENTS,version="1.0.0",**kw):
    return dict(name=name,version=version,scripts={event:body for event in events},**kw)


def fixture(flags,packages,*,links=None,lock=None,extra=None,executable=()):
    data=files(packages)
    if extra:
        data.update(extra)
    if lock:
        data["project/package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":lock})
    return Case("rebuild "+flags,files=data,links=links or {},env={"UV_THREADPOOL_SIZE":"1"},executable=executable)


def root(policy=None,**kw):
    result=pkg("app",**kw)
    if policy is not None:
        result["allowScripts"]=policy
    return result


def reviewed():
    for policy,flags in product(
            [None,{},{"p":True},{"p":False},{"p@1.0.0":True},{"p@2.0.0":False,"p":True},
             {"p@^1":True,"p@latest":True},{"bad name@":True,"p":True}],
            ["","--json","--dry-run","--silent","--foreground-scripts","--foreground-scripts --color=always",
             "--ignore-scripts","--strict-allow-scripts","--strict-allow-scripts --json",
             "--strict-allow-scripts --ignore-scripts","--dangerously-allow-all-scripts",
             "--dangerously-allow-all-scripts --ignore-scripts","--strict-allow-scripts --dangerously-allow-all-scripts",
             "missing --strict-allow-scripts","missing","p@^1.0.0","p@^2.0.0","p@latest","--allow-scripts=p"]):
        yield fixture(flags,{"":root(policy,dependencies={"p":"*"}),"node_modules/p":pkg("p")})
    for policy,flags in product([None,{"fake":True},{"alias":True},{"p@1.0.0":True},{"p":True},{"p":False},
                                 {"p":True,"p@1.0.0":False},{"p@1.0.0 || 2.0.0":True}],
                                ["","--foreground-scripts","alias --json","--strict-allow-scripts","p"]):
        r=root(policy,dependencies={"alias":"npm:p@*"})
        child=pkg("fake",META,events=["install"])
        lock={"":r,"node_modules/alias":{"name":"p","version":"1.0.0","resolved":"https://r/p/-/p-1.0.0.tgz"}}
        yield fixture(flags,{"":r,"node_modules/alias":child},lock=lock)
    for kind,flags in product(["dependencies","devDependencies","peerDependencies","optionalDependencies"],
                              ["","--foreground-scripts","--omit=dev","--strict-allow-scripts --json"]):
        yield fixture(flags,{"":root({"p":True},**{kind:{"p":"1"}}),"node_modules/p":pkg("p",META)})
    for rc in ["allow-scripts=p\n","allow-scripts=p@1.0.0\n","allow-scripts=p@^1\n"]:
        for policy in [None,{"p":False},{"p":True}]:
            yield fixture("--foreground-scripts",{"":root(policy,dependencies={"p":"1"}),"node_modules/p":pkg("p")},
                          extra={"project/.npmrc":rc})


def failures():
    for body,flags in product(
        ["exit 1","echo out; echo err >&2; exit 7","echo hi; exit 143","exit 127","kill -TERM $$",
         "echo hi; kill -PIPE $$","echo bye >&2; kill -KILL $$",
         "printf '  A\\n\\n  B   \\n'; printf ' ERR  \\n' >&2; exit 143",
         "printf ' X\\r\\nY\\r\\n' >&2;exit 1","echo OK;echo hidden >&2","echo hello > recorded"],
        ["","--json","--silent","--foreground-scripts","--foreground-scripts --json",
         "--foreground-scripts --silent","--json --color=always"]):
        r=root({"p":True},dependencies={"p":"*"})
        child=pkg("p")
        child["scripts"]["install"]=body
        yield fixture(flags,{"":r,"node_modules/p":child})
    for flags in ["--script-shell=missing-shell","--script-shell=missing-shell --json",
                  "--script-shell=/bin/sh","--foreground-scripts --script-shell=missing-shell"]:
        yield fixture(flags,{"":root({"p":True},dependencies={"p":"1"}),"node_modules/p":pkg("p")})


def layouts():
    for policy,flags in product(
        [None,{"p":True},{"file:./work/p":True},{"file:./work/p":False}],
        ["","--foreground-scripts","--strict-allow-scripts --json","p","--no-workspaces",
         "--ignore-scripts","--dangerously-allow-all-scripts"]):
        for ws in [False,True]:
            options = {"workspaces":["work/*"]} if ws else {"dependencies":{"p":"file:work/p"}}
            data={"":root(policy,**options),"work/p":pkg("p",META)}
            yield fixture(flags,data,links={"project/node_modules/p":"../work/p"})
    for flags,bundled in product(["","--foreground-scripts","--strict-allow-scripts","--dangerously-allow-all-scripts",
                                  "p --foreground-scripts","--ignore-scripts","--no-bin-links"],[False,True]):
        r=root({"p":True,"q":True},dependencies={"p":"1"})
        script='if [ -x "$INIT_CWD/node_modules/.bin/p" ]; then echo yes >> check; else echo no >> check; fi'
        p=pkg("p",script,dependencies={"q":"1"},bin="run.sh")
        if bundled:
            p["bundleDependencies"]=["q"]
        yield fixture(flags,{"":r,"node_modules/p":p,"node_modules/p/node_modules/q":pkg("q")},
                      extra={"project/node_modules/p/run.sh":"#!/bin/sh\nexit 0\n"})
    for policy,flags in product([None,{"p":True},{"p":False}],
                                ["","--foreground-scripts","--strict-allow-scripts","--ignore-scripts"]):
        fake="project/node_modules/.bin/node-gyp"
        yield fixture(flags,{"":root(policy,dependencies={"p":"1"}),"node_modules/p":pkg("p",events=[])},
                      extra={"project/node_modules/p/binding.gyp":"{}",
                             fake:'#!/bin/sh\necho "$1:$npm_lifecycle_event" > gyp\n'},executable=(fake,))
    for flags,policy in product(["--foreground-scripts","--json","--strict-allow-scripts","--ignore-scripts"],
                                [None,{"a":True,"b":True},{"a":False}]):
        r=root(policy,dependencies={"a":"1","b":"1"})
        yield fixture(flags,{"":r,"node_modules/a":pkg("a"),"node_modules/b":pkg("b")})


def simultaneous():
    # Probe the same OS concurrency metadata as promise-call-limit. This
    # fixture requires overlapping preinstall events when at least two jobs
    # can run, and checks the barrier before install on every machine.
    for flags in ["","--json","--foreground-scripts","--no-bin-links"]:
        packages={"":root({"a":True,"b":True},dependencies={"a":"1","b":"1"})}
        for name,other in [("a","b"),("b","a")]:
            pre="echo ready > start; "
            if "--foreground-scripts" not in flags:
                pre+=f"""if node -p 'require("node:os").availableParallelism()' | grep -qE '^([3-9]|[0-9]{{2,}})$'; then
 i=0
 while [ ! -f ../{other}/start ]; do i=$((i+1)); if [ "$i" -gt 300 ]; then exit 33; fi; sleep .01; done
fi; """
            pre+="echo done > done"
            post=f"test -f ../{other}/done && echo final > installed"
            p=pkg(name)
            p["scripts"]={"preinstall":pre,"install":post}
            packages["node_modules/"+name]=p
        yield fixture(flags,packages)


def inventory():
    for cmd,policy in product(["","--json","--strict-allow-scripts","--foreground-scripts"],
                              [None,{"a":True,"b":True}]):
        r=root(policy,dependencies={"a":"*","b":"*"})
        data={"":r,"node_modules/a":pkg("a"),"node_modules/b":pkg("b")}
        records={f"node_modules/{name}":{"version":"1.0.0","hasInstallScript":True,
                "resolved":f"https://registry.invalid/{name}/-/{name}-1.0.0.tgz"} for name in ["b","a"]}
        hidden={"project/node_modules/.package-lock.json":json.dumps({"lockfileVersion":3,"packages":records})}
        yield fixture(cmd,data,extra=hidden)
    for flags in ["--strict-allow-scripts","--json --strict-allow-scripts","--foreground-scripts",""]:
        data={"":root(dependencies={"a":"1","b":"1"}),
              "node_modules/a":pkg("a",dependencies={"q":"1"}),"node_modules/b":pkg("b"),
              "node_modules/a/node_modules/q":pkg("q")}
        yield fixture(flags,data)


def list_sources():
    # lib/utils/resolve-allow-scripts.js, parse-allow-scripts-list.js.
    # The same declaration may reach policy lookup as a scalar or a list.
    for key, value in product(
            ("project/.npmrc", "home/.npmrc", "prefix/npmrc"),
            ("p", "q", "q,p", " q , p@1.0.0 ", "p@2.0.0", "p@^1",
             "q\nallow-scripts[]=p", "p\nallow-scripts[]=q",
             "q, p\nallow-scripts[]=q", "\u2003p\u2003, ,q")):
        item = "allow-scripts[]" if "\n" in value else "allow-scripts"
        for flags in ("--foreground-scripts", "--strict-allow-scripts --json"):
            yield fixture(flags, {"": root(dependencies={"p": "1"}), "node_modules/p": pkg("p")},
                          extra={key: item + "=" + value + "\n"})
    for project, user, global_value in product(("p", "q"), repeat=3):
        yield fixture("--foreground-scripts",
                      {"": root(dependencies={"p": "1"}), "node_modules/p": pkg("p")},
                      extra={"project/.npmrc": "allow-scripts[]=" + project + "\n",
                             "home/.npmrc": "allow-scripts=" + user + "\n",
                             "prefix/npmrc": "allow-scripts=" + global_value + "\n"})


def cases():
    yield from reviewed()
    yield from failures()
    yield from layouts()
    yield from simultaneous()
    yield from inventory()
    yield from list_sources()


def check_rebuild_scripts(npm,binary,isolated_env):
    local=list(cases())

    def compare(item):
        i,c=item
        a,b=pair(npm,binary,isolated_env,c,i)
        if a!=b:
            raise AssertionError((i,c,a,b))
        if "echo ready > start" in c.files.get("project/node_modules/a/package.json",""):
            if a[0]!=0 or any(a[3].get(f"project/node_modules/{name}/installed")!=("file",0o644,b"final\n")
                             for name in ["a","b"]):
                raise AssertionError(("hook phase barrier",i,c,a))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
    print(f"Rebuild lifecycle: {len(local)} CLI cases match (policy, events, captured output, signals, bins).")
