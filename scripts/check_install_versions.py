"""reify.js: installed descendants without dist URLs need exact metadata before extraction."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from urllib.parse import unquote

from check_cli import worker_count
from check_install_registry import route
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
