"""Path default setters, #loadFile, npm.logPath and config save failures."""
import os
from pathlib import Path
import re
import tempfile

from check_cli import Case
from reference import BIN


LOAD_FIELDS = ("globalconfig", "logs-dir")


def file_sources():
    for key in ("userconfig", "globalconfig"):
        for form in (f"[{key}]\nx=sample\n", f"{key}[]=local\n", f"{key}=true\n",
                     f"{key}=null\n", f"{key}=false\n", f"{key}=other\n"):
            for args in (["--version"], ["prefix"], ["config", "list", "--json"],
                         ["config", "get", "tag"], ["get", "tag"]):
                files = {"project/.npmrc": form, "prefix/etc/npmrc": "tag=system\n",
                         "prefix/npmrc": "tag=default\n", "home/.npmrc": "tag=local\n"}
                if key == "globalconfig":
                    files.pop("home/.npmrc")
                yield key, Case(args, files=files)
    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "-1", "1"):
            for args in (["--version"], ["prefix"], ["prefix", "--force"], ["prefix", "--silent"],
                         ["prefix", "--json"], ["config", "get", "tag"], ["config", "set", "tag=v"],
                         ["config", "list", "--json"], ["--help"]):
                yield "logs-dir", Case(args, files={"home/.npmrc": form},
                                       env={"npm_config_logs_max": limit})
    for form in ("[globalconfig]\nx=sample\n", "[logs-dir]\nx=sample\n"):
        for args in (["--version"], ["prefix"], ["config", "list", "--json"]):
            for first in ("[editor]\nx=sample\n", "[cache]\nx=sample\n", "production=true\n",
                          "extension-file=./local\n", "force=true\n"):
                yield "paths", Case(args, files={"home/.npmrc": first+form})
    for key in ("userconfig", "globalconfig", "global-ignore-file"):
        for form in (f"[{key}]\nx=sample\n", f"{key}[]=local\n", f"{key}=true\n",
                     f"{key}=null\n", f"{key}=false\n", f"{key}=other\n"):
            for args in (["--version"], ["prefix"], ["config", "list", "--json"],
                         ["config", "get", "tag"], ["config", "get",key], ["get", "tag"]):
                files = {"project/.npmrc": form, "prefix/etc/npmrc": "tag=system\n",
                         "prefix/npmrc": "tag=default\n", "home/.npmrc": "tag=local\n"}
                if key != "userconfig":
                    files.pop("home/.npmrc")
                yield key, Case(args, files=files, env={"npm_config_userconfig": None, "npm_config_globalconfig": None})
    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "1"):
            for args in (["--version"], ["prefix"], ["prefix", "--force"], ["prefix", "--silent"],
                         ["prefix", "--json"], ["config", "get", "tag"], ["config", "set", "tag=v"]):
                yield "logs-dir", Case(args, files={"home/.npmrc": form,
                    "cache/_logs/2001-01-01T00_00_00_000Z-debug-0.log": "keep\n"},
                    env={"npm_config_logs_max": limit, "npm_config_cache": "{BASE}/new-cache"})


def timed_loads():

    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "1"):
            for args in (["prefix", "--loglevel=info"], ["prefix", "--timing"],
                         ["config", "list", "--json", "--loglevel=info"],
                         ["prefix", "--timing", "--loglevel=info"]):
                yield "timing", Case(args, files={"home/.npmrc": form},
                                     env={"npm_config_logs_max": limit})
    for value in ("null", "false", "true", "[section]", "array"):
        form = ("[prefix]\nx=y\n" if value == "[section]" else
                "prefix[]=here\n" if value == "array" else "prefix="+value+"\n")
        for args in (["prefix"], ["--version", "--json"], ["config", "list", "--json"], ["get", "prefix"]):
            yield "prefix", Case(args, files={"home/.npmrc": form}, env={"npm_config_prefix": None, "npm_config_globalconfig": None})


def path_defaults():
    for value in ("null", "false", "true", "[section]", "array"):
        form = ("[prefix]\nx=y\n" if value == "[section]" else
                "prefix[]=here\n" if value == "array" else "prefix="+value+"\n")
        for suffix in ("", "global-ignore-file=abc\n", "global-ignore-file=null\n"):
            for args in (["--version"], ["prefix"], ["config", "list", "--json"],
                         ["get", "prefix"], ["get", "tag"]):
                yield "prefix", Case(args, files={"home/.npmrc": form+suffix},
                                     env={"npm_config_prefix": None})
    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "1"):
            for args in (["prefix"], ["--version"], ["prefix", "--force"], ["prefix", "--json"],
                         ["completion"], ["--help"]):
                yield "logs-dir", Case(args, files={"home/.npmrc": form,
                    "cache/_logs/2001-01-01T00_00_00_000Z-debug-0.log": "keep\n"},
                    env={"npm_config_logs_max": limit})


def prefix_precedence():
    for form in ("prefix=null\n", "prefix[]=dir\n", "[prefix]\nx=test\n"):
        for base in ("", "global-ignore-file=null\n"):
            for field in ("", "[editor]\nx=sample\n", "[cache]\nx=sample\n",
                          "[node-options]\nx=sample\n"):
                for args in (["--version", "--json"], ["prefix", "--json"], ["config", "list", "--json"]):
                    yield "prefix", Case(args, files={"home/.npmrc": base+form, "project/.npmrc": field},
                                         env={"npm_config_prefix": None})


