"""Compare edits against config.js set/delete, parse-field and nopt.clean.

The fixtures use local files only. Each CLI invocation starts from the same
unmodified files. Compare diagnostics, file bytes and modes even after errors.
"""
from itertools import product

from check_cli import Case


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


# Dotted ini sections and sparse JS arrays in all upstream definitions.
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
