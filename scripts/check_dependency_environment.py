"""Dependency flatteners and NODE_ENV across CLI lifecycle entry points.

All scripts are fixture-owned shell builtins recording only selected fields.
"""

from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from itertools import product

from check_cli import Case, worker_count
from check_ls import files
from check_reify import pair
from check_root_lifecycle import root


KEYS = ("npm_command", "npm_lifecycle_event", "npm_package_name", "NODE_ENV", "npm_config_omit",
        "npm_config_include", "npm_config_production", "npm_config_optional", "npm_config_dev")
# Environment values may contain newlines but never a zero byte.
TRACE = 'printf "%s\\000" ' + ' '.join(
    '"${' + key + '-<absent>}"' for key in KEYS) + ' >> trace'
SCRIPTS = dict.fromkeys(("preinstall", "install", "postinstall", "prepare", "pretest", "test",
                         "posttest", "preversion", "version", "postversion"), TRACE)


def sources():
    # Distinguish a production environment inherited by the caller from
    # one set by an earlier flattener then obscured by a later include.
    yield "", "", "", {}, ""
    yield "", "", "", {"NODE_ENV": "production"}, "--include=dev"
    yield "", "", "", {"NODE_ENV": "dev"}, "--omit=dev"
    yield "", "", "", {"NODE_ENV": ""}, "--omit=dev --include=dev"
    for site, local, host, flags in product(
            ("omit=dev", "omit=optional", "production=true\nalso=dev", "include[]=dev"),
            ("include=dev", "only=prod", "also=dev\ndev=true"),
            ({"NODE_ENV": "development"}, {"NODE_ENV": "test", "npm_config_omit": "dev\n\npeer"}),
            ("--production=false", "--omit=dev --include=dev", "--omit=dev --no-optional")):
        yield site, "omit=peer", local, host, flags


def examples():
    for site, user, local, env, flags in sources():
        extra = {k: v + "\n" for k, v in (("prefix/npmrc", site), ("home/.npmrc", user),
                                          ("project/.npmrc", local)) if v}
        opts = " --offline " + flags
        for cmd in ("install", "ci", "it", "cit", "version patch --no-git-tag-version --no-workspaces-update"):
            yield root(cmd + opts, scripts=SCRIPTS, extra=extra, env=env)
        members = {loc: {"name": name, "version": "1.0.0", "scripts": SCRIPTS}
                   for loc, name in (("", "root"), ("pkgs/a", "a"), ("pkgs/b", "b"))}
        members[""]["workspaces"] = ["pkgs/*"]
        data = {**files(members), **extra}
        for flags_ws in ("-w a", "--workspaces --include-workspace-root", ""):
            yield Case("run test --silent " + flags_ws + opts, files=data,
                       cwd="project" if flags_ws else "project/pkgs/b", env={"UV_THREADPOOL_SIZE": "1", **env})


def expected_env(case):
    # In these rows the user layer resets omit to peer. The project
    # either explicitly includes dev or selects production. An earlier
    # omission sticks even after a later layer includes dev.
    node = case.env.get("NODE_ENV", "<absent>")
    if case.files.get("prefix/npmrc") == "omit=dev\n":
        return "production"
    if case.files.get("project/.npmrc") == "only=prod\n" and case.files.get(
            "prefix/npmrc") == "omit=optional\n":
        return "production"
    if "prefix/npmrc" not in case.files and "--omit=dev" in case.args and "--include=dev" not in case.args:
        return "production"
    return node


def verify_scripts(case, result):
    command = case.args.split()[0]
    node = expected_env(case)
    hooks = ["preinstall", "install", "postinstall", "prepare"]
    tests = ["pretest", "test", "posttest"]
    owners = {"project/trace": "app"}
    if command == "run":
        hooks = tests
        owners = {"project/pkgs/a/trace": "a", "project/pkgs/b/trace": "b"}
        if "--workspaces" in case.args:
            owners["project/trace"] = "root"
        elif "-w a" in case.args:
            owners.pop("project/pkgs/b/trace")
        else:
            owners.pop("project/pkgs/a/trace")
    elif command == "version":
        hooks = ["preversion", "version", "postversion"]
    elif command in ("it", "cit"):
        hooks += tests
        command = "install-test" if command == "it" else "install-ci-test"
    observed = {k for k in result[3] if k.endswith("/trace")}
    if result[0] or observed != set(owners):
        raise AssertionError((case, result[:3], observed, owners))
    for key, owner in owners.items():
        values = result[3][key][2].decode().split("\0")
        if values[-1] or len(values) != len(hooks) * len(KEYS) + 1:
            raise AssertionError((case, key, values))
        first = [values[i:i + 4] for i in range(0, len(values) - 1, len(KEYS))]
        if first != [[command, hook, owner, node] for hook in hooks]:
            raise AssertionError((case, key, first, hooks, node))
    return node


def check_dependency_environment(npm, binary, isolated_env):
    def compare(row):
        i, case = row
        a, b = pair(npm, binary, isolated_env, case, f"dependency-env-{i}")
        if a != b:
            raise AssertionError((case, a, b))
        return verify_scripts(case, b)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        states = Counter(pool.map(compare, enumerate(examples())))
    print(f"Dependency environment: {sum(states.values())} CLI matches, script NODE_ENV {dict(states)}.")
