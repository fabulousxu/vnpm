"""Config#validate vs the earlier Config#flat, as used by install and get.

Run only on local files. check_reify.pair keeps cache index timestamps and
checks their bounds for installs that actually pack a local dependency.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product

from check_cli import Case, check_cases, worker_count
from check_install_cli import sample, with_lock
from check_ls import files
from check_reify import pair


def boolean_cases():
    keys = ("audit", "save", "yes", "expect-results", "color", "browser", "package-lock", "ignore-scripts")
    inputs = ("0", "00", "0.0", "+0", "-0e1", "0x0", "0o0", "0b0", "-1e-324", "1e-324", "3e-324",
              "1.012", "Infinity", "null", "false", "0z0", "")
    for key, val in product(keys, inputs):
        yield Case(["get", key], files={"project/.npmrc": f"{key}={val}\n"})
        yield Case(["get", key], env={"npm_config_" + key.replace("-", "_"): val})
        yield Case(["get", key, f"--{key}={val}"])
        yield Case(["get", key], files={"home/.npmrc": f"{key}[]={val}\n{key}[]=true\n"})


APP = {
    "project/package.json": '{"name":"test","version":"1.0.0"}\n',
    "project/local/package.json": '{"name":"example","version":"1.0.0","bin":{"demo":"main.js"}}\n',
    "project/local/main.js": "#!/usr/bin/env node\n",
}
FLAGS = " --offline --no-audit --no-fund --ignore-scripts --json"
INSTALL = "install ./local" + FLAGS


def local_cases():
    keys = ("save", "package-lock", "bin-links", "dry-run", "package-lock-only", "save-exact", "save-dev",
            "save-optional", "save-peer", "save-bundle", "save-prod", "format-package-lock", "install-links")
    inputs = ("0.0", "0", "-0", "no", "true", "false", "false ", "null", "undefined", "1", "0o0", "3e-324",
              "", "0x0", "-1e-324")
    for key, val in product(keys, inputs):
        yield Case(INSTALL, files={**APP, "project/.npmrc": f"{key}={val}\n"})
        yield Case(INSTALL, files=APP, env={"npm_config_" + key.replace("-", "_"): val})

    for key in keys:
        # The CLI wins over the original value from any lower layer.
        for spelling, older in [("--no-", "0.0"), ("--", "false")]:
            yield Case(INSTALL + " " + spelling + key,
                       files={**APP, "home/.npmrc": f"{key}=true\n", "project/.npmrc": f"{key}={older}\n"})


def command_cases():
    app, local, linked, lock = sample()
    initial = {
        **with_lock(files({"": linked, "x": local}), lock),
        "project/node_modules/old/marker": "old",
    }
    commands = ("ci", "update", "update x", "prune", "dedupe", "find-dupes", "uninstall x", "install")
    keys = ("save", "package-lock", "dry-run", "package-lock-only", "format-package-lock", "bin-links",
            "save-peer", "omit-lockfile-registry-resolved")
    for cmd, key, value in product(commands, keys, ("0.0", "null", "false", "1", "undefined")):
        yield Case(cmd + FLAGS, files={**initial, "project/.npmrc": f"{key}={value}\n"}), False, None

    # ci.js reads the validated switch before cleanup. reify.js separately
    # uses the flat option. An invalid lock must always keep the old files.
    for layout, value, override, invalid in product(
            ("hoisted", "nested", "linked", "shallow"),
            ("0.0", "true", "false", "0", "-1e-324", "3e-324"),
            ("", "--dry-run", "--no-dry-run"), (False, True)):
        data = {**initial, "project/.npmrc": f"dry-run={value}\n"}
        if invalid:
            bad = {**app, "dependencies": {"x": "file:other", "y": "file:x"}}
            data.update(files({"": bad, "other": local}))
        keep = invalid or override == "--dry-run" or (not override and value in {"true", "3e-324"})
        cmd = f"ci{FLAGS} --install-strategy={layout} {override}"
        yield Case(cmd, files=data), invalid, keep


def check_config_switches(npm, binary, isolated_env):
    cases = list(boolean_cases())
    installs = list(local_cases())
    commands = list(command_cases())
    counts = len(cases), len(installs), len(commands)
    if counts != (544, 416, 464):
        raise AssertionError(("switch coverage", counts))
    check_cases("Boolean switch coercion", cases, npm, binary, isolated_env)

    def run(item):
        i, (case, invalid, keep) = item
        a, b = pair(npm, binary, isolated_env, case, f"switches-{i}")
        if a != b or a[0] != int(invalid):
            raise AssertionError((i, case, a, b))

        if keep is not None:
            marker = b[3].get("project/node_modules/old/marker")
            if keep and marker != ("file", 0o644, b"old") or not keep and marker is not None:
                raise AssertionError(("ci cleanup", case, keep, marker))

    jobs = [(case, False, None) for case in installs] + commands
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(run, enumerate(jobs)))
    print(f"Flattened switches: {len(installs)} installs and {len(commands)} command cases match.")
