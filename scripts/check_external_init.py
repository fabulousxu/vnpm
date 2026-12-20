"""test/lib/commands/init.js create-initializer branch, argv, policy and workspaces."""

from concurrent.futures import ThreadPoolExecutor
from check_cli import worker_count
from check_exec_sources import tar_response
from check_registry_cli import check_registry_cases
from check_exec import xcase, root, TOOL, pair
from itertools import product
create={"name":"create-foo","version":"1.0.0","bin":{"custom":"x"}}
program=TOOL.replace("exit 0",'echo "private:${npm_config_init_private-unset}|cmd:$npm_command|ws:${npm_config_workspace-unset}"')
def create_case(cmd,*,app=root,source=create,script=program,packages=None,bins=None,data=None,**kw):
    members={"node_modules/"+source["name"]:source} if source else {}
    members.update(packages or {})
    bins={"project/node_modules/.bin/custom":script} if bins is None else bins
    return xcase(cmd,app=app,packages=members,bins=bins,data=data,**kw)

WRITE = program+'''
name=${PWD##*/}
printf '{"name":"%s","version":"2.0.0"}\\n' "$name" > package.json
'''
PARTIAL = program+'''
echo "attempt" >> attempts
if [ "${PWD##*/}" = second ]; then exit 17; fi
printf '{"name":"%s","version":"2.0.0"}\\n' "${PWD##*/}" > package.json
'''
FLAGS = ["", " --yes", " --no", " --json", " --silent"," --color=always", " --ignore-scripts",
         " --strict-allow-scripts", " --allow-scripts=create-foo", " --init-private"," --no-init-private"]


def installed():
    for flags, name in product(FLAGS,["foo","foo@1","foo@2","foo@1.0.0","foo@^1.0.0","foo@latest","foo@next",
                                      "@scope","@scope@1","@scope/foo","@scope/foo@1","@scope/foo@next"]):
        pkg = "@scope/create-foo" if "/" in name else "@scope/create" if name.startswith("@") else "create-foo"
        yield create_case("init "+name+flags+" -- abc 'a b' --no --version --tool '$(echo y)'",source={**create,"name":pkg})
    for flags,script in product(FLAGS[:7],[
            program+"\nexit 17\n", program+"\nkill -TERM $$\n", program+"\nkill -PIPE $$\n",
            WRITE, "echo hi; echo error >&2; exit 0", "echo 'child failed' >&2; exit 2"]):
        yield create_case("init foo"+flags,script="#!/bin/sh\n"+script)
    for cmd in ["create foo", "init foo -c 'echo hi'","init foo --package=p","init foo --packages=p",
             "init foo --script-shell=/no-vnpm-shell","init --global foo","init --prefix=sub foo",
             "init foo --init-author-name=A --init-license=MIT", "init foo -- --init-private"]:
        for app in [root,None]:
            yield create_case(cmd,app=app)
    for flags,option in product([""," --init-private"," --no-init-private"],[None,"true","false"]):
        data = {} if option is None else {"project/.npmrc":"init-private="+option+"\n"}
        yield create_case("init foo"+flags,data=data)
    for bins in [{},{"other":"y","custom":"x"},{"custom":"x","a":"x"},{"custom":"x","create-foo":"q"}]:
        yield create_case("init foo",source={**create,"bin":bins})
    yield create_case("init foo",source=None,bins={"project/node_modules/.bin/create-foo@*":program})
    yield create_case("init foo",source=None,bins={"prefix/bin/create-foo@*":program})


def workspaces():
    for flags,script in product(FLAGS[:6]+FLAGS[-2:],[program,WRITE,PARTIAL]):
        for args in ["--workspaces", "-w first", "-w first -w second -w third", "-w members/one -w members/two",
                     "--workspaces --include-workspace-root", "-w first --include-workspace-root", "-w .",
                     "-w first --no-workspaces-update"]:
            yield create_case("init foo "+args+flags+" -- --label local",script=script)
    for flags, app in product([""," --json"," --silent"],[root,None,{**root,"workspaces":["members/*"]}]):
        for args in ["-w first", "-w members/a", "-w members/a --include-workspace-root"]:
            yield create_case("init foo "+args+flags,app=app,script=program)
            yield create_case("init foo "+args+flags,app=app,script=WRITE)
            yield create_case("init ./invalid "+args+flags,app=app,script=WRITE)
    for path in ["project","project/members/current","project/members/current/sub"]:
        for flags in [""," --workspaces"," -w members/other", " -w members/new"," --include-workspace-root"]:
            yield create_case("init foo"+flags,app={**root,"workspaces":["members/*"]},
                              packages={"members/current":dict(root,name="current")},cwd=path,script=WRITE)


def initializer(pkg,script):
    respond = tar_response(pkg,script)
    def serve(base,method,path,headers,body):
        reply = respond(base,method,path,headers,body)
        if not path.endswith(".tgz"):
            name = pkg["name"]
            bare = name.split("/")[-1]
            data = reply.body["versions"]["1.0.0"]
            data["dist"]["tarball"]=base+name+"/-/"+bare+"-1.0.0.tgz"
        return reply
    return serve


def from_registry():
    for flags,expr in product(FLAGS+[" --dangerously-allow-all-scripts"," --dry-run"," --package-lock-only"],[
            "foo","foo@1","foo@2","@s","@s/foo@1","foo -w a -w b","foo --workspaces"]):
        name = "@s/create-foo" if "/" in expr else "@s/create" if expr.startswith("@") else "create-foo"
        pkg = {**create,"name":name}
        yield create_case("init "+expr+flags+" --no-audit -- a b --created",source=None,bins={}),initializer(pkg,WRITE)
    for flags,app in product([""," --allow-scripts=create-foo"," --strict-allow-scripts",
                              " --allow-scripts=create-foo --strict-allow-scripts"," --dangerously-allow-all-scripts"],
                             [root, {**root,"allowScripts":{"create-foo":True}}]):
        pkg = {**create,"scripts":{"postinstall":'echo created > postinstall'}}
        yield create_case("init foo --no-audit"+flags,app=app,source=None,bins={}),initializer(pkg,program)


def cases():
    yield from installed()
    yield from workspaces()


def check_external_init(npm,binary,isolated_env):
    def check(item):
        i,c=item
        a,b=pair(npm,binary,isolated_env,c,"init-"+str(i))
        if a!=b:
            raise AssertionError(("external init",i,c,a,b))
    rows=list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(rows)))
    print(f"External init: {len(rows)} CLI cases match (argv, exit, streams and workspace writes).")
    check_registry_cases("external_init",list(from_registry()),npm,binary,isolated_env)
