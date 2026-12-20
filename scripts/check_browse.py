"""test/lib/commands/explore.js and edit.js including their completion fixtures.
The editor, interactive shell, nested packages and bin programs are all local.
No user's shell startup files or system editor are consulted."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_completion import candidate
from check_ls import files
from check_rebuild_scripts import pkg, META, TRACE
from offline_pair import pair


VIEW = 'printf "argument:<%s>\\n" "$@"; echo "cwd:$PWD"; echo "$npm_command|$INIT_CWD"'
BAD = "exit 79"
ROOT = {"name":"app", "version":"1.0.0", "dependencies":{"p":"1.0.0"}}
EDITOR = "home/view"
FLAGS = ["", " --json", " --color=always", " --silent", " --ignore-scripts", " --loglevel=error",
         " --strict-allow-scripts", " --foreground-scripts", " --dangerously-allow-all-scripts"]


def browse(args, *, app=None, packages=None, data=None, editor=VIEW, executable=(), **opts):
    ps = {"":app or ROOT, "node_modules/p":pkg("p",META)}
    ps.update(packages or {})
    tree = files(ps)
    tree.update(data or {})
    tree[EDITOR] = "#!/bin/sh\n"+editor+"\n"
    env = {"EDITOR":"{BASE}/"+EDITOR, "SHELL":"{BASE}/"+EDITOR, "UV_THREADPOOL_SIZE":"1"}
    env.update(opts.pop("env",{}))
    return Case(args, files=tree, env=env, executable=(EDITOR,*executable), **opts)


def exploring():
    for cmd, flag in product(["", " ''", " .", " ..", " ../..", " foo/../..", " asdf/..",
                              " /", " /p", " ../p", " ../../p", " a/../p", " ./p/", " missing"," p@1"], FLAGS[:4]):
        yield browse("explore"+cmd+flag)
    for flag, command in product(FLAGS, [
            "", " --", " -- echo hello 'several words'", " -- '  echo hi  '", " -- 'echo out; echo err >&2; exit 9'",
            " --shell='echo entered; exit 91'", " --shell='exit 7' -- ''", " --shell='kill -PIPE $$'",
            " -- 'kill -TERM $$'", " --shell='kill -TERM $$'", " -- 'kill -PIPE $$'",
            " --script-shell=/missing-vnpm-shell", " --script-shell=/missing-vnpm-shell -- echo nope",
            " -- 'echo \"$npm_lifecycle_script\"; echo \"$npm_lifecycle_event\"; echo \"$npm_command\"'",
            " -- 'echo \"$npm_package_json:$npm_package_config_a:$npm_package_bin_x\"; pwd'"]):
        child=pkg("p",BAD,events=["_explore","pre_explore","post_explore","prepare","install"],
                  config={"a":"42"},bin={"x":"tools/x"})
        yield browse("explore p"+flag+command,packages={"node_modules/p":child})
    for flag, raw in product(FLAGS[:4],["{bad","null","42","false","[]",'"invalid"', "{}", '{"scripts":null}']):
        yield browse("explore p"+flag+" -- echo ok",data={"project/node_modules/p/package.json":raw})
    for spec in ["p", "@s/p","p/node_modules/@s/p"]:
        name=spec.split("node_modules/")[-1]
        target="node_modules/"+spec
        child=pkg(name,META)
        for cmd in ["", " -- echo ok", " -- 'echo \"$PATH\"; echo \"$npm_package_json\"'"]:
            yield browse("explore "+spec+cmd,packages={target:child})
        binpath="project/"+target+"/node_modules/.bin/local-explore"
        yield browse("explore "+spec+" -- local-explore",packages={target:child},
                     data={binpath:'#!/bin/sh\n'+META+"\n"},executable=(binpath,))
    for cmd in ["explore w","explore w -- echo hi","explore w --json -- pwd","explore w --silent -- pwd"]:
        yield browse(cmd, packages={"members/w":pkg("w")},links={"project/node_modules/w":"../members/w"})


def editing():
    for cmd, flags in product(["", " p q", " p", " missing", " @s/p", " p/q", " p/node_modules/q",
                               " p/@s/q", " @s/p/@s/q", " p/q/missing", " '@s/p/dep'"], FLAGS[:4]):
        children={key:pkg(name,TRACE) for key,name in {
            "node_modules/@s/p":"@s/p", "node_modules/p/node_modules/q":"q",
            "node_modules/p/node_modules/@s/q":"@s/q",
            "node_modules/@s/p/node_modules/@s/q":"@s/q"}.items()}
        yield browse("edit"+cmd+flags, packages=children)
    for flag, policy, event in product(
            FLAGS+[" --dangerously-allow-all-scripts --foreground-scripts"," --allow-scripts=p",
                   " --strict-allow-scripts --json"," --no-bin-links"," --dry-run"],
            [None,{"p":True},{"p":False}], ["install","preinstall","postinstall"]):
        app = {**ROOT,"allowScripts":policy}
        child=pkg("p", META, bin={"local-test":"cmd.sh"})
        if event=="preinstall":
            child["scripts"][event]=TRACE+"; echo err >&2; exit 6"
        if event=="postinstall":
            child["scripts"][event]=TRACE+"; echo out; kill -PIPE $$"
        yield browse("edit p"+flag,app=app,packages={"node_modules/p":child},
                     data={"project/node_modules/p/cmd.sh":"#!/bin/sh\r\nexit 0\n"})
    for flags, editor in product([""," --ignore-scripts"," --json"," --silent"," --strict-allow-scripts",
                                  " --dangerously-allow-all-scripts"], [
            VIEW+"; echo closed >&2; exit 13", VIEW+"; kill -TERM $$", VIEW+"; exit 0"]):
        yield browse("edit p"+flags,editor=editor)
    for editor in ["{BASE}/home/view --flag", "{BASE}/home/view -b    --wait", "{BASE}/home/view 'unquoted argument'",
                   "{BASE}/home/view --flag=this;echo", "/no-such-vnpm-editor"]:
        for flags in [""," --json"," --color=always"]:
            yield browse("edit p"+flags,env={"EDITOR":editor})
    for cmd, policy in product(["edit p", "edit p --ignore-scripts", "edit p --foreground-scripts",
                               "edit p --strict-allow-scripts", "edit p --dangerously-allow-all-scripts"],
                              [None,{"p":True},{"p":False}]):
        edited=pkg("p",META,events=["install"])
        editor=VIEW+"; echo '"+json.dumps(edited)+"' > \"$1/package.json\""
        yield browse(cmd,app={**ROOT,"allowScripts":policy},editor=editor,packages={"node_modules/p":pkg("p",BAD)})
        yield browse(cmd,app={**ROOT,"allowScripts":policy},editor=editor,
                     packages={"node_modules/p":{"name":"p","version":"1.0.0"}})
        yield browse(cmd,app={**ROOT,"allowScripts":policy},editor=VIEW+"; echo '{bad' > \"$1/package.json\"")
        yield browse(cmd,app={**ROOT,"allowScripts":policy},editor=VIEW+"; echo '"+json.dumps(
                     {**ROOT,"allowScripts":{"p":True}})+"' > package.json")


def shared():
    for cmd in ["explore p","edit p"]:
        for flags in [" --workspaces"," -w a"," --global", " --global --ignore-scripts"," --global --json",
                      " --global --allow-scripts=p", " --global --dangerously-allow-all-scripts"]:
            app={**ROOT, "workspaces":["members/*"]}
            yield browse(cmd+flags,app=app,packages={"members/a":pkg("a")},
                         data={"prefix/lib/node_modules/p/package.json":json.dumps(pkg("p",META))})
        yield browse(cmd,app={**ROOT,"workspaces":["members/*"]},packages={"members/a":pkg("a")},cwd="project/members/a")
        yield browse(cmd+" --global")
        yield browse(cmd+" --json --global")


def completion():
    local = {"project/node_modules/"+key:"x" for key in [
        "foo/pkg","bar/pkg","@scope/a/package.json","@scope/.local/test",".bin/f",".package-lock.json",
        "name\\path","space here","other/.bin/foo","other/node_modules/hide/data"]}
    system = {"prefix/lib/node_modules/"+key:"x" for key in ["foo/pkg","other","@remote/g/pkg","z/pkg"]}
    for command,frag in product(["edit","explore","uninstall","rm"],[
            "", "f", "@", ".","@scope/", "foo ", "foo b", "foo foo ", " --", "--global ", "-g ", "-- f"]):
        yield candidate(["npm",command,*frag.split(" ")],files=local|system)
    for command,flags,data in product(["edit","explore","rm"], ["--global","-g","--location=global","--no-global"],
            [local|system, local, system, local|system|{"project/node_modules/@broken":"file"}, {}]):
        yield candidate(["npm",flags,command,""],files=data)
    for command,data in product(["edit","explore","uninstall"],[local,system,{},local|system|{"prefix/lib/node_modules/@b":"x"}]):
        yield candidate(["npm",command,""],files=data,fish=True)


def cases():
    yield from exploring()
    yield from editing()
    yield from shared()
    yield from completion()

def guarded():
    children = {"node_modules/p/node_modules/q":pkg("q")}
    for name in ["", ".", "..", "../p", "p/..", "p/../q"]:
        yield browse(["edit",name,"--ignore-scripts"], editor="echo entered", packages=children)


def check_browse(npm,binary,isolated_env):
    standard = list(cases())
    refusals = list(guarded())
    reference, local = pair(npm,binary,isolated_env,browse("edit --ignore-scripts"),"usage")
    if reference != local or reference[0] != 1 or b"EUSAGE" not in local[2]:
        raise AssertionError(("edit usage",reference,local))

    def check(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,i)
        if i < len(standard):
            if a != b:
                raise AssertionError(("explore/edit",i,c,a,b))
            return
        if (a[:3] != (0,b"entered\nrebuilt dependencies successfully\n",b"") or
                b[:3] != reference[:3] or a[3] != b[3]):
            raise AssertionError(("editor path guard",i,c,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check, enumerate(standard+refusals)))
    print(f"Explore and edit: {len(standard)+1} CLI cases match, {len(refusals)} editor path guards verified.")
