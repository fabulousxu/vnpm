"""Differential checks for workspaces/config/lib/set-envs.js."""

import json
from pathlib import Path
import shlex
import shutil
import tempfile

from check_data import check_values
from check_env_views import check_views
from check_config_windows import check_windows_paths, check_windows_fields, check_windows_parents, check_windows_drives


def executable_paths(cwd):
    from itertools import product

    origins = ["", "/", "//", "///", "relative/", "./", "../x/", "pkg/./",
               "pkg/../", "/usr//lib/", " /a/", "${ROOT}/", "~/", "/📁/工具/"]
    middle = ["", ".", "..", "bin", "bin/..", "node env", "x///y", r"a\b"]
    tails = ["", "/", "//", "/node", "///node", "/./node/", "/../node//", "/😀"]
    names = sorted({a+b+c for a,b,c in product(origins,middle,tails)})
    for platform, node, dest in product(("linux","win32"), names, ("", "/stage", "rel/../root", "//")):
        env = {"HOME":"/home/u", "ROOT":"prefix/../resolved", "DESTDIR":dest}
        yield json.dumps([str(cwd), platform, node, env])


def posix_parents():
    from itertools import product

    for width in range(9):
        for chars in product("/.a", repeat=width):
            yield "".join(chars)
    for base, value, trailing in product(
        ["", "/", "//", "///", "ab/", "../", "/root//.", "~~/"],
        ["x\\y", "é", "\n", " ", "a/b", "../📁", "α/...", "///🍋", "/中间//目录"],
        ["", "/", "///", "//node///"],
    ):
        yield base + value + trailing


def check_posix_parents(npm, env, binary):
    check_values(npm, env, binary, "posixParents", list(posix_parents()), """
      const {dirname} = require("node:path").posix
      console.log(JSON.stringify(inputs.map(path => [dirname(path), dirname(dirname(path))])))
    """, deny_tcp=True)


def check_default_paths(npm, env, binary):
    # config/test/index.js "finding the global prefix" and parse-field.js.
    # Node's resolver belongs to the host even when Config.platform is overridden.
    from itertools import product
    prefixes = [None, "", "./x/../pkg", "../../relative", "/opt//pkg", "~", "~/d", r"~\d",
                "~//other", " \t~/spaces  ", "${HOME}/d", "${STAGE}/dir", "null", "undefined"]
    dests = [None, "", "/sysroot", "../../rel", "~/stage", r"~\stage", "./a/../../../b/",
             "${STAGE}/../build", "unused/${MISSING?}/dist", "relative/./pkg", "/../parent/../../deep"]
    homes = ["/home/user", "relative/home", ".."]
    nodes = ["/bin/node", "/node", "/deep path/dir/node", "/usr/bin/node"]
    inputs = []
    for platform, node, home, supplied, dest in product(("linux", "win32"), nodes, homes, prefixes, dests):
        settings = {"HOME": home, "STAGE": "dir/root"}
        if supplied is not None:
            settings["PREFIX"] = supplied
        if dest is not None:
            settings["DESTDIR"] = dest
        inputs.append(json.dumps([str(npm), platform, node, settings]))

    inputs.extend(executable_paths(npm))
    check_values(npm, env, binary, "defaultPaths", inputs, """
      const Config = require('@npmcli/config')
      const definitions = require('@npmcli/config/lib/definitions')
      console.log(JSON.stringify(inputs.map(row => {
        const [cwd, platform, execPath, env] = JSON.parse(row)
        const c = new Config({...definitions, cwd, npmPath: cwd, platform, execPath, env})
        c.loadDefaults()
        const d = c.data.get('default').data
        return [c.globalPrefix, d.prefix, d.globalconfig, d['global-ignore-file']]
      })))
    """, deny_tcp=True)


