"""Quoted JSON in npmrc, from ini.parse through Config#load to command dispatch."""

from itertools import product

from check_cli import Case, check_cases
from check_config_switches import APP, INSTALL
from check_dependency_config import choice


NUMBERS = ("0", "-0", "1", "-1", "0.5", "1e2", "-1e-324", "3e-324", "9007199254740993", "1e309", "-1e400")


def dependency_cases():
    # workspaces/config/lib/definitions/definitions.js, buildOmitList.
    for key in ("omit", "include"):
        commands = (f"config get {key}", "config list --json", "get omit include --json", "run show --json")
        extra = ("", "omit=peer", "include=dev", "production=true", "production=false", "optional=true")
        for number, other, cmd in product(NUMBERS, extra, commands):
            if not other.startswith(key + "="):
                yield choice(cmd, f"{key}='{number}'\n{other}\n")
        for number, cmd in product(NUMBERS, commands):
            yield choice(cmd, f"{key}[]='{number}'\n{key}[]=dev\n")


def extreme_cases():
    # JSON.stringify and ini.stringify project non-finite numbers to null.
    # parse-field.js and the flatteners see the original values first.
    keys = ("depth", "fetch-retries", "script-shell", "save", "tag", "diff", "before", "omit", "include",
            "save-prefix", "init-version", "provenance-file", "lockfile-version", "browser", "color", "maxsockets")
    for key, number in product(keys, ("1e309", "-1e400", "1.7976931348623157e308", "1e99999999")):
        for content in (f"{key}='{number}'", f"{key}[]='{number}'\n{key}[]=1", f"{key}='[[{number}],null,{number}]'"):
            for cmd in (["config", "get", key], ["get", key], ["config", "list", "--json"],
                        ["config", "set", "description=false"]):
                yield Case(cmd, files={"home/.npmrc": content + "\n"})


def install_cases():
    # Keep both the early failures and successful installs. A wrong exit or
    # any unexpected manifest, module, link or lockfile change fails the pair.
    for key, number, path in product(("omit", "include"), NUMBERS, ("home/.npmrc", "project/.npmrc")):
        for field in (key, key + "[]"):
            yield Case(INSTALL, files={**APP, path: f"{field}='{number}'\n"})


def check_quoted_numbers(npm, binary, isolated_env):
    for name, fn in (("Numeric dependency config", dependency_cases), ("Quoted config numbers", extreme_cases),
                     ("Numeric install config", install_cases)):
        check_cases(name, list(fn()), npm, binary, isolated_env)
