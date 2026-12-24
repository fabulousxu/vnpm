"""libnpmexec/test/prompt.js and run-script.js with a real terminal for stdin."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import os
from pathlib import Path
import pty
import select
import shlex
import shutil
import subprocess
import tempfile

from check_cli import fixture, snapshot, worker_count
from check_exec import xcase, directory, root
from test_ports import guard


def terminal(cmd, args, cwd, env, answer):
    master, slave = pty.openpty()
    try:
        with subprocess.Popen(guard([],cmd+args),cwd=cwd,env=env,stdin=slave,
                              stdout=subprocess.PIPE,stderr=subprocess.PIPE) as child:
            try:
                prompt = bytearray()
                if answer is not None:
                    while not prompt.endswith(b"Ok to proceed? (y) "):
                        if not select.select([child.stdout],[],[],10)[0]:
                            raise TimeoutError((args,bytes(prompt)))
                        data=os.read(child.stdout.fileno(),16384)
                        if not data:
                            raise AssertionError(("missing confirmation prompt",args,bytes(prompt)))
                        prompt.extend(data)
                    os.write(master,(answer+"\n").encode())
                tail,err=child.communicate(timeout=15)
                return child.returncode,bytes(prompt)+tail,err
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()
    finally:
        os.close(master)
        os.close(slave)


def cases():
    for flags,answer in product([""," --json"," --silent"," --color=always"],[
            "yes","","Y"," y","YES pls","n","nope"," "," N", "ok","yep"]):
        yield directory("exec"+flags+" --package=./p -- tool"),answer
    for flag in ["--yes","--no"]:
        yield directory("exec "+flag+" --package=./p -c tool"),None
    for env in [{"CI":"yes"},{"CI":"true"},{"BUILD_ID":"1"},{"BUILD_NUMBER":"7"},
                {"CI_NAME":"local"},{"CI_APP_ID":"a"},{"CI_BUILD_ID":"3"},{"CI_BUILD_NUMBER":"4"},
                {"CI":"FALSE"},{"NODE":"/root/app/.heroku/node/bin/node"}]:
        yield directory("exec --package=./p -- tool",env=env),None
        yield directory("exec --package=./p -- tool",env={**env,"CI":"false"}),"n"
    # A real interactive shell is unnecessary. A successful no-op program
    # as script-shell lets us compare all interactive banners and notices.
    for flags, ws, ci in product([""," --json"," --silent"," --color=always"],[
            "", " -w x"," --workspaces"," --workspaces --include-workspace-root"], [None,"true","false"]):
        app = dict(root,workspaces=["members/*"])
        members = {"members/x":dict(root,name="x"),"members/y":dict(root,name="y")}
        yield xcase("exec"+flags+ws+" --script-shell=/bin/true",app=app,packages=members,env={"CI":ci}),None


def check_exec_tty(npm,binary,isolated_env):
    def check(item):
        i,(case,answer)=item
        results=[]
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            path=Path(tmp)/"fixture"
            for cmd in [["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary]]:
                path.mkdir()
                cwd,env=fixture(case,path,isolated_env)
                out=terminal(cmd,shlex.split(case.args),cwd,env,answer)
                results.append((*out,snapshot(path)))
                shutil.rmtree(path)
        if results[0]!=results[1]:
            raise AssertionError((i,case.args,answer,case.env,results[0][:3],results[1][:3],results[0][3],results[1][3]))
    rows=list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(rows)))
    print(f"Exec terminal: {len(rows)} prompts, CI decisions and interactive invocations match.")


def ci_servers():
    # Text only. The reference invokes new URL, without resolving any name.
    servers = ["\uFEFFhttps://GitHub.com\uFEFF", "https://GITHUB.COM.",
               "https:github.com", "http:/github.com", "http:////github.com/hello",
               "https:\\github.com\\something", "https://github.com\\",
               "ftp:github.com#/", "wss:/ghe.com", "ws:\\test.ghe.com",
               "file:///docs", "file://localhost/readme", "file://github.com/repo",
               "file://C:/repo", "file:C|/src", "file://ghe.com:2",
               "data:notes://github.com", "text:path//ghe.com", "file:/github.com",
               "example:////github.com", "example://github.com:33?q",
               "example://GITHUB.COM", "example://", "file://[::1]/",
               " https://gi\tthub.com ", "http://ghe\n.com",
               "https://gitｈub.com", "https://GitHub。CoM", "https://git%68ub.com",
               "https://%67he.com", "example://%67he.com", "https://示例.ghe.com",
               "https://example．ghe．com", "https://github.com:32323",
               "https://github.com:65536", "https://github.com:ports",
               "https://in valid/", "http://[::1", "http://[::1]:8080",
               "1https://github.com", "https://", " ////", "github.com",
               "http://github.com?x=://", "https://ghe.com#section"]
    for server, runner in product(servers, ("", "github-hosted", "self-hosted", "\ufeffgithub-hosted\u00a0", "other")):
        yield {"GITHUB_ACTIONS":"true","GITHUB_SERVER_URL":server,"RUNNER_ENVIRONMENT":runner}


def paired_vendors(npm):
    from itertools import combinations
    import json

    rows = []
    for vendor in json.loads((npm/"node_modules/ci-info/vendors.json").read_text()):
        rule = vendor["env"]
        if isinstance(rule,str):
            rows.append({rule:"1"})
        elif isinstance(rule,list):
            rows.append(dict.fromkeys(rule,"1"))
        elif "any" in rule:
            rows.append({rule["any"][0]:"1"})
        elif "env" in rule:
            rows.append({rule["env"]:"before"+rule["includes"]+"after"})
        else:
            rows.append(rule)
    # Keep both orders where two exact-value rules share the same key.
    for left, right in combinations(rows, 2):
        yield {**left, **right}
        if left.keys() & right.keys():
            yield {**right, **left}


def check_ci_info(npm,env,binary):
    import json
    from check_data import check_values

    keys={"BUILD_ID","BUILD_NUMBER","CI","CI_APP_ID","CI_BUILD_ID","CI_BUILD_NUMBER","CI_NAME",
          "CONTINUOUS_INTEGRATION","RUN_ID","FAKE","ci"}
    samples=[{},{"NODE":"/usr/app/.heroku/node/bin/node-v1"},{"NODE":"/app/.heroku/bin/node"}]
    for vendor in json.loads((npm/"node_modules/ci-info/vendors.json").read_text()):
        rule=vendor["env"]
        if isinstance(rule,str):
            keys.add(rule)
        elif isinstance(rule,list):
            keys.update(rule)
            samples.append(dict.fromkeys(rule,"true"))
        elif "any" in rule:
            keys.update(rule["any"])
        elif "env" in rule:
            samples.append({rule["env"]:rule["includes"]})
        else:
            samples.append(rule)
    samples.extend({k:v} for k,v in product(sorted(keys),["","false","true","0"]))
    samples.extend(paired_vendors(npm))
    samples.extend({**sample,"CI":"false"} for sample in samples[:])
    inputs=[json.dumps(row) for row in samples]
    check_values(npm,env,binary,"ciInfo",inputs,r"""
      const key = require.resolve("ci-info")
      const original = process.env
      const answers = inputs.map(input => {
        process.env = JSON.parse(input)
        delete require.cache[key]
        return require(key).isCI
      })
      process.env = original
      console.log(JSON.stringify(answers))
    """)
    combos = [{"GITHUB_ACTIONS":"1","GITHUB_SERVER_URL":server,"RUNNER_ENVIRONMENT":runner}
              for server in ("","  ","bad","https://github.com"," https://GitHub.com/ ",
                             "http://github.com:80/en","https://ghe.com","https://company.ghe.com",
                             "https://xghe.com","https://enterprise.invalid")
              for runner in ("","other"," github-hosted ","self-hosted")]
    combos += [{"GITHUB_ACTIONS":"true","GITLAB_CI":"true","GITHUB_SERVER_URL":"https://github.com"},
               {"GITLAB_CI":"true","CIRCLECI":"yes","CI":"woodpecker"}]
    combos.extend(ci_servers())
    check_values(npm,env,binary,"ciAgent",inputs+[json.dumps(s) for s in combos],r"""
      const original = process.env
      const ci = require.resolve("ci-info")
      const defs = require.resolve("./workspaces/config/lib/definitions/definitions.js")
      const answers = inputs.map(input => {
        process.env = JSON.parse(input)
        delete require.cache[ci]
        delete require.cache[defs]
        const info = require(ci)
        const opts = {}
        require(defs)["user-agent"].flatten("user-agent",{"user-agent":"{ci}"},opts)
        return [opts.userAgent, !!info.GITHUB_ACTIONS, !!info.GITLAB, !!info.CIRCLE]
      })
      process.env = original
      console.log(JSON.stringify(answers))
    """)
