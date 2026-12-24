"""Ordered child environments from @npmcli/config/lib/set-envs.js and npm.js.

Only isolated_env and fixture-owned variables reach the reader. In particular
PATH contains just the Node installation and standard system directories.
"""
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
from pathlib import Path
import shutil
import tempfile

from check_cli import Case, worker_count
from check_pkg import project
from offline_pair import pair
from reference import BIN


READER = "#!/usr/bin/env node\nconsole.log(JSON.stringify(Object.entries(process.env)))\n"


def scenarios():
    node = Path(shutil.which("node")).resolve()
    hosts = [
        {},
        {"npm_config_depth": "1", "npm_config_audit": "true", "npm_config_omit": "dev",
         "EDITOR": "vi", "NODE_ENV": "dev", "FOO": "a", "npm_package_name": "outer",
         "npm_lifecycle_script": "old", "X_VAR": "x"},
        {"COLOR": "0", "npm_config_npm_version": "older", "NODE": "old", "INIT_CWD": "old",
         "npm_command": "old", "npm_config_global_prefix": "/a", "NODE_ENV": "production",
         "npm_config_node_gyp": "other", "npm_execpath": "old", "npm_node_execpath": "old"},
        {"npm_config_tag": "beta", "NODE_ENV": "", "npm_package_json": "old",
         "npm_config_user_agent": "ua/{npm-version}", "npm_config_fund": "true",
         "npm_lifecycle_event": "old", "NODE_OPTIONS": "--no-warnings"},
    ]
    files = ["", "also=dev\npackage-lock=false\ntag=alpha\nnode-options=--no-warnings\n",
             "omit[]=dev\nomit[]=peer\nprogress=false\neditor=vi\naudit=false\n",
             "user-agent=ordered/{npm-version}\ncolor=never\ndepth=3\n"]
    flags = ["", " --tag=release --editor=vim --omit=dev --no-audit --depth=2 --color=always",
             " --no-fund --no-audit", " --include=dev --omit=optional --node-gyp=custom",
             " --user-agent=cli/{node-version} --omit=dev --omit=optional --fund",
             " --tag=alpha --no-color --no-progress --tag=latest"]
    for host, rc, options, command in product(hosts, files, flags, ["run test", "test"]):
        pkg = {"name": "app", "version": "1.2.3", "scripts": {"test": "echo example"},
               "config": {"a": 1, "b": ["x", False]}}
        yield Case(command + " --silent --offline --script-shell=./reader" + options,
                   files={**project(pkg), "project/reader": READER, "project/.npmrc": rc},
                   executable=("project/reader",), env={"PATH": str(node.parent) + os.pathsep + os.defpath,
                                                        **host})


def records(stream, path):
    rows = json.loads(stream)
    values = dict(rows)
    if (len(values) != len(rows) or values.get("npm_execpath") != str(path) or
            values.get("npm_lifecycle_event") != "test" or
            values.get("npm_lifecycle_script") != "echo example" or
            values.get("npm_package_config_b_1") != ""):
        raise AssertionError(("unexpected lifecycle recording", path, rows))
    return rows


def check_export_order(npm, binary, isolated_env):
    dest = BIN.parent / "lifecycle-raw"
    dest.mkdir(exist_ok=True)
    folder = Path(tempfile.mkdtemp(dir=dest, prefix="ordered-"))
    reference = npm / "bin/npm-cli.js"

    def one(job):
        i, case = job
        a, b = pair(npm, binary, isolated_env, case, "ordered-" + str(i))
        for name, result in [("npm", a), ("vnpm", b)]:
            for stream, data in zip(("stdout", "stderr"), result[1:3], strict=True):
                (folder / f"{i}-{name}-{stream}").write_bytes(data)
        if a[0] or b[0] or a[2:] != b[2:]:
            raise AssertionError(("ordered lifecycle", i, case.args, a[0], b[0], a[2], b[2], folder))
        left, right = records(a[1], reference), records(b[1], binary)
        # npm_execpath must point at each implementation's own executable.
        # Require its entire JSON pair exactly once, at the same position.
        def marker(path):
            return json.dumps(["npm_execpath", str(path)], separators=(",", ":"),
                              ensure_ascii=False).encode()

        original, replacement = marker(reference), marker(binary)
        if (a[1].count(original) != 1 or b[1].count(replacement) != 1 or
                a[1].replace(original, replacement) != b[1]):
            raise AssertionError(("lifecycle key order or value", i, case.args, left, right, folder))
        return 1

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(one, enumerate(scenarios())))
    if count != 192:
        raise AssertionError(("incomplete ordered environment matrix", count))
    print(f"Ordered lifecycle: {count} CLI pairs including both executable identities. Raw streams: {folder}")


# workspaces/config/test/definitions/definitions.js: user-agent,
# workspaces, workspaces derived. Both inputs may come from a different
# prototype than the object which triggers the final recomputation.
SOURCES = ("default", "global", "user", "project", "env", "cli")
WORKSPACES = ("", " --no-workspaces", " --workspaces", " -w child")
AGENT = """#!/usr/bin/env node
const e = process.env
console.log(JSON.stringify([e.npm_config_user_agent, e.npm_config_npm_version,
  e.npm_package_name, e.npm_lifecycle_event]))
"""


def agent_cases():
    for version, template, ws in product(SOURCES, SOURCES, WORKSPACES):
        pkg = {"name": "root", "version": "1.2.3", "workspaces": ["child"],
               "scripts": {"test": "node ./reader"}}
        child = {"name": "child", "version": "1.0.0", "scripts": pkg["scripts"]}
        files = {**project(pkg), "project/reader": AGENT, "project/child/reader": AGENT,
                 "project/child/package.json": json.dumps(child)}
        env, cli = {}, ""
        rc = {"global": "prefix/npmrc", "user": "home/.npmrc", "project": "project/.npmrc"}
        for source, key, value in [(version, "npm-version", "v-" + version),
                                   (template, "user-agent", template + "/{npm-version}/{workspaces}")]:
            if source in rc:
                path = rc[source]
                files[path] = files.get(path, "") + f"{key}={value}\n"
            elif source == "env":
                env["npm_config_" + key.replace("-", "_")] = value
            elif source == "cli":
                cli += f" --{key}={value}"
        yield version, template, ws, Case("run test --silent --offline" + ws + cli, files=files, env=env)


def check_agent_sources(npm, binary, isolated_env):
    installed = json.loads((npm / "package.json").read_text())["version"]

    def one(job):
        i, (version, template, ws, case) = job
        a, b = pair(npm, binary, isolated_env, case, "agent-layers-" + str(i))
        if a != b or a[0]:
            raise AssertionError(("user agent", version, template, ws, a[:3], b[:3], a[3] != b[3]))
        agent, actual, name, event = json.loads(a[1])
        direct = installed if version == "default" else "v-" + version
        visible = direct if ws or SOURCES.index(version) <= SOURCES.index(template) else installed
        workspace = ws in (" --workspaces", " -w child")
        selected = "child" if workspace else "root"
        if template == "default":
            shape = agent.startswith(f"npm/{visible} node/") and agent.endswith("workspaces/" + str(workspace).lower())
        else:
            shape = agent == f"{template}/{visible}/{str(workspace).lower()}"
        if not shape or [actual, name, event] != [direct, selected, "test"]:
            raise AssertionError(("user agent origin", version, template, ws, a[1], visible, direct))
        return 1

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(one, enumerate(agent_cases())))
    if count != 144:
        raise AssertionError(("incomplete user agent matrix", count))
    print(f"User agent origins: {count} exact across six sources and four workspace modes")
