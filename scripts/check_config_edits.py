"""Compare edits against config.js set/delete, parse-field and nopt.clean.

The fixtures use local files only. Each CLI invocation starts from the same
unmodified files. Compare diagnostics, file bytes and modes even after errors.
"""
from itertools import product
import json
import subprocess

from check_cli import Case
from test_ports import guard


# test/lib/commands/config.js "config set key1 value1 key2=value2 key3".
# Workspaces/config validates the current source after each distinct assignment.
def rechecked_lists():
    for key in ("omit", "include"):
        for loc, path in (("user", "home/.npmrc"), ("project", "project/.npmrc"), ("global", "prefix/npmrc")):
            for source in ("", f"{key}=dev\n", f"{key}[]=abc\n{key}[]=dev\n", f"[{key}]\nx=dev\n",
                           f"{key}[]=a\n{key}[]=b\n[{key}]\n0=dev\n"):
                for args in (
                    [key+"=other", "color=false"], [key+"=other", "fund=true", "tag=next"],
                    ["omit=no", "include=no", "audit=false"], ["include=no", "omit=no", "tag=t", "color=true"],
                    ["access=bad", key+"=skip", "depth=oops", "tag=next"],
                    [key+"=no", "access=bad", "unknown=x"], ["all=true", "color=false"],
                    [key+"=dev", "all=true"], [key+"=bad", "tag=next", key+"=prod"],
                    [key+"=", "audit=false"], [key+"=bad", "color=true", key+"=optional"],
                ):
                    yield key, Case(["config", "set", *args, "--location=" + loc], files={path: source})


# workspaces/config/lib/parse-field.js and lib/commands/config.js set/delete.
# These object-valued entries must retain their origin across validation.
def mutation_cases():
    keys = (
        "access color tag omit include workspace scope before audit-level save-dev save-prefix browser "
        "umask depth loglevel script-shell init-version fund fetch-retries prefer-online pack-destination "
        "save-exact location install-strategy user-agent lockfile-version noproxy cidr diff node-version "
        "workspaces-update progress"
    ).split()
    for key in keys:
        forms = (
            f"{key}[]=false\n{key}[]=abc\n", f"[{key}]\nvalue=sample\n",
            f"{key}=unknown\n[{key}.x]\nk=1\n", f"{key}[]=xyz\n[{key}.0]\nk=true\n",
            f"{key}[]=a\n{key}[]=b\n[{key}]\n0=child\n",
        )
        for raw in forms:
            for args in (["set", "tag=next", "fund=false"], ["set", key + "=xxx", "color=false"],
                         ["set", "all=true", key + "=", "save=true"], ["delete", key]):
                yield key, Case(["config", *args], files={"home/.npmrc": "audit=false\n" + raw})


# A nested array is one input to the validator for the outer array.
def nested_arrays():
    keys = ("tag", "before", "depth", "omit", "include", "workspace", "cache", "scope", "noproxy", "cidr",
            "min-release-age-exclude", "progress", "color", "init-version", "allow-scripts", "user-agent")
    for key in keys:
        values = [
            '[{"toString":true}]', '[["dev"], null, ["prod"]]', '[[{"a":"b"}]]', '[{"a":{"toString":0}}]',
            '[1,false,null]', '[[1,"a"],null,0]', '[null]', '[]', '[[["a"]]]',
        ]
        args = (["config", "get", key], ["config", "list", "--json"], ["prefix"],
                ["config", "set", "fund=true", "tag=after"])
        for val, cmd in product(values, args):
            yield key, Case(cmd, files={"home/.npmrc": key + "[]='" + val + "'\n"})
        for extra, cmd in product(("0", "1", "1.sub"), args):
            yield key, Case(cmd, files={"home/.npmrc": key + "[]='[0]'\n[" + key + ".0." + extra + "]\nx=true\n"})


# Dotted ini sections and sparse JS arrays in all upstream definitions.
def indexed_options(configs):
    for key, _ in configs:
        forms = [
            f"{key}[]=dev\n[{key}.0]\nk=true\n",
            f"{key}[]=dev\n[{key}.3.deep]\nk=true\n",
            f"{key}[]=dev\n[{key}]\nlength=3\n",
            f"""{key}[]='{{"k":true}}'\n[{key}.0.more]\ny=true\n""",
            f"""{key}[]='{{"toString":"custom"}}'\n""",
        ]
        for form in forms:
            for args in (["get", key], ["config", "list", "--json"], ["prefix"],
                         ["config", "set", "fund=false", "tag=next"]):
                yield key, Case(args, files={"home/.npmrc": form})


