"""Controlled equivalents of test/lib/commands/run.js, lifecycle-cmd.js
and test/lib/commands/{start,stop,test,restart}.js, with outbound TCP denied."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json

from check_cli import Case, worker_count
from check_completion import candidate
from check_ls import files
from check_pkg import project
from offline_pair import pair


RECORD = ('printf "%s %s %s %s\\n" "$npm_command" "$npm_package_name" "$npm_lifecycle_event" "$PWD"'
          ' >> order; echo "$npm_lifecycle_event"; echo err-$npm_lifecycle_event >&2')
SCRIPTS = {"build":"echo build", "pretest":RECORD, "test":RECORD+'; printf "<%s>\\n"',
           "posttest":RECORD, "empty":"", "fail":"exit 7", "pack:all":"echo one\necho two"}


def app(scripts, name="example"):
    return {"name":name, "version":"1.2.3", "scripts":scripts, "bin":{"build-it":"bin.js"},
            "config":{"x":"demo","y":[1,False]}, "engines":{"node":">=18"}}


def workspace():
    return files({
        "": {**app(SCRIPTS, "root"), "workspaces":["pkgs/*"]},
        "pkgs/a": app(SCRIPTS, "aa"),
        "pkgs/b": {"name":"@s/b", "scripts":{"test":"exit 8","start":"echo start","fail":"exit 9"}},
        "pkgs/c": {"name":"cc"},
    })


def listings():
    for scripts, flag in product(
            [SCRIPTS, {}, {"test":"echo one"}, {"z":"echo ok  ", "a":"X"}, None, False, 4,
             {"foo":{}, "test":True, "bar":None, "valid":"echo val"}, ["echo hi", 4, "bye"],
             {"__proto__":"echo a", "constructor":"echo b", "1":"echo 1", "10":"echo 10","2":"two"},
             {"0":"first","2":"third","other":"job"}, {"error":"echo error","test":"ok"}],
            ["", "--json", "--silent", "--loglevel=warn --json", "--parseable", "--color=always"]):
        yield Case("run "+flag,files=project(app(scripts)))
    for value, flag in product([{}, {"name":"demo"}, {"version":"1.0.0"}, {"name":None}, {"name":""}],
                               ["", "--color=always", "--json"]):
        yield Case("run "+flag, files=project({**value,"scripts":{"env":"printenv","prepublishOnly":"echo hi"}}))
    for options, flag in product(["--workspaces", "-w aa", "-w pkgs", "-w @s/b -w aa", "-w cc",
                                  "--workspaces --include-workspace-root","-w missing","--no-workspaces"],
                                 ["", "--color=always","--json","--parseable","--silent","--silent --json"]):
        yield Case("run-script "+options+" "+flag,files=workspace())
    # test/lib/commands/run.js: select one package by path and distinguish
    # unmatched filters from an explicit request in a project without members.
    yield Case("run -w ./pkgs/a", files=workspace())
    yield Case("run -w foo -w bar", files=workspace())
    yield Case("run --workspaces", files=project({"name": "foo", "version": "1.0.0"}))


def scripts():
    data = project(app(SCRIPTS))
    for name, flag in product(["run test", "test", "t", "run build", "run empty", "run fail", "run pack:all"],
                              ["", "--ignore-scripts", "--silent", "--json", "--if-present", "--loglevel=warn",
                               "--color=always", "--script-shell=/bin/bash", "--script-shell=no-such-vnpm-shell",
                               "--dry-run", "--no-foreground-scripts"]):
        yield Case(name+" "+flag, files=data)
    for cmd in ["run test", "test", "run-script test", "test --ignore-scripts"]:
        args = ["a", "a b", "a'b", "a\"b", "", "x; echo separate", "$HOME", "中文", "--test", "--", "*", "x\ny"]
        yield Case([*cmd.split(),"--",*args], files=data)
    for event, value in product(["pretest","test","posttest"],
                                ["exit 3", "", "  ", "exit 127", "exit 143", False, None, 17]):
        yield Case("test --json -- hello", files=project(app({**SCRIPTS,event:value})))
    for event in ["start","stop","restart","test","build"]:
        hooks = {key:RECORD for key in ["pre"+event,event,"post"+event]}
        cmd = "run build" if event=="build" else event
        for flags in ["", "--ignore-scripts", "--silent", "--json"]:
            yield Case(cmd+" "+flags+" -- abc", files=project(app(hooks)))
    for cmd in ["run missing", "run buid", "run build-it", "start", "stop", "test", "run __proto__",
                "run constructor", "run 'two words'", "run env", "restart"]:
        for flags in ["", "--json","--if-present"]:
            yield Case(cmd+" "+flags, files=project(app(None)))
            if cmd not in ["run env","restart"]:
                yield Case(cmd+" "+flags, files=project(app({"build":"echo build"})))
    for raw, cmd in product([None,"bad","null","{}","false","[]",'{"scripts":"x"}','"hello"',"2","true"],
                             ["run", "run --json", "run foo --json", "test --if-present"]):
        yield Case(cmd, files={"project/package.json":raw} if raw is not None else {})
    yield Case("start",files={**project(app({})),"project/server.js":'throw Error("must not run")'})
    yield Case("test",files=project(app({"pretest":"exit 12", "posttest":"exit 13"})))
    for event in ["env","restart","constructor","__proto__","toString"]:
        yield Case("run "+event,files=project(app({event:"echo custom"})))


def members():
    for args, flag in product(["test", "test --if-present", "run fail", "run missing","run build", "start"],
                              ["--workspaces", "-w aa", "-w @s/b", "-w cc", "--workspaces --json",
                               "--workspaces --silent", "--workspaces --ignore-scripts", "--workspaces --color=always",
                               "--workspaces --include-workspace-root", "-w aa --script-shell=no-such-vnpm-shell",
                               "-w @s/b -w aa","-w aa -w cc"]):
        yield Case(args+" "+flag, files=workspace())
    for args in ["test", "run", "run build --json", "run fail", "run missing", "start --if-present"]:
        yield Case(args, files=workspace(), cwd="project/pkgs/a")


def environment():
    keys = ["npm_lifecycle_script","npm_lifecycle_event","npm_command","npm_package_name","npm_package_version",
            "npm_package_config_x", "npm_package_config_y_0", "npm_package_config_y_1",
            "npm_package_engines_node","npm_package_scripts_test","npm_package_json","npm_config_node_gyp",
            "INIT_CWD", "NODE_ENV", "NODE","HOME","PWD","PATH","npm_config_user_agent"]
    inspect = 'test -x "$npm_execpath" || exit 11; printf "%s\\n" ' + " ".join(
        '"${' + key + '-<absent>}"' for key in keys)
    for name, flag in product(["test", "run test", "start", "run task"],
                              ["", "--node-gyp=custom", "--omit=dev", "--ignore-scripts", "--script-shell=/bin/bash"]):
        pkg = app(dict.fromkeys(["test","start","task"],inspect))
        yield Case(name+" "+flag, files=project(pkg), cwd="project/nested")
    # A fake env prints selected variables without leaking the host's environment.
    path = "project/node_modules/.bin/env"
    for scripts in [{}, {"env":""}, {"env":"echo custom"}, {"preenv":"echo before","postenv":"echo after"}]:
        yield Case("run env",files={**project(app(scripts)),path:"#!/bin/sh\n"+inspect+"\n"},executable=(path,))
    data = workspace()
    for directory in ["project","project/pkgs/a"]:
        path = directory+"/node_modules/.bin/local-test"
        outer = "project/node_modules/.bin/local-test"
        scripts = {outer:"#!/bin/sh\necho root\n", path:"#!/bin/sh\necho from-"+directory+"\n"}
        child = {"project/pkgs/a/package.json":json.dumps(app({"test":"local-test"},"aa"))}
        yield Case("test -w aa",files={**data,**child,**scripts},executable=tuple(scripts))


# lib/commands/run.js passes the validated node-gyp path to run-script.
# The fixture only prints selected variables with a shell builtin.
def config_environment():
    keys=("npm_config_before", "npm_config_depth", "npm_config_audit", "npm_config_fund",
          "npm_config_yes", "npm_config_tag", "npm_config_omit", "npm_config_unicode",
          "npm_config_node_options", "npm_config_node_gyp", "npm_config_editor", "EDITOR", "NODE_OPTIONS")
    display = 'printf "<%s>\\n" ' + " ".join('"${' + key + '-absent}"' for key in keys)
    for key, value in (("before","2023-05-01"), ("depth","2"), ("audit","true"), ("fund","true"),
                       ("yes","false"), ("tag","latest"), ("omit","dev"), ("unicode","false"),
                       ("node-options","--no-warnings"), ("node-gyp","./local"), ("editor","vi")):
        for raw in (f"{key}[]={value}\n", f"{key}[]=false\n{key}[]=null\n", f"{key}='[]'\n",
                    f"{key}='[null]'\n", f"{key}[]={value}\n{key}[]=./two\n",
                    f"""{key}='[["a",1],["b",false],null,{{"x":1}}]'\n"""):
            for args in ([], [f"--{key}={value}"]):
                files = {**project(app({"readconfig": display})), "project/.npmrc":raw}
                yield Case(["run", "readconfig", "--silent", *args], files=files)


def restarts():
    # The reference child must also be the exported copy. npm_execpath is
    # absolute and points at the launcher of that side of the comparison.
    path = "project/node_modules/.bin/npm"
    wrapper = '#!/bin/sh\nexec "$npm_execpath" "$@"\n'
    for scripts, flags in product([{}, {"start":RECORD}, {"stop":RECORD,"start":RECORD},
                                    {"stop":"exit 6","start":RECORD}, {"stop":RECORD,"start":"exit 12"},
                                    {"prerestart":RECORD,"start":RECORD,"postrestart":RECORD}],
                                   ["", "--silent", "--ignore-scripts", "--json", "-- a b"]):
        yield Case("restart "+flags, files={**project(app(scripts)),path:wrapper}, executable=(path,))


def ci_environment():
    data = project(app({"ci-agent":'printf "<%s>\\n" "$npm_config_user_agent"'}))
    for env in [{"GITHUB_ACTIONS":"1","GITHUB_SERVER_URL":"https://github.com",
                 "RUNNER_ENVIRONMENT":"github-hosted"},{"CIRCLECI":"true"},{"GITLAB_CI":"true"},
                {"CI":"false","GITHUB_ACTIONS":"true"},{"CI":"true"},{"CI":"woodpecker"},
                {"GITLAB_CI":"true","GITHUB_ACTIONS":"true","GITHUB_SERVER_URL":"https://acme.ghe.com"},
                {"BUILD_ID":"x","JENKINS_URL":"https://example.invalid"},{"TF_BUILD":"1"}]:
        for flags in ("","--silent","--user-agent='⟦{CI}⟧ {ci}'"):
            yield Case("run ci-agent "+flags,files=data,env=env)
    for server, runner in product(
            ["\uFEFFhttps://GitHub.com\uFEFF", "wss:/ghe.com", "file://localhost/readme",
             "data:notes://github.com", "http://ghe\n.com", "https://GitHub。CoM",
             "https://git%68ub.com", "https://example．ghe．com", "http://[::1"],
            ["github-hosted", " self-hosted "]):
        env = {"GITHUB_ACTIONS":"true", "GITHUB_SERVER_URL":server, "RUNNER_ENVIRONMENT":runner}
        yield Case("run ci-agent --user-agent='⟦{CI}⟧ {ci}'", files=data, env=env)


def agent_dollar_cases():
    # A shell builtin prints the resulting value without evaluating the input strings.
    files = {"project/package.json":json.dumps({"name":"agent","version":"1.0.0",
        "scripts":{"probe":'printf "%s\\n" "$npm_config_user_agent" "$npm_config_npm_version"'}})}
    versions = ["1.2", "$$", "$&", "$1", "$0", "$?", "abc$&end", "$`", "$'", "$`/$&/$'",
                "$$$&", "$&/{platform}", "$$$&$`$'", "中文🍋/$&/$'", "{node-version}", "{arch}", "{$$}", ""]
    for template in ["foo/{npm-version}/end", "a{NPM-VERSION}b{npm-VERSION}c",
                     "{node-version}{{npm-version}}/{arch}/{ci}", "{npm-version}{platform}", "{incomplete"]:
        for version in versions:
            yield Case(["run","probe","--silent","--user-agent="+template,"--npm-version="+version], files=files)
            yield Case(["run","probe","--silent"],files=files,
                       env={"npm_config_user_agent":template,"npm_config_npm_version":version})
            yield Case(["run","probe","--silent"],files={**files,"project/.npmrc":
                       "user-agent="+template+"\nnpm-version="+version+"\n"})


def completion_cases():
    # test/lib/commands/run.js "completion" and "workspaces > completion".
    prefix = ["npm", "run"]
    scripts = {"scripts": {"hello": "echo hello", "world": "echo world"}}
    yield candidate([*prefix, "x", ""])
    yield candidate([*prefix, "x", ""], files=project(scripts))
    yield candidate([*prefix, ""])
    yield candidate([*prefix, ""], files=project({}))
    for fish in [False, True]:
        yield candidate([*prefix, ""], files=project(scripts), fish=fish)
    members = files({
        "": {"name": "x", "workspaces": ["packages/*"]},
        "packages/a": {"name": "a", "scripts": {"glorp": "echo a"}},
        "packages/c": {"name": "c", "version": "1.0.0",
                       "scripts": {"test": "exit 0", "posttest": "echo posttest", "lorem": "echo c lorem"}},
    })
    root = candidate([*prefix, ""], files=members)
    yield root
    yield replace(root, cwd="project/packages/c")


def cases():
    yield from agent_dollar_cases()
    yield from ci_environment()
    yield from listings()
    yield from scripts()
    yield from members()
    yield from environment()
    yield from restarts()
    yield from config_environment()
    yield from completion_cases()


def check_run(npm,binary,isolated_env):
    if len(list(config_environment())) != 132:
        raise AssertionError("incomplete configuration script coverage")
    examples = list(cases())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,i)
        if a!=b:
            raise AssertionError((i,c,a,b))
        if c.args=="restart" and c.files.get("project/node_modules/.bin/npm") and b"Permission denied" in a[2]:
            raise AssertionError(("reference launcher not executable",c,a))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(examples)))
    print(f"Run and lifecycle: {len(examples)} CLI cases match (exit, streams, files and event order).")
