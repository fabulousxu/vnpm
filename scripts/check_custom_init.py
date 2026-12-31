"""Controlled --init-module files for npm init, including promzard callbacks."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, check_cases, fixture, snapshot, worker_count
from check_exec_tty import terminal
from test_ports import guard
from check_prompt import compare_dialogue


BASIC = """module.exports = {
  name: basename, version: 'v2.0.1+build', description: '', private: yes,
  paths: [dirname, filename, __filename, __dirname, __basename, module.filename],
  values: [config.find('init-module'), config.get('init-module'), config.get('yes'),
    config.get('yes', 'default'), config.get('init-version', 'project'),
    config.isDefault('scope'), config.get('scope'), config.find('absent')],
}"""
EXISTING = {"name": "old", "version": "1.2.0", "license": "ISC", "author": "ABC",
            "main": "old.js", "description": "old", "other": 1}
INPUT = "project/input.cjs"
FILE = "init --init-module=./input.cjs"


def module_cases():
    # npm test/lib/commands/init.js, classic npm init -y. A selected module
    # replaces the stock fields, including on an existing manifest.
    for pkg in [None, EXISTING]:
        for program in [
            "module.exports = {}",
            BASIC,
            "exports.license='MIT'; exports.author={name:'test',email:'a@b.c'}; exports.scripts={test:'ok'}",
            """package.title='changed'
            module.exports = {
              sample: package.version, name:'ok', tool:cb=>cb(null,'yes'),
              async answer(){return {nested:()=>this.res.name}},
              values: [() => this.res.tool, async () => 42, null],
            }""",
            "module.exports = {name:'bad name'}",
            "throw new Error('init broke')",
            "throw Object.assign(new Error('custom module failed'), {code:'ECUSTOM'})",
            "throw new Error('canceled')",
            "exports.name=()=>{throw new Error('no template')}",
            "exports.name=cb=>cb(new Error('callback failed'))",
            "exports.name=async()=>{throw new Error('promise failed')}",
            "module.exports = {name:null,version:null,license:'',description:null,author:null,"
            "keywords:'frog,duck',dependencies:{foo:'^1',bar:'2'},optionalDependencies:{foo:'*'}}",
            "module.exports = {name:'a',main:23}",
            "module.exports = {name:'a',version:'wrong'}",
            "module.exports = {name:'a',version:'1.2.3',deps:null,main:false}",
            "module.exports = {bundleDependencies:['x'],dependencies:{foo:'1'},private:true}",
            "module.exports = {name:'demo',license:undefined,description:'',dependencies:{}}",
            "console.log('hello'); console.error('msg'); exports.name='test'",
            "process.stdout.write('no newline'); exports.name='test'",
            "module.exports = null",
            "module.exports = [1,'a']",
            "module.exports = 'hello'",
            "module.exports = { bad: ; }",
        ]:
            data = {INPUT: program}
            if pkg:
                data["project/package.json"] = json.dumps(pkg, separators=(",", ":"))
            yield Case(FILE + " -y", files=data)
    for args, program in [
        ("", """module.exports = {
            absent: config.find('absent'), missing: config.get('absent') === undefined,
            found: config.find('init-module'), yes: config.get('yes','cli'),
            defaultYes: config.get('yes', 'default'),
            max: config.get('cache-max') === Infinity, loaded: config.loaded,
            internal: [config.prefix, config.localPrefix, config.globalPrefix],
        }"""),
        ("--before=2020-01-01", """const day = config.get('before')
        module.exports = {day, date: day instanceof Date, same: day === config.get('before')}"""),
        ("--scope=app", """const bag = {x:1}
        config.set('example', bag)
        exports.test = config.get('example') === bag
        config.set('example', 'project','project')
        exports.source = config.find('example')
        config.delete('example')
        exports.test2 = config.get('example')
        exports.project = config.find('example')
        config.delete('example','project')
        exports.absent = config.find('example')
        exports.first = config.get('scope')
        config.delete('scope')
        exports.after = config.get('scope')
        exports.layer = config.find('scope')"""),
        ("", """config.set('other', undefined)
        exports.found = config.find('other')
        exports.missing = config.get('other') === undefined
        config.set('typed', null)
        exports.empty = config.get('typed') === null"""),
        ("", "config.set('silent',true); exports.name='app'"),
        ("", "config.get('scope','missing')"),
        ("", "config.get('scope','')"),
        ("", "config.set('scope',1,'missing')"),
        ("", "config.delete('scope','absent')"),
    ]:
        yield Case(FILE + " -y " + args, files={INPUT: program})
    for args in ["-y", "-y --ignore-scripts", "--force", "-y --silent", "-y --json",
                 "-y --scope=company", "-y --no-workspaces-update -w packages/a",
                 "-y --no-workspaces-update -w packages/a --include-workspace-root"]:
        for source in ["home", "cli", "project", "env"]:
            files = {INPUT: BASIC, "home/.npm-init.js": BASIC}
            if "packages/a" in args:
                files["project/package.json"] = '{"name":"root","version":"1.0.0"}'
            env = {}
            if source == "project":
                files["project/.npmrc"] = "init-module=input.cjs\ninit-version=0.1.0\n"
            if source == "env":
                env["npm_config_init_module"] = "{BASE}/project/input.cjs"
            yield Case((FILE if source == "cli" else "init") + " " + args, files=files, env=env)
    for program in [
        "module.exports = {name:'demo'}", "module.exports = {name:'demo',main:'main.js'}",
        "module.exports = {description:false}", "module.exports = {description:2}",
        "module.exports = {license:'',author:''}", "module.exports = {description:null}",
    ]:
        yield Case(FILE + " -y", files={INPUT: program, "project/index.d.ts": "",
            "project/server.js": "", "project/README.md": "# Name\n\nDocs!\n"})
    yield Case(FILE + " -y", files={INPUT: "module.exports=require('./user.json')",
                                   "project/user.json": '{"name":"from-file","version":"1.0.0"}'})
    yield Case(FILE + " -y", files={INPUT: "exports.loaded=require.resolve('./dep.cjs');"
                                    "exports.name=require('./dep.cjs')", "project/dep.cjs": "module.exports='dep'"})
    yield Case(FILE + " -y", files={INPUT: "exports.version=package.version",
                                   "project/package.json": '{"name":"existing","version":"not-semver"}'})
    yield Case(FILE + " -y", files={INPUT: "throw new Error('must not run')",
                                   "project/package.json": '{'})
    yield Case(FILE + " -y", dirs=(INPUT,))
    for reason in ["new Error('canceled')", "new Error('broken')"]:
        yield Case(FILE + " -y --json", files={INPUT: "throw " + reason})


def module_dialogues():
    for answers in [[], [""], ["n"], ["yes"]]:
        yield Case(FILE, files={INPUT: BASIC}), answers
    for flags in ["", " -y"]:
        confirm = [] if flags else ["yes"]
        for program, replies in [
            ("exports.name=prompt()", ["demo"]),
            ("exports.name=prompt('Project', 'default')", [""]),
            ("exports.name=prompt('Project', 'default', v=>v.toLowerCase())", ["TEST"]),
            ("exports.name=()=>prompt({prompt:'Name', default:'demo',transform:v=>v+'-app'})", [""]),
            ("exports.name=cb=>cb(null,prompt('Name'))", ["user"]),
            ("exports.nested=[{label:prompt('Label')},prompt('Value')]", ["a", "b"]),
            ("exports.name=prompt('Name',async v=>v.toLowerCase())", ["UPPER"]),
            ("exports.name=prompt('Name',v=>{throw new Error('rejected')})", ["no"]),
            ("exports.name=prompt('Name',v=>v || Object.assign(new Error('empty'),{notValid:true}))",
             ["", "demo"]),
            ("exports.name=prompt('Name',v=>{if(!v)throw Object.assign(new Error('again'),"
             "{notValid:true});return v})", ["", "two"]),
            ("exports.n=prompt({default:10,prompt:'Number'})", [""]),
            ("exports.name=prompt('Name')", []),
            ("process.on('exit',n=>console.error('end',n));exports.name=prompt('Name')", []),
        ]:
            ending = [] if not replies or "rejected" in program else confirm
            yield Case(FILE + flags, files={INPUT: program}), replies + ending


def shared_modules():
    # lib/commands/init.js invokes the same config instance once per path.
    # promzard caches the body, but each invocation has a new module/exports.
    programs = [
        """const open = config.get('opened') || []
        const previous = [...open]
        if (!open.length) config.set('opened', open)
        open.push(basename)
        module.exports = {name:basename, previous, seen:config.get('opened') === open, open}""",
        """const info = require('./state.cjs')
        module.exports = {name:basename, index: ++info.n, seen:info.path}
        info.path = basename""",
        """const text = config.get('text')
        exports.name=basename
        exports.previous=text
        exports.source=config.find('text')
        config.set('text',basename,'project')
        if (text) config.delete('text','project')""",
        """const next = globalThis.vnInit = (globalThis.vnInit || 0) + 1
        exports.name = basename
        exports.order = next
        if (next === 2) throw new Error('only the second')""",
        """console.log('start',basename)
        exports.name = basename
        exports.done = async function () { console.log('end',this.basename); return 1 }""",
        """process.on('exit', n=>console.error('leaving',basename,n,config.get('last')))
        config.set('last',basename)
        exports.name=basename
        if(basename==='b') throw new Error('stop in second')""",
        """process.on('exit', n=>console.log('leaving',basename,n))
        exports.name = basename
        if (basename === 'a') throw new Error('canceled')""",
        """const previous = config.get('silent')
        exports.name = basename
        config.set('silent',!previous)""",
        """exports.name = basename
        exports.first = process.env.VNPM_TEST_FIRST
        process.env.VNPM_TEST_FIRST = basename""",
        """exports.name = basename
        exports.items = Object.keys(exports)
        exports.fresh = !Object.hasOwn(package, 'fresh')""",
        """exports.name = basename
        exports.next = config.get('init-module')
        config.set('init-module',require('node:path').resolve(__dirname,'next.cjs'))""",
        """exports.name = basename
        exports.stage = 'first'
        require('node:fs').writeFileSync(__filename, "exports.stage = 'another'")""",
        """exports.name = basename
        exports.stage = 'cached'
        if (require('node:fs').existsSync(__filename)) require('node:fs').unlinkSync(__filename)""",
        """const old = config.get('memo')
        config.set('memo',basename)
        if (basename === 'a') throw new Error('canceled')
        exports.name = basename
        exports.previous = old""",
        """const state = config.get('list') || { inc: n => n + 1, count: 0 }
        exports.name = basename
        exports.count = state.count = state.inc(state.count)
        config.set('list',state)""",
    ]
    for arg in ["", " --include-workspace-root", " --json", " --include-workspace-root --json"]:
        for source in programs:
            data = {INPUT: source, "project/package.json": '{"name":"app","version":"1.0.0"}',
                    "project/state.cjs": "module.exports = {n:0,path:null}",
                    "project/next.cjs": "exports.name = basename; exports.stage = 'next'"}
            yield Case(FILE + " -y --no-workspaces-update -w packages/a -w packages/b -w packages/c" + arg,
                       files=data)


def exit_dialogues():
    # No final CLI status yet. npm's listener can change process.exitCode
    # without changing the argument passed to the other exit listeners.
    listener = ("process.on('exit', n=>{console.error('end',n,process.exitCode);"
                "console.log('end',n,process.exitCode)});")
    for flags in ("", " -y"):
        for requested in ("", "process.exitCode=7;", "process.exitCode=0;"):
            for program, replies in [
                ("exports.name=prompt('Name')", []),
                ("exports.name=prompt('Name')", ["demo"]),
                ("exports.name='demo'", []),
                ("process.exit(0)", []),
                ("process.exit(7)", []),
                ("exports.name=cb=>{}", []),
            ]:
                yield Case(FILE + flags, files={INPUT: listener + requested + program}), replies


def workspace_dialogues():
    flags = " --no-workspaces-update -w packages/a -w packages/b"
    data = {"project/package.json": '{"name":"app","version":"1.0.0"}'}
    prompt = """exports.name = prompt('Package', basename, v => {
        config.set('last',v)
        return v
    })
    exports.previous = config.get('last')"""
    for opts in ["", " --json"]:
        for args, program, answers in [
            (" -y", prompt, ["aa", "bb"]),
            (" -y", prompt, ["alpha"]),
            ("", prompt, ["aa", "yes", "bb", "yes"]),
            ("", prompt, ["aa", "no", "", "yes"]),
            ("", "exports.name=basename; config.set('yes',true)", ["yes"]),
            ("", "exports.name=basename; config.set('force',true)", ["yes"]),
            ("", "exports.name=basename; config.set('y',true)", ["yes"]),
            ("", "exports.name=basename; config.set('f',true)", ["no"]),
            (" -y", "exports.name=basename; config.delete('yes')", ["yes"]),
            (" -y", "exports.name=basename; config.set('yes',false)", ["no"]),
        ]:
            yield Case(FILE + flags + args + opts, files={**data, INPUT: program}), answers


def workspace_installs():
    command = FILE + " -y --ignore-scripts --no-audit --no-fund --offline -w packages/a -w packages/b"
    root = '{"name":"app","version":"1.0.0"}'
    for options in ["", " --include-workspace-root", " --json", " --include-workspace-root --json"]:
        for extra, outcome in [
            ("", "installed"),
            ("config.set('workspaces-update',false)", "disabled"),
            ("config.set('save',true)", "installed"),
            ("if (basename === 'b') throw new Error('b failed')", "partial"),
        ]:
            program = """const number = (config.get('number') || 0) + 1
            config.set('number',number)
            exports.name = basename
            exports.version = '1.0.' + number
            """ + extra
            yield Case(command + options, files={INPUT: program, "project/package.json": root}), outcome
    for include in ["", " --include-workspace-root"]:
        for opts, program, outcome in [
            ("--no-workspaces-update", "config.set('workspaces-update',true)", "installed"),
            ("--no-workspaces-update", "config.delete('workspaces-update')", "installed"),
            ("", "config.set('workspaces-update',false,'project')", "disabled"),
            ("--workspaces-update", "config.set('workspaces-update',false,'project')", "installed"),
            ("", "config.set('package-lock',false)", "no-lock"),
            ("", "config.set('package-lock-only',true)", "lock-only"),
            ("", "config.set('dry-run',true)", "preview"),
            ("", "config.set('dry-run',true,'project')", "preview"),
            ("--dry-run", "config.delete('dry-run')", "installed"),
            ("--no-package-lock", "config.set('package-lock',true)", "installed"),
            ("", "config.set('bin-links',false)", "installed"),
            ("--no-workspaces-update --strict-allow-scripts --allow-scripts=native",
             "config.set('workspaces-update',true)", "late refusal"),
            ("--strict-allow-scripts --allow-scripts=native", "throw new Error('must not run')", "early refusal"),
        ]:
            source = "exports.name = basename; exports.version = '1.2.3'; " + program
            args = command + " --json " + opts + include
            if "strict-allow-scripts" in opts:
                args = args.replace("--ignore-scripts", "")
            yield Case(args, files={INPUT: source, "project/package.json": root}), outcome


def check_template_installs(npm, binary, isolated_env):
    from check_cli import compare
    from check_reify import pair

    def run(item):
        i, (case, expected) = item
        # A skipped plain-text install has no elapsed-time summary.
        if expected == "disabled" and "--json" not in case.args:
            if diff := compare(case, npm, binary, isolated_env):
                raise AssertionError((i, diff))
            return
        a, b = pair(npm, binary, isolated_env, case, "template-update-" + str(i))
        if a != b:
            raise AssertionError((i, case, a, b))
        rc, _, err, state = b
        refused = expected in ("late refusal", "early refusal")
        packages = [f"project/packages/{name}/package.json" in state for name in ("a", "b")]
        if (rc != int(refused or expected == "partial") or (b"EALLOWSCRIPTS" in err) != refused
                or packages != [expected != "early refusal", expected not in ("early refusal", "partial")]
                or ("project/node_modules/a" in state) != (expected in ("installed", "no-lock"))
                or ("project/package-lock.json" in state) != (expected in ("installed", "lock-only"))):
            raise AssertionError((i, expected, b))

    cases = list(workspace_installs())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(run, enumerate(cases)))
    print(f"Custom init: {len(cases)} workspace installs, option changes and policy checks match.")


def exit_cases():
    # lib/cli/exit-handler.js flushes stdout/stderr, sets a numeric code
    # and only then calls the template's synchronous exit listeners.
    listener = ("process.on('exit', n=>{console.log('Bye',n,process.exitCode,config.get('yes'));"
                "console.error('Bye',n,process.exitCode)});")
    for flags in ("", " --json", " --silent"):
        for requested in ("", "process.exitCode=7;", "process.exitCode=-2;",
                          "process.exitCode='9';", "process.exitCode=256;"):
            for program in [
                "throw new Error('init broke')",
                "exports.name=cb=>cb(new Error('callback failed'))",
                "exports.name=async()=>{throw new Error('promise failed')}",
                "exports.name='ok'",
                "exports.name='bad name'",
                "throw new Error('canceled')",
                "throw Object.assign(new Error('custom module failed'),{code:'ECUSTOM'})",
            ]:
                yield Case(FILE + " -y" + flags, files={INPUT: listener + requested + program})


def stream_cases():
    # init-package-json and promzard: raw I/O belongs to the selected
    # module. The RPC for config.get must work even on a non-UTF8 line.
    stdin = "const fs = require('node:fs');"
    inputs = [
        ("exports.data=fs.readFileSync(0,'utf8')", b"first\nlast"),
        ("exports.data=fs.readFileSync(0).toString('hex')", b""),
        ("exports.data=fs.readFileSync(0).toString('hex')", bytes(range(256))),
        ("exports.data=fs.readFileSync(0).length", b"x" * 500000),
        ("exports.data=fs.readSync(0, Buffer.alloc(12))", b"hello"),
        ("exports.data=fs.readSync(0, Buffer.alloc(12), {})", b"hello"),
        ("const b=Buffer.alloc(2); exports.data=[fs.readSync(0,b,0,2,null),b.toString(),"
         "fs.readFileSync(0,'utf8')]", b"abcdef"),
        ("exports.data=async()=>{let s=''; for await (const b of process.stdin)s+=b; return s}",
         "你好\n".encode()),
        ("fs.writeSync(1,Buffer.from([0,255,254,10,128])); exports.data=config.get('yes')", b""),
        ("fs.writeSync(2,Buffer.from([0,255,254,10,128])); exports.data=config.find('yes')", b""),
        ("process.stdout.write(Buffer.alloc(180000,255)); exports.name='ok'", b""),
        ("process.stdout.write('a'.repeat(1048576)); exports.name='ok'", b""),
        ("exports.name=()=>{process.stdout.write('b'.repeat(131072));return 'ok'}", b""),
        ("process.on('exit',()=>console.log('finished')); exports.name='ok'", b""),
        ("exports.data=[process.argv.slice(2),process.env.npm_command,process.env.npm_config_yes,"
         "process.env.COLOR,process.env.npm_config_user_agent,process.env.npm_config_local_prefix]", b""),
    ]
    for code, data in inputs:
        yield stdin + code, data, [], 0, True

    for program, written in [("exports.name='ok'", True), ("throw new Error('oops')", False),
                             ("process.exit(0)", False)]:
        yield "process.on('exit',()=>{process.exitCode=17});" + program, b"", [], 17, written

    for stream in ("stdout", "stderr"):
        yield (f"process.{stream}.write(Buffer.alloc(180000,255));"
               "process.on('exit',n=>console.error('last',n)); throw new Error('after write')",
               b"", [], 1, False)

    for flags in ([], ["--json"], ["--silent"], ["--init-author-name", "中文 author"]):
        yield ("exports.args=process.argv.slice(2); exports.name='app'", b"", flags, 0, True)
        yield ("exports.tty=[!!process.stdin.isTTY, !!process.stdout.isTTY, !!process.stderr.isTTY]",
               None, flags, 0, True)
        for code, status, written in [
            ("process.exit(0)", 1, False),
            ("process.exit(7)", 7, False),
            ("exports.name=cb=>process.exit(3)", 3, False),
            ("exports.name=cb=>{}", 1, False),
            ("process.exitCode=4; exports.name='ok'", 4, True),
        ]:
            yield code, b"", flags, status, written


def check_streams(npm, binary, isolated_env):
    def run(item):
        src, data, flags, status, written = item
        case = Case(["init", "--init-module=./input.cjs", "-y", *flags], files={INPUT: src})
        rows = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"
            for cmd in (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]):
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                if data is None:
                    result = terminal(cmd, case.args, cwd, env, None)
                else:
                    p = subprocess.run(guard([], cmd + case.args), cwd=cwd, env=env,
                                       capture_output=True, input=data, timeout=40)
                    result = (p.returncode, p.stdout, p.stderr)
                state = snapshot(root)
                if result[0] != status or ("project/package.json" in state) != written:
                    raise AssertionError((cmd, case, status, written, result, state))
                if data is None and json.loads(state["project/package.json"][2])["tty"] != [True, False, False]:
                    raise AssertionError((case, "expected terminal stdin", state))
                rows.append((*result, state))
                shutil.rmtree(root)
        if rows[0] != rows[1]:
            raise AssertionError((case, *rows))

    cases = list(stream_cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(run, cases))
    print(f"Custom init: {len(cases)} stream, terminal, argv and exit cases match.")


def check_custom_init(npm, binary, isolated_env):
    check_streams(npm, binary, isolated_env)
    check_cases("Init exit listeners", list(exit_cases()), npm, binary, isolated_env)
    check_cases("Custom init", list(module_cases()), npm, binary, isolated_env)
    check_cases("Shared init templates", list(shared_modules()), npm, binary, isolated_env)
    check_template_installs(npm, binary, isolated_env)
    cases = [*module_dialogues(), *workspace_dialogues(), *exit_dialogues()]
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = pool.map(lambda p: compare_dialogue(*p, npm, binary, isolated_env), cases)
        errors = [diff for diff in results if diff]
    if errors:
        raise AssertionError("\n".join(errors))
    print(f"Custom init: {len(cases)} interactive templates, replies, streams and files match.")
