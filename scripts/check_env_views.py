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
    out.push([env, strings, Object.entries(config.data.get('env').raw),
      Object.keys(env), Object.keys(strings)])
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


def spelling_keys():
    return ("AΣ", "Α_Σ", "Α.Σ", "A_\u0345Σ", "AΣ\u0345Β", "𐐀Σ", "İΣ", "İFoo", "KEY",
            "ΣΣΣ", "ⓐΣ", "U_Ħ", "Ö_Å", "Ŋ__Ê", "É-K", "Ŋ", "𐐀", "K①Ĳ", "ẞ", "ⅧΣ",
            "_İFoo", "__IΣ", "@UK:NAME", "//TEST.invalid/:FOO_Ι", "/AΣ", "İ__K_",
            "pacKage_locK", "pacKage_locK_only", "bin_linKs", "linKs", "worKspaces", "worKspace")


def spelling_environment():
    for key in spelling_keys():
        file_key = key.replace("_", "-")
        field = "npm_config_" + key
        alias = "NPM_CONFIG_" + key.lower()
        yield key, "", [], {field: "true"}
        yield key, "", [], {"NpM_CoNfIg_" + key: "false"}
        yield key, "", [], {field: "", alias: "false"}
        yield key, "", [], {field: "true", alias: "false"}
        yield key, "", [], {alias: "false", field: "true"}
        yield key, f"{file_key}=true\n", [], {}
        yield key, f"{file_key}=true\n", [], {field: "false"}
        yield key, f"{file_key}[]=a\n{file_key}[]=b\n", [], {}


def expanded_environment():
    """loadEnv normalizes spellings, filters CLI siblings, then expands keys."""
    for key, a, b, sibling in (
        ("tag", "a", "${item}", "--tag=explicit"),
        ("message", "first", "${value}", "--message=m"),
        ("ca", "left\n\nright", "${list}", "--ca=more"),
        ("fetch-retries", "1", "${num}", "--fetch-retries=3"),
        ("save-dev", "false", "true", "--save-optional"),
        ("expect-result-count", "3", "${num}", "--expect-results"),
    ):
        raw = "npm_config_" + key.replace("-", "_")
        first = "npm_config_${key}"
        second = "npm_config_${other?}"
        env = {"key": key, "other": key, "item": "next", "value": " ${item} ",
               "list": "one\n\ntwo", "num": " 2 "}
        for extra in (
            {raw: a}, {first: b}, {raw: a, first: b}, {first: b, raw: a},
            {first: b, second: a}, {second: a, first: b},
            {raw: a, first: b, raw.upper(): b}, {raw: a, first: b, raw.upper(): ""},
            {first: a, second: b, first.upper(): b}, {first: a, second: b, first.upper(): ""},
            {first: "", raw: a}, {first: a, raw: "", raw.upper(): b},
        ):
            for args in ([], [sibling]):
                yield key, "", args, {**env, **extra}


def expanded_cases():
    from check_cli import Case
    # A fixed local script inspects only these fixture outputs.
    keys = ["npm_config_" + k for k in (
        "tag", "message", "ca", "fetch_retries", "save_dev", "save_optional",
        "expect_results", "expect_result_count")]
    manifest = {"name": "settings", "scripts": {"show": "node show.js"}}
    script = "console.log(JSON.stringify(" + json.dumps(keys) + ".map(k => process.env[k])))"
    for key, raw, args, extra in expanded_environment():
        yield Case(["run", "show", "--silent", *args], files={"project/.npmrc": raw,
                   "project/package.json": json.dumps(manifest), "project/show.js": script}, env=extra)
        yield Case(["get", key, *args], env=extra)


def spelling_cases():
    # Configuration reads must expose normalized names even when the raw env
    # passed on to a lifecycle script still carries a mixed-case spelling.
    from check_cli import Case
    for key in spelling_keys():
        normalized = key if key.startswith("//") else (key[:1] + key[1:].replace("_", "-")).lower()
        raw = "NpM_cOnFiG_" + key
        other = "npm_config_" + key.lower()
        for values in ({raw: "true"}, {raw: "true", other: "false"},
                       {other: "false", raw: "true"}, {raw: "", other: "true"}):
            yield Case(["config", "get", normalized, "--json"], env=values)
        yield Case(["config", "list", "--json"], env={raw: "true"})
        yield Case(["config", "get", normalized], files={"project/.npmrc": key + "=true\n"})
    for key in ("pacKage_locK", "pacKage_locK_only", "bin_linKs", "linKs"):
        target = "npm_config_" + key.lower()
        manifest = {"name": "settings", "scripts": {"show": f"""printf '%s\\n' "${target}" """}}
        for value in ("true", "false"):
            for override in ([], ["--" + key.lower().replace("_", "-") + "=true"]):
                yield Case(["run", "show", "--silent", *override],
                           files={"project/package.json": json.dumps(manifest)},
                           env={"npm_config_" + key: value})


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
    spellings = list(spelling_environment())
    if len(spellings) != 256 or len(set(spelling_keys())) != 32:
        raise AssertionError("incomplete environment key matrix")
    batches = [(env, arrays), (env, inherited)]
    batches.extend(({**env, **locale}, list(locale_cases())) for locale in locales)
    batches.append((env, spellings))
    expanded = list(expanded_environment())
    if len(expanded) != 144:
        raise AssertionError("incomplete expanded environment matrix")
    batches.append((env, expanded))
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
    core = count - len(expanded)
    if core - len(spellings) != 3027 or core != 3283 or count != 3427:
        raise AssertionError(("environment view count", count))
    print(f"Environment export: {count} typed objects, process strings, ordered input fields and both output key lists.")
