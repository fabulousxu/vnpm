"""exec.js, bin/npx-cli.js and libnpmexec local, cache and run-script cases.
Only the fixture shell, node and authored programs are on PATH.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import shutil
import subprocess

from check_cli import Case, worker_count
from offline_pair import pair as offline_pair
from check_ls import files
from check_rebuild_scripts import META, TRACE
TOOL='''#!/bin/sh
printf 'cwd:%s\\n' "$PWD"
printf 'argv:<%s>\\n' "$@"
echo "pkg:$npm_package_name@$npm_package_version|$npm_lifecycle_event|$npm_lifecycle_script|$npm_command|$npm_package_json|$INIT_CWD"
echo me-err >&2
exit 0
'''
root = {"name":"app","version":"1.0.0"}
def xcase(args, *, app=root, packages=None, bins=None, data=None, executable=(), **opts):
    ps = {"":app} if app is not None else {}
    ps.update(packages or {})
    tree = files(ps)
    tree.update(data or {})
    bins = {"project/node_modules/.bin/tool": TOOL} if bins is None else bins
    tree.update(bins)
    env = {"UV_THREADPOOL_SIZE":"1"}
    env.update(opts.pop("env",{}))
    links = {"home/bin/node":shutil.which("node"), "home/bin/sh":"/bin/sh"}
    links.update(opts.pop("links",{}))
    env["PATH"] = "{BASE}/home/bin"
    return Case(args, files=tree, links=links, env=env, executable=(*bins,*executable), **opts)

p={"name":"p","version":"1.0.0","bin":{"tool":"x"}}
def directory(cmd, *, source=p, **kw):
    return xcase(cmd,packages={"p":source},data={"project/p/x":TOOL.replace("cwd:", "local:")},**kw)


FLAGS = [""," --json"," --silent"," --color=always", " --ignore-scripts", " --strict-allow-scripts"]
def pair(npm,binary,isolated_env,case,i):
    npx = binary.name=="vnpx"
    return offline_pair(npm,binary,isolated_env,case,i,
                        entry="npx-cli.js" if npx else "npm-cli.js",stdin=subprocess.DEVNULL,
                        cache_label=binary.name+"-exec-raw")

def direct():
    for flags,cmd in product(FLAGS, [
            "-- tool", "-- tool --help hello", "-- tool 'a b' '' '; echo hi' '\"' --", "-c 'printf hi'",
            "-c 'exit 75'", "-c 'kill -PIPE $$'", "-c 'kill -TERM $$'", "-c 'echo hello' -- tool",
            "--call='echo hi; false'", "--script-shell=/missing-vnpm-shell -- tool", "-- tool@2",
            "-- missing", "-- app", "-- name@", "--", "-w member -- tool", "--global -- tool"]):
        yield xcase("exec"+flags+" "+cmd)
    for app,cmd in product([root, None, {}, {"name":"p"}, {"scripts":{"npx":"exit 5"}}],[
            "x -- tool", "exec -- tool --", "exec -c tool", "exec --package=x -- tool", "exec -c 'exit 3'"]):
        yield xcase(cmd,app=app)
    for program in ["some command", "foo;exit 9", "$(echo expand)", "$HOME", "`echo x`", "tool!", "a'b", '"q"',
                    "a=b", "r\ns", "%example%", "local ? *", "hi|echo", "tool&", "-w", "a^b", "名"]:
        for shell in ["sh", "/bin/bash", "cmd.exe", "pwsh"]:
            yield xcase(["exec", "--script-shell="+shell, "--",program,"a b","--version","'$",";","$(exit 9)"],
                        bins={"project/node_modules/.bin/"+program:TOOL})
    for cmd in ["exec -- tool", "exec -c tool", "exec -- app"]:
        yield xcase(cmd,app=None,data={"project/package.json":"{"})
        yield xcase(cmd,app=None)
    for child in ["exit 0","exit 7","kill -TERM $$","kill -PIPE $$","echo hi; echo err >&2"]:
        for flags in FLAGS:
            yield xcase("exec"+flags+" -- tool", bins={"project/node_modules/.bin/tool":"#!/bin/sh\n"+child+"\n"})


def local():
    tree = {"node_modules/p":p}
    for flags,spec in product(FLAGS, ["p", "p@1", "p@*", "p@^1.0.0", "p@1.0.0", "p@2", "p@latest",
                                     "p@next", "p@>=1 <2", "p@>=2", "p@~1.0.0", "p@v1.0.0"]):
        yield xcase("exec"+flags+" -- '"+spec+"' --foo bar",packages=tree)
        yield xcase("exec"+flags+" --package='"+spec+"' -- tool --foo bar",packages=tree)
    for name,bins in product(["p","@s/p"],[None,"./x",["bin/p","bin/other"],{},{"tool":"x"},
                             {"a":"x","p":"x"},{"other":"y","p":"x"},{"tool":"x","other":"z"}]):
        programs = {"project/node_modules/.bin/"+k:TOOL for k in ["p","a","tool","other"]}
        for loc in ["node_modules/"+name,"node_modules/alias","node_modules/top/node_modules/"+name]:
            packages = {loc:{**p,"name":name,"bin":bins}}
            if loc.startswith("node_modules/top/"):
                packages["node_modules/top"]=dict(root,name="top")
            yield xcase("exec -- "+name+"@1 abc",packages=packages,bins=programs)
    for flags in FLAGS:
        for expr in ["-c tool","-- tool foo","-- other","--", "-c 'exit 7'"]:
            yield xcase("exec"+flags+" --package=p "+expr,packages=tree)
        yield xcase("exec"+flags+" --package=p --package=q -- tool",
                    packages=tree|{"node_modules/q":dict(p,name="q")})


def places():
    root_bin = "project/node_modules/.bin/tool"
    global_bin = "prefix/bin/tool"
    sub_bin = "project/sub/node_modules/.bin/tool"
    for cwd,flags,loc in product(["project", "project/sub/deep"], [""," -g"," --prefix=."," --prefix=.."],[
            [root_bin],[global_bin],[root_bin,global_bin],[sub_bin,root_bin,global_bin],[sub_bin],[]]):
        yield xcase("exec"+flags+" -- tool",cwd=cwd,bins={k:TOOL.replace("cwd:",k+":") for k in loc})
    app = {**root,"workspaces":["members/*"]}
    members = {"members/aa":dict(root,name="a"),"members/bb":dict(root,name="b")}
    bins = {root_bin:TOOL, "project/members/aa/node_modules/.bin/tool":TOOL.replace("cwd:","aa:")}
    for cwd,flags,expr in product(["project","project/members/aa"],[
            ""," --workspaces"," -w a"," -w b"," --workspaces --include-workspace-root", " -w c"],[
            "-- tool --flag", "-c tool", "-c 'exit 4'", "-c 'echo a; echo b >&2'", "--package=p -- tool"]):
        yield xcase("exec"+flags+" "+expr,app=app,cwd=cwd,packages=members|{"node_modules/p":p},bins=bins)


def dirs():
    for flags,expr in product(FLAGS+[" --allow-directory=none"," --no"," --dry-run"," --package-lock-only",
            " --no-save", " --no-package-lock", " --no-bin-links", " --install-links", " --yes"],
            ["-- ./p arg", "-- file:./p", "--package=./p -- tool", "--package=./p -c tool","-- ./other"]):
        yield directory("exec"+flags+" "+expr)
    for flags,expr in product(FLAGS+[" --no", " --allow-directory=none", " --install-links"],[
            "-- app hi","-- . hi", "-- file:. hi", "--package=. -- app"]):
        yield xcase("exec"+flags+" "+expr,app={**root,"bin":"x"},data={"project/x":TOOL})
    for flags, policy in product(FLAGS+[" --dangerously-allow-all-scripts", " --allow-scripts=p",
             " --allow-scripts=file:./p", " --foreground-scripts --dangerously-allow-all-scripts"],
             [None,{"p":True},{"file:./p":True},{"file:./p":False}]):
        pkg={**p, "scripts":{"install":META,"postinstall":TRACE,"prepare":TRACE}}
        yield directory("exec"+flags+" -- ./p abc",source=pkg,app={**root,"allowScripts":policy})


def launch():
    for flags,expr in product(["","-y ","--no-install ","--ignore-existing ","-q ","--silent ",
            "--npm old --node-arg=a ", "--shell=/bin/bash ","--json ","--ignore-scripts "],[
            "tool", "tool --version", "-- tool -- --", "tool 'a b' --package=p -c test", "p@1 foo",
            "-p p -- tool abc", "-p p tool", "-c 'exit 42'", "-p ./p tool", "./p", "--version"]):
        yield xcase(flags+expr,packages={"node_modules/p":p,"p":p},data={"project/p/x":TOOL})
    for args in ["--always-spawn --ignore-existing -n test tool -n hi","--shell-auto-fallback -q tool",
                 "-p p tool --","-p=p -- tool", "-v","--help","-c 'echo ok'"]:
        yield xcase(args,packages={"node_modules/p":p})


def cases():
    yield from direct()
    yield from local()
    yield from places()
    yield from dirs()


def check_exec(npm,binary,isolated_env):
    for label,program,rows in [("npm exec",binary,list(cases())), ("npx",npm/"bin/vnpx",list(launch()))]:
        def check(item):
            i,c = item
            a,b = pair(npm,program,isolated_env,c,i)
            if a!=b:
                raise AssertionError((label,i,c,a,b))
        with ThreadPoolExecutor(max_workers=worker_count()) as workers:
            list(workers.map(check,enumerate(rows)))
        print(f"{label}: {len(rows)} CLI cases match (exit, output, files, links and modes).")