def check_agent_templates(npm, env, binary):
    import subprocess
    from itertools import product
    from test_ports import guard

    node = ["node", "--no-global-search-paths", "-p",
            "JSON.stringify([process.version, process.platform, process.arch])"]
    facts = json.loads(subprocess.check_output(guard([], node), cwd=npm, env=env, timeout=30))
    templates = ["{npm-version}", "a{NpM-vErSiOn}b{npm-version}c", "{{npm-version}}",
                 "x/{node-version}/{npm-version}/{arch}/{ci}", "🚀{NPM-VERSION}/💡",
                 "{npm-version}{npm-version}{workspaces}", " {{arch}{npm-version} {unfinished "]
    values = ["".join(chars) for width in range(4) for chars in product("$&`'1{x", repeat=width)]
    values.extend(["$<abc>", "$0$1$$$'&", "$$${arch}", "$`$&$'", "a{ci}/{arch}/{node-version}"])
    inputs = [json.dumps([template, version, ws, *facts])
              for template, version, ws in product(templates, values, [False,True])]
    check_values(npm, env, binary, "agentTemplates", inputs, """
      const {definitions} = require('@npmcli/config/lib/definitions')
      console.log(JSON.stringify(inputs.map(row => {
        const [value, version, workspaces] = JSON.parse(row)
        const raw = {'user-agent': value, 'npm-version': version, workspaces}
        const flat = {}
        definitions['user-agent'].flatten('user-agent', raw, flat)
        if (flat.userAgent !== process.env.npm_config_user_agent || raw['user-agent'] !== value)
          throw new Error('unexpected agent side effect')
        return flat.userAgent
      })))
    """, deny_tcp=True)