def log_details():
    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "1"):
            for args in (["--help", "--timing"],
                         ["prefix", "--timing", "--json"], ["--timing"], ["--version", "--timing"],
                         ["completion", "--timing"],
                         ["prefix", "--color=always"]):
                yield "timing", Case(args, files={"home/.npmrc": form}, env={"npm_config_logs_max": limit})
    for f in ("logs-dir=true\n", "logs-dir[]=here\n", "[logs-dir]\nx=sample\n"):
        for limit in ("0", "1"):
            for args in (["prefix"], ["prefix", "--json"], ["prefix", "--timing"], ["--version"]):
                yield "timing", Case(args, files={"home/.npmrc": "extension-file=invalid\n"+f},
                                     env={"npm_config_logs_max": limit})
    for val in ("true", "false", "null", "local"):
        for args in (["prefix"], ["--version"], ["config", "list", "--json"]):
            yield "userconfig", Case(args, files={"project/.npmrc": f"userconfig={val}\nglobalconfig={val}\n"},
                        env={"npm_config_userconfig": None, "npm_config_globalconfig": None})


def mixed_sources():
    for key, where in (("userconfig", "user"), ("globalconfig", "global")):
        for form in (f"[{key}]\nx=sample\n", f"{key}[]=local\n", f"{key}=true\n",
                     f"{key}=null\n", f"{key}=false\n"):
            for args in (["config", "set", "tag=next"], ["config", "delete", "tag"],
                         ["config", "set", "tag=next", "--json"], ["config", "list"],
                         ["config", "get", "tag"], ["prefix"], ["config", "list", "--json"]):
                yield key, Case([*args, "--location="+where], files={"project/.npmrc": form,
                        "home/.npmrc": "tag=user\n", "prefix/etc/npmrc": "tag=global\n"},
                        env={"npm_config_userconfig": None, "npm_config_globalconfig": None})
    for left in ("true", "false", "null", "[]"):
        for right in ("true", "false", "null", "[]"):
            a = "userconfig[]=local\n" if left == "[]" else "userconfig="+left+"\n"
            b = "globalconfig[]=local\n" if right == "[]" else "globalconfig="+right+"\n"
            for args in (["prefix"], ["--version"], ["get", "tag"]):
                yield "userconfig", Case(args, files={"project/.npmrc": a+b},
                           env={"npm_config_userconfig": None, "npm_config_globalconfig": None})


def unusable_files():
    for key, where in (("userconfig", "user"), ("globalconfig", "global")):
        path = "project/.npmrc" if key == "userconfig" else "home/.npmrc"
        for form in (f"[{key}]\nx=sample\n", f"{key}[]=local\n", f"{key}=true\n",
                     f"{key}=null\n", f"{key}=false\n"):
            for args in (["config", "set", "tag=next"], ["config", "delete", "tag"], ["config", "set", "tag="],
                         ["config", "set", "tag=next", "--json"], ["config", "list"], ["config", "edit"],
                         ["config", "set", "unknown=abc"], ["config", "set", "color=maybe"],
                         ["config", "get", "tag"], ["prefix"], ["config", "list", "--json"]):
                files = {"home/.npmrc": "tag=user\n", "prefix/etc/npmrc": "tag=global\n",
                         "editor": "#!/bin/sh\nprintf invoked > \"$HOME/invoked\"\n"}
                files[path] = form
                yield key, Case([*args, "--location="+where], files=files,
                        executable=("editor",), env={"EDITOR": "{BASE}/editor",
                        "npm_config_userconfig": None, "npm_config_globalconfig": None})


def path_cases():
    yield from file_sources()
    yield from timed_loads()
    yield from path_defaults()
    yield from prefix_precedence()
    yield from log_details()
    yield from mixed_sources()
    yield from unusable_files()


def verbose_paths():
    for form in ("[logs-dir]\nx=sample\n", "logs-dir[]=log\n", "logs-dir=true\n"):
        for limit in ("0", "1"):
            for args in (["prefix", "--verbose"], ["prefix", "--loglevel=silly"],
                         ["prefix", "--loglevel=verbose", "--timing"]):
                yield Case(args, files={"home/.npmrc": form}, env={"npm_config_logs_max": limit})


def check_verbose_paths(npm, binary, run):
    """Verify the five JS call sites separately. Require every other byte and filesystem effect."""
    root = Path(tempfile.mkdtemp(prefix="config-log-stack-", dir=BIN.parent))
    npm_js = os.fsencode(npm / "lib/npm.js")
    entry_js = os.fsencode(npm / "lib/cli/entry.js")
    lead = b"npm verbose stack     at "
    sites = re.escape(lead) + rb"resolve \(node:path:[1-9]\d*:[1-9]\d*\)\n"
    sites += re.escape(
        lead + b"get logPath (" + npm_js + b":470:12)\n" +
        lead + b"#load (" + npm_js + b":168:18)\n" +
        lead + b"async Npm.load (" + npm_js + b":76:14)\n" +
        lead + b"async module.exports (" + entry_js + b":36:37)\n")
    cases = list(verbose_paths())
    if len(cases) != 18:
        raise AssertionError(("invalid logs-dir verbose coverage", len(cases)))
    for index, case in enumerate(cases):
        trace = root / str(index)
        trace.mkdir()
        ref, actual = run(npm, binary, case, trace)
        marker = b"npm error code ERR_INVALID_ARG_TYPE\n"
        before, after = actual[2].split(marker)
        assert actual[0] == 1 and actual[1] == b"" and lead not in actual[2], trace
        assert before.splitlines()[-1].startswith(
            b'npm verbose stack TypeError [ERR_INVALID_ARG_TYPE]: The "paths[0]" argument'), trace
        assert ref[:2] == actual[:2] and ref[3] == actual[3], trace
        assert re.fullmatch(re.escape(before) + sites + re.escape(marker + after), ref[2]), trace
    print("Config logs-dir: 18 verbose failures with five Node call sites independently verified.")
