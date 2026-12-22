"""npm exec / npx cache package.json is data, never the invoking project."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_exec import xcase, pair, TOOL, p


ROOT = ("predependencies", "dependencies", "postdependencies")
MEMBER = ("preinstall", "prepare", "install", "postinstall")
KEY = "cache/_npx/" + hashlib.sha512(b"./p.tgz").hexdigest()[:16] + "/"
REFUSED = b"""npm error code ESTRICTALLOWSCRIPTS
npm error --strict-allow-scripts: 1 package(s) have install scripts not covered by allowScripts:
npm error   w@1.0.0 (preinstall: echo preinstall >> hook; prepare: echo prepare >> hook; install: echo install >> hook; postinstall: echo postinstall >> hook)
npm error Review the listed scripts and update the applicable install-script policy before retrying.
npm error Matching source policy keys:
npm error   w: file:./w
npm error Log files were not written due to the config logs-max=0
"""


def hooks(events):
    return {k: f"echo {k} >> hook" for k in events}


def marker(events):
    return ("file", 0o644, "".join(x + "\n" for x in events).encode())


def check_exec_owners(npm, binary, isolated_env):
    blob = package_bytes(p, extra={"package/x": TOOL})
    flags = ["", " --strict-allow-scripts", " --ignore-scripts", " --dangerously-allow-all-scripts"]
    rows = list(product([binary, binary.with_name("vnpx")], [False, True], [False, True], flags))

    def compare(item):
        i, (tool, local, workspace, mode) = item
        meta = {"name": "cache-local", "version": "1.0.0"}
        data = {"project/p.tgz": blob}
        if local:
            meta["scripts"] = hooks(ROOT)
        if workspace:
            meta["workspaces"] = ["w"]
            member = {"name": "w", "version": "1.0.0", "scripts": hooks(MEMBER)}
            data[KEY + "w/package.json"] = json.dumps(member)
        data[KEY + "package.json"] = json.dumps(meta)
        cmd = "exec " if tool == binary else ""
        case = xcase(cmd + "--yes --no-audit" + mode + " -- ./p.tgz hi", bins={}, data=data)
        js, lean = pair(npm, tool, isolated_env, case, f"exec-owners-{i}")
        if js[0] != 0 or b"cwd:" not in js[1] or b"me-err" not in js[2]:
            raise AssertionError((i, js))
        expected = js[3].copy()
        for active, name, events in [(local, "hook", ROOT), (workspace, "w/hook", MEMBER)]:
            if active and mode != " --ignore-scripts":
                if expected.get(KEY + name) != marker(events):
                    raise AssertionError((i, name, js))
                if events == ROOT or mode != " --dangerously-allow-all-scripts":
                    del expected[KEY + name]
            elif KEY + name in expected:
                raise AssertionError((i, name, js))
        streams = js[:3]
        if workspace and mode == " --strict-allow-scripts":
            streams = (1, b"", REFUSED)
            # No installed files or lock updates survive a preflight refusal.
            expected = {k: v for k, v in expected.items() if not k.startswith(KEY)}
            expected[KEY + "w"] = ("dir",)
            for file in ["package.json", "w/package.json"]:
                expected[KEY + file] = ("file", 0o644, data[KEY + file].encode())
        if lean[:3] != streams or lean[3] != expected:
            raise AssertionError((i, item, js, lean))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(rows)))
    print(f"Exec cache ownership: {len(rows)} CLI checks including root hooks and declared workspaces.")
