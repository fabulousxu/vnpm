"""Controlled --init-module files for npm init, including promzard callbacks."""

from concurrent.futures import ThreadPoolExecutor
import json
from check_cli import Case, check_cases, worker_count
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
        ]:
            ending = [] if not replies or "rejected" in program else confirm
            yield Case(FILE + flags, files={INPUT: program}), replies + ending


def check_custom_init(npm, binary, isolated_env):
    check_cases("Custom init", list(module_cases()), npm, binary, isolated_env)
    cases = list(module_dialogues())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = pool.map(lambda p: compare_dialogue(*p, npm, binary, isolated_env), cases)
        errors = [diff for diff in results if diff]
    if errors:
        raise AssertionError("\n".join(errors))
    print(f"Custom init: {len(cases)} interactive templates, replies, streams and files match.")
