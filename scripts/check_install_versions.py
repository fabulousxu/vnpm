"""reify.js: installed descendants without dist URLs need exact metadata before extraction."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from urllib.parse import unquote

from check_cli import worker_count
from check_archive import package_bytes
from check_install_registry import integrity, route
from check_peer_scope import catalog_route
from check_ls import files
from check_registry_cli import pair
from check_reify import install
from check_slot_replacement import fixture, scenarios
from mock_registry import Reply, compare_results


def source(doc, shape, digest, mode):
    replies = {}
    for name, versions in doc["registry"].items():
        choices = versions["versions"]
        version = "1.0.0" if name == "bar" and shape != "bump" else max(choices)
        url = "{URL}" + name + "/-/" + name.split("/")[-1] + "-" + version + ".tgz"
        replies[name] = route(choices[version], digest if name == "foo" else "sha512", url=url)

    def serve(url, method, path, headers, body):
        name = unquote(path[1:].split("/-/")[0])
        archive = path.endswith(".tgz")
        if archive:
            if mode in ("tar", "all") or mode == "tar-" + name or (
                    mode.startswith("fail-") and (name == "foo" or mode == "fail-tar-" + name)):
                return Reply({"error": "missing"}, 404)
        elif name in ("bar", "kid"):
            if mode in (name, "both", "all", "fail-" + name):
                return Reply({"error": "missing"}, 404)
            if "install-v1" in headers["accept"] and (mode in ("recover-" + name, "recover-both") or
                    (mode in ("recover-error", "retry-error") and name == "bar")):
                return Reply({"error": "compact unavailable"}, 404)
            if (mode == "both-target" or name == "kid" and mode == "recover-error" or
                    name == "bar" and mode in ("target", "fail-target", "retry-error")):
                return Reply({"name": name, "dist-tags": {"latest": "2.0.0"},
                              "versions": {"2.0.0": {"name": name, "version": "2.0.0"}}})
        return replies[name](url, method, path, headers, body)

    return serve


def jobs():
    for key, doc in scenarios():
        old, new, shape, cmd, layout = key
        if old == new or cmd == "old-update" or shape == "missing":
            continue
        args = {"install": "install", "update": "update " + new}.get(cmd, "install " + new + "@2")
        yield (args, old, new, shape, layout, doc, "sha512", False, "ok")
    for shape in ("same", "leaf"):
        old, new, layout = "FOO", "foo", "hoisted"
        doc = fixture(old, new, shape, "install", layout)
        modes = ["ok", "bar", "tar-bar", "target", "tar-foo", "fail-bar", "fail-tar-bar", "fail-target"]
        if shape == "same":
            options = [("sha512", False)]
        else:
            modes = ["ok", "bar", "kid", "both", "tar", "all", "target", "recover-bar", "recover-kid",
                     "recover-both", "both-target", "recover-error", "retry-error"]
            options = product(("sha512", None), (False, True))
        for digest, online in options:
            for mode in modes:
                yield ("install", old, new, shape, layout, doc, digest, online, mode)


def check_install_versions(npm, binary, isolated_env):
    def run(item):
        i, (cmd, old, new, shape, layout, doc, digest, online, mode) = item
        label = f"install-version-{i}-{mode}"
        flags = " --maxsockets=1 --no-fund --fetch-retries=0 --install-strategy=" + layout
        if online:
            flags += " --prefer-online"
        data = files({"": doc["pkg"], **doc["nodes"]})
        case = install(cmd + flags, data)
        serve = source(doc, shape, digest, mode)
        a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env)
        compare_results(label, a, b)
        code, out, err, state, requests = b
        if mode not in ("ok", "recover-bar", "recover-kid", "recover-both"):
            target = mode in ("target", "both-target", "recover-error", "retry-error")
            if code != 1 or json.loads(out)["error"]["code"] != ("ETARGET" if target else "E404"):
                raise AssertionError((label, code, out, err))
            if ("project/package-lock.json" in state or "project/node_modules/.package-lock.json" in state
                    or "project/node_modules/" + new in state or
                    any(state[p][2] != content.encode() for p, content in data.items())):
                raise AssertionError((label, "modified project after failure"))
            return
        packages = json.loads(state["project/package-lock.json"][2])["packages"]
        slot = "node_modules/" + new
        if (code or packages[slot]["version"] != "2.0.0" or "project/node_modules/" + old in state
                or json.loads(state["project/" + slot + "/package.json"][2])["version"] != "2.0.0"):
            raise AssertionError((label, code, out, err, packages))
        if mode.startswith("recover-"):
            for name in (["bar", "kid"] if mode == "recover-both" else [mode.removeprefix("recover-")]):
                accepts = [r[2]["accept"] for r in requests if r[1] == "/" + name]
                if len(accepts) != 2 or "install-v1" not in accepts[0] or accepts[1] != "application/json":
                    raise AssertionError((label, name, accepts))

    fixtures = list(jobs())
    if len(fixtures) != 204:
        raise AssertionError(len(fixtures))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(run, enumerate(fixtures)))
    print("Installed versions: 144 replacements and 60 metadata, archive and retry cases match.")
    check_optional_versions(npm, binary, isolated_env)


# The lock may have URLs for either branch, both versions may need a
# packument, and either transfer can fail. Keep both visit orders.
def mixed_case(shape, mode, reversed_order):
    required, optional = ("left", "right") if not reversed_order else ("right", "left")
    root = {"name": "app", "version": "1.0.0", "dependencies": {required: "1"},
            "optionalDependencies": {optional: "1"}}
    docs = {name: {"1.0.0": {}} for name in ("left", "right")}
    serve = catalog_route(docs)
    packages = {"": root}
    for name in docs:
        item = {"version": "1.0.0"}
        if name == optional:
            item["optional"] = True
        if shape != "both" and (shape == "optional") != (name == optional):
            blob = package_bytes({"name": name, "version": "1.0.0"})
            item.update(resolved=f"{{URL}}{name}/-/{name}-1.0.0.tgz", integrity=integrity(blob))
        packages["node_modules/" + name] = item
    data = files({"": root})
    lock = {"name": "app", "version": "1.0.0", "lockfileVersion": 3, "requires": True, "packages": packages}
    data["project/package-lock.json"] = json.dumps(lock)

    def reply(url, method, path, headers, body):
        name = path.split("/")[1]
        if path.endswith(".tgz"):
            if mode == "all-tar" or (mode == "optional-tar" and name == optional) or (
                    mode == "required-tar" and name == required):
                return Reply({"error": "archive missing"}, 404)
        elif mode == "recover" and "install-v1" in headers["accept"]:
            return Reply({"error": "retry full"}, 404)
        elif mode in ("metadata", "target"):
            if mode == "metadata":
                return Reply({"error": "metadata missing"}, 404)
            return Reply({"name": name, "dist-tags": {"latest": "2.0.0"},
                          "versions": {"2.0.0": {"name": name, "version": "2.0.0"}}})
        return serve(url, method, path, headers, body)

    return install("ci --no-fund --fetch-retries=0 --no-progress --maxsockets=1", data), reply


def check_optional_versions(npm, binary, isolated_env):
    def run(item):
        i, (shape, mode, reverse) = item
        label = f"install-optional-version-{i}-{mode}"
        case, serve = mixed_case(shape, mode, reverse)
        a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env)
        compare_results(label, a, b)
        code, out, _, tree, requests = b
        required, optional = ("left", "right") if not reverse else ("right", "left")
        if tree["project/package-lock.json"][2] != case.files["project/package-lock.json"].replace(
                "{URL}", "http://" + requests[0][2]["host"] + "/").encode():
            raise AssertionError((label, "ci changed the project lock"))
        fatal = mode in ("required-tar", "all-tar") or (mode in ("metadata", "target") and shape != "optional")
        if code != int(fatal):
            raise AssertionError((label, code, out))
        if fatal:
            reason = "ETARGET" if mode == "target" else "E404"
            if json.loads(out)["error"]["code"] != reason or "project/node_modules/.package-lock.json" in tree:
                raise AssertionError((label, out, tree.keys()))
        else:
            expected = {required} if mode in ("optional-tar", "metadata", "target") else {required, optional}
            for name in (required, optional):
                path = f"project/node_modules/{name}/package.json"
                if (path in tree) != (name in expected):
                    raise AssertionError((label, name, tree.keys()))
        if mode == "recover":
            for name in (required, optional):
                if shape == "both" or (shape == "optional") == (name == optional):
                    accepts = [r[2]["accept"] for r in requests if r[1] == "/" + name]
                    if len(accepts) != 2 or "install-v1" not in accepts[0] or accepts[1] != "application/json":
                        raise AssertionError((label, name, accepts))
        return code

    modes = ["ok", "optional-tar", "required-tar", "all-tar", "recover", "target", "metadata"]
    cases = list(product(["optional", "required", "both"], modes, [False, True]))
    with ThreadPoolExecutor(worker_count()) as pool:
        results = list(pool.map(run, enumerate(cases)))
    if (len(results), sum(results)) != (42, 20):
        raise AssertionError(results)
    print("Optional versions: 22 successful installs and 20 required failures match including all requests.")
