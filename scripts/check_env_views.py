"""Compare plain-object and process-string environments after Config.load()."""

from collections import Counter
import json
from pathlib import Path
import shutil
import tempfile

from check_config_roundtrip import entries
from check_data import check_values


# The Python launcher may supply LC_CTYPE=C.UTF-8. Align the environment
# used when definitions are imported with the one passed to both loaders.
ORACLE = r"""
const first = JSON.parse(inputs[0]).env
const locale = ['LC_ALL', 'LC_CTYPE', 'LANG']
for (const k of locale) {
  if (first[k] === undefined) delete process.env[k]
  else process.env[k] = first[k]
}
const Config = require('@npmcli/config')
const definitions = require('@npmcli/config/lib/definitions')
;(async () => {
  const out = []
  for (const row of inputs) {
    const {root,cwd,env,args} = JSON.parse(row)
    if (locale.some(k => env[k] !== process.env[k])) throw new Error('mixed locale fixtures')
    process.chdir(cwd)
    const config = new Config({...definitions, npmPath: root,
      argv: [process.execPath, root + '/bin/npm-cli.js', ...args], cwd, env})
    await config.load()
    const strings = Object.fromEntries(Object.entries(env).map(([k,v]) => [k,String(v)]))
    out.push([env, strings])
  }
  console.log(JSON.stringify(out))
})().catch(e => {console.error(e); process.exitCode = 1})
"""


# workspaces/config/test/index.js "load from files and environment variables"
# Each project file goes through the same Config.load as an npm command.
def array_environment(configs):
    for key, sample in configs:
        # The three path constructors consume scalar paths during loading.
        # Invalid arrays for these keys are exercised in the CLI matrix.
        if key in ("prefix", "globalconfig", "userconfig"):
            for raw in ("./custom", "../prefix", "./subdir/fixture", "${HOME}/project-config", "./a/../b"):
                yield key, f"{key}={raw}\n", [], {}
            continue
        forms = (
            f"{key}[]={sample}\n", f"{key}[]=false\n{key}[]=null\n",
            f"""{key}='[]'\n""", f"""{key}='[null]'\n""",
            f"""{key}='[["a",1],["b",false],null,{{"x":1}}]'\n""",
            f"""{key}='["",0,true,false,"0","null","1e310"]'\n""",
            f"{key}=false\n", f"{key}=null\n", f"{key}=undefined\n",
        )
        for raw in forms:
            yield key, raw, [], {}


def inherited_environment():
    # Ordinary, nullable, list and dynamic defaults on both sides of RFC 90.
    keys = {
        "audit": ("true", "false"), "bin-links": ("true", "false"),
        "color": ("true", "always"), "fund": ("true", "false"),
        "save": ("true", "false"), "strict-ssl": ("true", "false"),
        "unicode": ("true", "false"), "prefer-offline": ("true", "false"),
        "git-tag-version": ("true", "false"), "package-lock": ("true", "false"),
        "depth": ("null", "2"), "yes": ("true", "false"),
        "access": ("null", "public"), "ca": ("null", "test-ca"),
        "cidr": ("null", "192.0.2.0/24"), "include": ("dev", "prod"),
        "omit": ("dev", "peer"), "package": ("./one", "./two"),
        "diff": ("one", "two"), "noproxy": ("", "example.invalid"),
        "tag": ("latest", "next"), "maxsockets": ("15", "8"),
        "fetch-retries": ("2", "0"), "editor": ("vi", "custom"),
        "node-options": ("", "--no-warnings"), "node-gyp": ("./one", "./two"),
    }
    for key, (a, b) in keys.items():
        name = "npm_config_" + key.replace("-", "_")
        for file in (f"{key}[]={a}\n", f"{key}[]={b}\n", f"{key}='[null]'\n"):
            for extra in ({}, {name: a}, {name: b}, {name.upper(): b}):
                for args in ([], [f"--{key}={a}"], [f"--{key}={b}"],
                             [f"--{key}={b}", f"--{key}={a}"]):
                    yield key, file, args, extra


def locale_cases():
    for value in ("true", "false"):
        for file in (f"unicode={value}\n", f"unicode[]={value}\n"):
            for args in ([], ["--unicode"], ["--no-unicode"]):
                yield "unicode", file, args, {}


def check_views(npm, env, binary):
    node = str(Path(shutil.which("node", path=env["PATH"])).resolve())
    configs = entries(npm, env)
    arrays = list(array_environment(configs))
    expected = Counter({k: 5 if k in ("prefix", "userconfig", "globalconfig") else 9 for k, _ in configs})
    if len(expected) != 191 or Counter(k for k, *_ in arrays) != expected:
        raise AssertionError("incomplete environment export matrix")
    inherited = list(inherited_environment())
    if len(inherited) != 1248 or len(arrays) != 1707:
        raise AssertionError((len(inherited), len(arrays)))
    locales = [{}, {"LC_ALL": "C"}, {"LC_ALL": "C.UTF-8"}, {"LANG": "en_US.utf8"},
               {"LC_CTYPE": "C", "LANG": "C.UTF-8"}, {"LC_ALL": "C", "LC_CTYPE": "C.UTF-8"}]
    batches = [(env, arrays), (env, inherited)]
    batches.extend(({**env, **locale}, list(locale_cases())) for locale in locales)
    count = 0
    for base, plans in batches:
        for start in range(0, len(plans), 192):
            cases = []
            with tempfile.TemporaryDirectory(dir=npm.parent, prefix="env-fields-") as folder:
                for i, (_, raw, args, extra) in enumerate(plans[start:start + 192]):
                    project = Path(folder) / str(i)
                    project.mkdir()
                    (project / "package.json").write_text("{}")
                    (project / ".npmrc").write_text(raw)
                    cases.append(json.dumps(dict(root=str(npm), cwd=str(project), node=node,
                                                 args=args, env={**base, **extra})))
                check_values(npm, base, binary, "envViews", cases, ORACLE, deny_tcp=True)
                count += len(cases)
    if count != 3027:
        raise AssertionError(("environment view count", count))
    print(f"Environment export: {count} pairs of typed objects and process strings.")
