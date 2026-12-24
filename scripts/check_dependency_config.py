"""workspaces/config/test/definitions/definitions.js, 'flatteners that populate flat.omit array'.

Observe unvalidated config, command validation and one fixture-owned lifecycle script.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from offline_pair import pair


VALUES = ["prod", "dev", "production", "development", "devOnly", "DEV", "PROD", "peer", "optional",
          "missing", "true", "false", "0", "1", "yes", "", "null", "undefined", " false ", "x,y"]
GET = "config get omit include only also dev optional production"
KEYS = ["omit", "include", "dev", "optional", "production", "only", "also"]
PKG = json.dumps({
    "name": "test", "version": "1.0.0",
    "scripts": {"show": "node -p 'JSON.stringify([process.env.NODE_ENV,"
                        "process.env.npm_config_include,process.env.npm_config_omit])'"},
})


def choice(args, user="", project="", env=None):
    files = {"project/package.json": PKG}
    if user:
        files["home/.npmrc"] = user
    if project:
        files["project/.npmrc"] = project
    return Case(args, files=files, env=env or {})


def scalar_cases():
    for key, val, suffix in product(KEYS, VALUES, ["", "[]"]):
        yield choice(GET, f"{key}{suffix}={val}\n")
    for key, val in product(KEYS, VALUES):
        yield choice(GET, env={f"npm_config_{key}": val})
        yield choice(GET + f" --{key}={val.strip()}")


def error_cases():
    for invalid, also, cmd in product(
            ["omit=true", "include=true", "[omit]\nx=1", "[include]\nx=1",
             "[only]\ntoString=x", "[also]\ntoString=x"],
            ["", "omit=dev", "production=true", "production=false", "optional=true",
             "optional=false", "also=dev", "dev=true"],
            [GET + " --json", "config list --json", "run show --json"]):
        yield choice(cmd, also + "\n" + invalid + "\n")


def conversion_cases():
    for key, val, cmd in product(
            KEYS, ["true", "false", "null", "undefined", "dev", "peer", "bad"],
            [GET + " --json", "config list --json", "get omit include --json", "run show --json"]):
        yield choice(cmd, f"{key}[]={val}\n{key}[]=dev\n")
    for key, val, cmd in product(
            ["omit", "include"], ["true", "false", "null", "undefined", "dev\n\noptional", "dev\n\ndev"],
            [GET, "config list --json", "get omit include --json", "run show --json"]):
        yield choice(cmd, env={f"npm_config_{key}": val})
    for first, second in product(
            ["omit=true", "include=true", "production=true\nomit=true", "[only]\ntype=a"],
            ["omit=peer", "include=optional", "production=false", "[also]\ntype=b"]):
        yield choice(GET + " --json", first + "\n", second + "\n")


def layered_cases():
    for user, project, flags in product(
            ["omit=dev", "include[]=optional", "production=true", "also=dev", "optional=false",
             "only=prod", "include[]=dev\nomit[]=peer"],
            ["omit=peer", "include=dev", "production=false", "dev=true", "only=prod", "optional=true"],
            ["", " --include=dev", " --omit=dev", " --production=false", " --optional=false"]):
        for cmd in [GET, "config list --json", "config list --long", "run show --silent"]:
            yield choice(cmd + flags, user + "\n", project + "\n")


def inherited_cases():
    for user, project, flags, cmd in product(
            ["", "only=prod", "omit[]=dev\nomit[]=peer", "production=false\nalso=development\ndev=true",
             "omit=peer\ninclude=dev", "also[]=dev", "include[]=optional\noptional=false"],
            ["omit=peer", "include=prod", "only=prod", "dev=true\nalso=dev",
             "production=false\noptional=true", "production=true\noptional=false"],
            ["", " --include=dev --omit=optional", " --production --also=dev --dev --no-optional"],
            ["config list --long", "run show --silent"]):
        for node in ["development", "production"]:
            yield choice(cmd + flags, user + "\n", project + "\n", {"NODE_ENV": node})
    for user, project, env, cmd in product(
            ["omit=dev", "include[]=peer\ninclude[]=dev", "optional=true", "also=dev"],
            ["production=false", "only=prod", "omit=dev\nproduction=true", "optional=false"],
            [{"npm_config_dev": "1"}, {"npm_config_production": "true", "npm_config_optional": "true"},
             {"npm_config_omit": "optional\n\ndev", "npm_config_include": "dev\n\npeer"}],
            ["config list --long --no-optional", "run show --silent", "get omit include --json"]):
        yield choice(cmd, user + "\n", project + "\n", env)


def global_cases():
    for site, user, project, cmd in product(
            ["omit=dev", "production=true", "dev=true\noptional=true", "also=dev\nomit=optional",
             "only=prod\noptional=false", "include[]=dev\ninclude[]=dev"],
            ["omit=peer", "optional=true", "production=false\nalso=dev"],
            ["dev=true", "include=dev\nproduction=true", "omit=dev\noptional=false"],
            ["config list --long --no-production", "config list --json --include=dev",
             "run show --silent --omit=peer", "run show --json --no-optional"]):
        env = {"npm_config_production": "false", "npm_config_include": "optional",
               "npm_config_dev": "true", "NODE_ENV": "test"}
        item = choice(cmd, user + "\n", project + "\n", env)
        yield Case(cmd, files={**item.files, "prefix/npmrc": site + "\n"}, env=env)


def check_dependency_config(npm, binary, isolated_env):
    cases = [*scalar_cases(), *error_cases(), *conversion_cases(),
             *layered_cases(), *inherited_cases(), *global_cases()]

    def check(row):
        index, case = row
        expected, actual = pair(npm, binary, isolated_env, case, index)
        if expected != actual:
            raise AssertionError((index, case, expected, actual))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(cases)))
    print(f"Dependency config: {len(cases)} CLI cases match (exit, stdout, stderr, filesystem).")