def section_rows():
    keys = (
        "tag before depth scope user-agent noproxy cidr omit access progress init-version workspace audit "
        "color browser save-prefix os script-shell lockfile-version cache-max prefer-online unknown-key"
    ).split()
    for key in keys:
        forms = [
            f"{key}[]=x\n[{key}.0]\nk=true\n", f"""{key}[]='{{"k":true}}'\n""",
            f"{key}[]=x\n[{key}.1]\nk=true\n", f"{key}[]=x\n[{key}.0.deep]\nk=true\n",
            f"{key}='[0]'\n[{key}.0]\nk=true\n", f"""{key}[]='{{"toString":"v"}}'\n""",
        ]
        for raw in forms:
            for args in (["get", key], ["config", "get", key], ["config", "list", "--json"], ["prefix"],
                         ["config", "set", "color=true"], ["config", "delete", key]):
                yield key, Case(args, files={"home/.npmrc": raw})


def slot_forms():
    keys = (
        "tag before depth scope noproxy cidr omit include audit access progress init-version workspace "
        "user-agent save-prefix lockfile-version cache-max os"
    ).split()
    for key in keys:
        forms = [
            f"{key}[]=dev\n[{key}.3]\nkey=true\n", f"{key}[]=dev\n[{key}]\nlength=3\n",
            f"{key}[]=dev\n{key}[]=null\n{key}[]=null\n", f"{key}[]=dev\n[{key}]\n2=dev\n",
            f"""{key}[]='{{"k":"a"}}'\n[{key}.0.extra]\nx=y\n""",
            f"{key}[]=dev\n[{key}.0.child]\nk=first\n[{key}.0]\nsecond=true\n",
        ]
        for raw in forms:
            for args in (["get", key], ["config", "get", key], ["config", "list", "--json"],
                         ["prefix"], ["config", "set", "color=true"]):
                yield key, Case(args, files={"home/.npmrc": raw})
    for key in ["userconfig", "globalconfig", "cache", "cafile", "prefix", "logs-dir", "node-gyp", "editor"]:
        for raw in (f"{key}[]=dev\n[{key}.0]\nkey=true\n", f"""{key}[]='{{"toString":"custom"}}'\n"""):
            for args in (["config", "get", key], ["config", "list", "--json"], ["prefix"]):
                yield key, Case(args, files={"project/.npmrc": raw},
                                env={"npm_config_userconfig": None, "npm_config_globalconfig": None})


# workspaces/config/lib/definitions and nopt/lib/nopt-lib.js validate.
# The numeric and string forms of each lockfile number are distinct here.
def enum_definitions(npm, env):
    js = r"""
const { definitions } = require('@npmcli/config/lib/definitions')
const rows = Object.entries(definitions).flatMap(([key,d]) => {
  const types = [].concat(d.type)
  if (!types.every(t => t === null || t === Array || typeof t === 'string' || typeof t === 'number')) return []
  const choices = types.filter(t => t !== null && t !== Array)
  return choices.length || key === 'local-address' ? [[key,choices]] : []
})
console.log(JSON.stringify(rows))
"""
    rows = json.loads(subprocess.check_output(guard([], ["node", "--no-global-search-paths", "-e", js]),
                                              cwd=npm, env=env, timeout=30))
    definitions = dict(rows)
    if len(rows) != 20 or len(definitions) != 20 or "local-address" not in definitions:
        raise AssertionError("incomplete enumeration definitions")
    addresses = definitions.pop("local-address")
    if sum(map(len, definitions.values())) != 67 or definitions["lockfile-version"] != [1, 2, 3, "1", "2", "3"]:
        raise AssertionError("unexpected literal types")
    return definitions, addresses


def enum_forms(options):
    args = (["get"], ["prefix"], ["config", "set", "fund=true", "color=false"])
    for key, choices in options.items():
        for choice in choices:
            literal = json.dumps(choice)
            values = (literal, "[" + literal + "]", json.dumps([" " + str(choice) + " "]),
                      json.dumps(" " + str(choice) + " "))
            for value, cmd in product(values, args):
                command = ["get", key] if cmd == ["get"] else cmd
                yield key, Case(command, files={"home/.npmrc": key + "[]='" + value + "'\n"})