def check_env(npm, env, binary):
    check_agent_templates(npm, env, binary)
    check_windows_paths(npm, env, binary)
    check_posix_parents(npm, env, binary)
    check_windows_fields(npm, env, binary)
    check_windows_parents(npm, env, binary)
    check_windows_drives(npm, env, binary)
    check_default_paths(npm, env, binary)
    check_views(npm, env, binary)
    node = str(Path(shutil.which("node", path=env["PATH"])).resolve())
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="env-") as temp:
        cases = []

        def add(args="", extra=None, rc=""):
            path = Path(temp) / str(len(cases))
            path.mkdir()
            (path / "package.json").write_text("{}")
            if rc:
                (path / ".npmrc").write_text(rc)
            base = {**env, **(extra or {})}
            cases.append(json.dumps({"root": str(npm), "cwd": str(path), "node": node,
                                     "env": base, "args": shlex.split(args)}))

        # RFC 90: env already set, env overridden to default, and non-default CLI.
        for arg in ["", "--no-audit", "--audit", "--no-fund", "--fund", "--force", "--no-force",
                    "--loglevel=notice", "--loglevel=warn", "--tag=beta", "--tag=latest", "--no-global",
                    "--user-agent=custom", "--json", "--no-json", "--registry=https://example.test/"]:
            for setting in [{}, {"npm_config_audit": "false", "npm_config_tag": "next",
                                  "npm_config_loglevel": "warn", "npm_config_json": "true"},
                            {"NPM_CONFIG_FUND": "false", "npm_config_force": "true",
                             "npm_config_tag": "latest", "npm_config_json": "false"}]:
                add(arg, setting)
        for arg in ["--scope=mine", "--save-prefix=~", "--node-options=--no-warnings",
                    "--editor=nano", "--prefix=./local", "--no-git-tag-version", "--include=prod --omit=dev",
                    "--omit=dev --omit=optional", "--include=dev --omit=dev", "--omit=peer --omit=peer",
                    "--workspaces --include-workspace-root", "--workspace=a --workspace=b", "--if-present",
                    "--allow-scripts=none", "--min-release-age=12", "--min-release-age-exclude=foo",
                    "--legacy-bundling", "--production", "--cache-min=12", "--init-author-name=Me",
                    "--progress", "--global", "--ignore-scripts", "--script-shell=/bin/sh",
                    "--before=2020-01-01", "--unknown=value", "--noproxy=a --noproxy=b",
                    "--save=false", "--color=always", "--fetch-retries=4"]:
            add(arg)
        for rc in ["tag=beta\nsave=false\nfund=false\n", "scope=mine\njson=true\n",
                   "@demo:registry=https://example.test/\n//example.test/:_authToken=fixture\n",
                   "_secret=not-a-real-secret\nunknown=example\n", "omit[]=dev\nomit[]=optional\n",
                   "workspaces=true\ninclude-workspace-root=true\n", "editor=code\nnode-options=--no-warnings\n"]:
            for arg in ["", "--no-json --tag=latest", "--json --fund"]:
                add(arg, rc=rc)

        # Section objects are not exported. Arrays use double line breaks, including nested values.
        for rc in [
            "tag[]=a\ntag=b\n", "tag[]=\n", "tag='[1,2,null,false]'\n",
            """tag='["a",["b",true],{"id":1}]'\n""",
            "ca[]=first\nca=second\n", 'ca="a\\n\\nb"\n', "ca=true\n", "ca='[1,null]'\n",
            "[tag]\nx=one\n", "[tools]\ny=two\n[tools.z]\nt=true\n", """tools='{"name":"v"}'\n""",
            "a[]=first\n[a]\n3=z\n", "a[]=one\n[a.3.x]\ny=z\n", "tag='[]'\n",
            "tag=\u00a0hello\u2003\n", "\ufefftag=first\ncolor=true\ntag=final\n",
            "tag[]=${SAMPLE}\ntag[]=${SECOND}\n", "ca[]=${SAMPLE}\nca[]=${SECOND}\n",
            "${OPTION}[]=left\ntag[]=right\n", "tag[]=first\n${OPTION}[]=second\n",
        ]:
            for arg in ("", "--tag=latest", "--tag=overridden"):
                add(arg, {"SAMPLE": "one", "SECOND": "two", "OPTION": "tag"}, rc)

        for args, extra, rc in [
            ("", {}, "before=2020-01-01\n"),
            ("--before=2020-01-01", {"npm_config_before": "2021-01-01"}, ""),
            ("--no-before", {"npm_config_before": "2021-01-01"}, ""),
            ("--omit=optional", {"npm_config_omit": "peer\n\ndev"}, ""),
            ("", {"npm_config_omit": "peer\n\ndev"}, ""),
            ("--prefix=./fake", {"NPM_CONFIG_PREFIX": "./nonexistent"}, ""),
            ("--userconfig=./alt", {}, "registry=https://example.test/\n"),
            ("--include=dev", {"NODE_ENV": "production"}, ""),
            ("--omit=dev", {"NODE_ENV": "production"}, ""),
            ("--editor=vi", {"VISUAL": "code"}, ""), ("", {"SHELL": "/bin/bash"}, ""),
            ("--node-gyp=custom", {}, ""), ("--ignore-scripts", {"EDITOR": "code"}, ""),
            ("--registry=https://example.invalid/", {}, "cache=./cache\n"),
            ("--no-workspaces", {"npm_config_workspace": "foo"}, ""),
            ("--no-optional", {}, "production=true\n"), ("--no-color", {}, ""),
        ]:
            add(args, extra, rc)

        check_values(npm, env, binary, "env", cases, """
          const Config = require('@npmcli/config')
          // Several defaults read process.env when the definitions module loads.
          const dynamic = ['EDITOR','VISUAL','NODE_ENV','SHELL']
          const entry = require.resolve('@npmcli/config/lib/definitions')
          const source = require.resolve('@npmcli/config/lib/definitions/definitions.js')
          let definitions, last
          ;(async () => {
            const out = []
            for (const row of inputs) {
              const {root,cwd,env,args} = JSON.parse(row)
              const signature = JSON.stringify(dynamic.map(k => env[k]))
              if (last !== signature) {
                for (const key of dynamic) {
                  if (env[key] === undefined) delete process.env[key]
                  else process.env[key] = env[key]
                }
                delete require.cache[entry]
                delete require.cache[source]
                definitions = require(entry)
                last = signature
              }
              process.chdir(cwd)
              const config = new Config({...definitions, npmPath: root,
                argv: [process.execPath, root + '/bin/npm-cli.js', ...args], cwd, env})
              await config.load()
              out.push(env)
            }
            console.log(JSON.stringify(out))
          })().catch(e => {console.error(e); process.exitCode = 1})
        """)
