"""Scale package-envs.js flattening and set-envs.js insertion order on Linux."""
import json

from check_cli import Case
from check_pkg import project
from offline_pair import pair


# The interpreter and every input are fixture-owned. Values are read using
# predetermined key names in the benchmark. The differential suite also
# observes the original iteration order independently.
READER = """#!/usr/bin/python3 -I
import json, os, sys
tag = "npm_package_config_item_"
mode, count = sys.argv[2].split()
assert sys.argv[1] == "-c" and mode in ("read", "iterate")
items = {k: v for k, v in os.environ.items() if k.startswith(tag)}
assert len(items) == int(count)
keys = [tag + str(i) for i in range(int(count))]
if mode == "iterate":
    assert list(items) == keys
print(json.dumps([items[k] for k in keys]))
"""


def values(n):
    return ["v" + str(i) if i % 3 else "" for i in range(n)]


def workload(n, collision, mode="read"):
    items = ["v" + str(i) if i % 3 else False for i in range(n)]
    config = {f"item_{i}": f"initial {i}" for i in range(n)} if collision else {}
    config["item"] = items
    pkg = {"name": "scale", "version": "1.2.3", "config": config,
           "scripts": {"measure": f"{mode} {n}"}}
    return Case(["run", "measure", "--script-shell=./reader", "--silent", "--offline"],
                files={**project(pkg), "project/reader": READER}, executable=("project/reader",))


def workloads():
    return {f"{kind}-{n}": workload(n, kind == "collision")
            for kind in ("array", "collision") for n in (1, 256, 1024, 4096, 8192)}


def verify(label, a, b):
    n = int(label.rsplit("-", 1)[1])
    if a != b or a[0] or a[2] or json.loads(a[1]) != values(n):
        raise AssertionError(("lifecycle scale", label, a[0], b[0], a[2][:180], b[2][:180],
                              a[1][:180], b[1][:180], a[3] != b[3]))


def check_environment_scale(npm, binary, isolated_env):
    count = 0
    for mode in ("read", "iterate"):
        for n in (0, 1, 2, 127, 1024, 4096, 8192):
            for collision in (False, True):
                name = f"package-{mode}-{int(collision)}-{n}"
                case = workload(n, collision, mode)
                verify(name, *pair(npm, binary, isolated_env, case, name))
                count += 1
    if count != 28:
        raise AssertionError(count)
    print(f"Large script environments: {count} exact including all values and key order through 8192")