def deep_values():
    keys = ("before", "depth", "fetch-retries", "cache-max", "logs-max", "cache-min", "lockfile-version",
            "min-release-age", "maxsockets")
    values = ("[0]", "[1]", "[100]", "[-5]", "[42]", '["0x10"]', '["7e3"]', '[" 3 "]', '["2021-03-07"]',
              '[["1970-01-04"]]', "[false]", "[]", "[null]", "[null,null]", '[{"key":null}]',
              '[{"toString":null}]', "[true,2]", "[1,2]", "[[1,2]]", "[[0]]")
    for key, value in product(keys, values):
        for args in (["get", key], ["config", "get", key], ["prefix"],
                     ["config", "set", "color=true", "tag=novel"]):
            yield key, Case(args, files={"home/.npmrc": key + "[]='" + value + "'\n"})


def edit_levels():
    pairs = (["color=true"], ["fund=true", "color=false"], ["audit=false", "all=true", "fund=true"],
             ["install-strategy=hoisted"], ["color=false", "color=true", "fund=false"], ["omit=dev", "include=peer"])
    for level in ("info", "silent", "verbose", "silly", "error", "warn", "notice", "http"):
        forms = (f"loglevel={level}\n", f"loglevel[]={level}\n", f"""loglevel[]='["{level}"]'\n""")
        for form, changes in product(forms, pairs):
            yield "loglevel", Case(["config", "set", *changes], files={"home/.npmrc": form})


def file_levels():
    edits = (["fund=true"], ["color=false", "fund=true"], ["color=false", "color=true", "audit=false"],
             ["install-strategy=nested"], ["omit=dev", "include=peer"], ["all=true"])
    for level, changes, timing in product(("silent", "notice", "info", "verbose", "silly"), edits, (None, "true")):
        yield "timing", Case(["config", "set", *changes], files={"home/.npmrc": f"loglevel[]={level}\n"},
                             env={"npm_config_logs_max": "3", "npm_config_timing": timing})


# workspaces/config/test/index.js 'umask' and 'load from files and environment variables'.
# The original shape matters. A quoted member of key[] enters nopt as a
# string, while a number inside a JSON array reaches the type validator.
def numeric_arrays(keys):
    texts = (
        "0", "00", "0008", "0o22", "0022", "1", "0011", "-2", "+03", "0x1a", "0b1001",
        "1.", "-0.0", "-.4", "2e3", "1e-9", "0.5", "511", "511.4", "512", "07777",
        "9007199254740993", "NaN", "2.3.4", "Infinity", "-Infinity", "1e+310",
        "true", "false", "null", "undefined", "", " \n\uFEFF",
    )
    arrays = (
        '[1.5,-0.1,2]', '[511.9,512.0,0.1]', '[0,511]', '[true,false,null]',
        '["1e309","-Infinity",4]', '["0022","010","000"]',
        '[511.9999,512.1,-0.00001,-1.1]', '["0","00","0o7","0O7","08","0010"]',
        '["",[],[null],[1],["007"],{},[1,2]]', '["-1e400","1e400","1e-400"]',
        json.dumps(["9" * 330, "0" + "7" * 380, "0o" + "1" * 370, "12"]),
    )
    for key in keys:
        files = [f"{key}[]='{json.dumps(' ' + text + ' ')}'\n" for text in texts]
        files += [f"{key}='{items}'\n" for items in arrays]
        for raw in files:
            for args in (["get", key], ["prefix"], ["config", "set", "fund=false", "color=false"]):
                yield key, Case(args, files={"home/.npmrc": raw})


def numeric_expansion():
    env = {"VNPM_DIGITS": "007", "VNPM_INDIRECT": "${VNPM_DIGITS}"}
    for key in ("umask", "depth", "fetch-retries", "which"):
        for text in ("${VNPM_DIGITS}", "${VNPM_INDIRECT}", " ${VNPM_DIGITS} ", "1${VNPM_DIGITS}"):
            for raw in (f"{key}={text}\n", f"{key}[]={text}\n", f"{key}='{json.dumps([text, '0022'])}'\n"):
                for args in (["get", key], ["config", "get", key], ["config", "set", "fund=true", "color=false"]):
                    yield key, Case(args, files={"home/.npmrc": raw}, env=env)
            for args in ([f"--{key}={text}", "get", key], ["get",key, f"--{key}={text}"]):
                yield key, Case(args, env=env)


def spaced_options(configs):
    for key, sample in configs:
        for value in (sample, "false", "null", ""):
            literal = json.dumps("\t" + value + "\u00a0", ensure_ascii=False)
            content = f"{key}[]='{literal}'\n"
            for args in (["get", key], ["config", "get", key], ["prefix"],
                         ["config", "set", "fund=true", "color=false"]):
                yield key, Case(args, files={"home/.npmrc": content})
