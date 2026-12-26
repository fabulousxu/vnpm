"""Mirror npm's #8726 install.js and ci.js optional peer regressions on loopback."""

from collections import Counter
from dataclasses import replace
import hashlib
import json

from check_archive import package_bytes
from check_install_registry import integrity
from check_ls import files
from check_registry_cli import pair
from check_reify import install
from mock_registry import Reply, compare_results


def peer_case(command, fresh, *, known_length=False, with_integrity=False):
    # Keep the upstream names. In the fresh case addons-scanner is visited
    # before htmlhint places node-fetcher and invalidates the optional peer.
    if fresh:
        linter, scanner, hint, fetcher = "addons-linter", "addons-scanner", "htmlhint", "node-fetcher"
    else:
        linter, scanner, hint, fetcher = "linter", "scanner", "hint", "fetcher"
    app = {"name": "test-package", "version": "1.0.0"}
    root = {**app, "devDependencies": {linter: "1.0.0", hint: "1.0.0"}}
    metadata = {
        linter: {"dependencies": {scanner: "1.0.0"}},
        scanner: {"peerDependencies": {fetcher: "1.0.0"},
                  "peerDependenciesMeta": {fetcher: {"optional": True}}},
        hint: {"dependencies": {fetcher: "^1.0.0"}},
        fetcher: {},
    }
    selected = "1.1.0" if command == "ci" else "1.0.0"
    initial = files({"": root})
    packages = {"": root}
    documents = {}
    tarballs = {}
    expected = Counter()
    for name, extra in metadata.items():
        versions = ["1.0.0", "1.1.0"] if name == fetcher else ["1.0.0"]
        documents[name] = {}
        if fresh or (name == fetcher and command == "install"):
            # Upstream's nock omits Content-Length. Arborist then fetches
            # this packument twice, once per distinct dependency spec.
            expected["/" + name] = 2 if fresh and name == fetcher and not known_length else 1
        for version in versions:
            manifest = {"name": name, "version": version, **extra}
            path = f"/{name}/-/{name}-{version}.tgz"
            blob = package_bytes(manifest)
            documents[name][version] = manifest, path, integrity(blob) if with_integrity else None
            if name != fetcher or version == selected:
                expected[path] = 1
                tarballs[path] = blob
            if version == versions[-1]:
                packages["node_modules/" + name] = {
                    "version": version, "resolved": "https://registry.npmjs.org" + path,
                    "dev": True, **extra,
                }
    if not fresh:
        initial["project/package-lock.json"] = json.dumps({
            **app, "lockfileVersion": 3, "requires": True, "packages": packages,
        })

    def respond(base, method, path, headers, body):
        if method != "GET" or body or path not in expected:
            return Reply({"error": "unexpected optional peer fixture request"}, 404)
        if path in tarballs:
            return Reply(tarballs[path])
        name = path[1:]
        versions = {}
        for v, (pkg, url, digest) in documents[name].items():
            dist = {"tarball": base + url[1:]}
            if digest:
                dist["integrity"] = digest
            versions[v] = {**pkg, "dist": dist}
        return Reply({"name": name, "dist-tags": {"latest": max(versions)}, "versions": versions},
                     content_length=known_length)

    return install(command + " --maxsockets=1", initial), respond, fetcher, selected, expected


def check_peer_optional_install(npm, binary, isolated_env):
    for command, fresh, known_length in [
            ("install", False, False), ("install", True, False), ("ci", False, False),
            ("install", True, True)]:
        case, serve, fetcher, selected, expected = peer_case(command, fresh, known_length=known_length)
        label = f"issue-8726-{command}-{'fresh' if fresh else 'locked'}"
        if known_length:
            label += "-content-length"
        a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env)
        compare_results(label, a, b)
        for implementation, (code, _, stderr, tree, requests) in [("npm", a), ("vnpm", b)]:
            paths = Counter(path for _, path, _, _ in requests)
            if code or paths != expected:
                raise AssertionError((label, implementation, code, stderr, paths, expected))
            lock = tree["project/package-lock.json"][2]
            location = "node_modules/" + fetcher
            locked = json.loads(lock)["packages"][location]["version"]
            installed = json.loads(tree["project/" + location + "/package.json"][2])["version"]
            if (locked, installed) != (selected, selected):
                raise AssertionError((label, implementation, locked, installed, selected))
            if command == "ci" and lock != case.files["project/package-lock.json"].encode():
                raise AssertionError((label, implementation, "ci modified the input lock"))
    print("Optional peers (#8726): locked install, fresh install with and without length, and ci match.")
    check_mixed_integrity(npm, binary, isolated_env)
    check_document_boundaries(npm, binary, isolated_env)


def check_document_boundaries(npm, binary, isolated_env):
    # Pin the raw HTTP size. Both sides can reuse a packument across the
    # two specs below one million bytes, including the weight change at 10k.
    for length, reads in ((9999, 1), (10000, 1), (999999, 1), (1000000, 2), (1000001, 2)):
        case, serve, package, selected, expected = peer_case("install", True, known_length=True)
        label = f"optional-peer-document-{length}"
        key = "/" + package
        expected[key] = reads

        def route(base, method, path, headers, body):
            out = serve(base, method, path, headers, body)
            if path != key:
                return out
            data = json.dumps(out.body | {"padding": ""}, separators=(",", ":")).encode()
            payload = data[:-2] + b"x" * (length - len(data)) + data[-2:]
            if len(payload) != length or not out.content_length:
                raise AssertionError(("packument byte size", length, len(payload)))
            return replace(out, body=payload)

        a, b = pair("install_registry", (label, (case, route)), npm, binary, isolated_env)
        compare_results(label, a, b)
        for side, (code, _, err, tree, requests) in (("npm", a), ("vnpm", b)):
            paths = Counter(path for _, path, _, _ in requests)
            if code or paths != expected:
                raise AssertionError((label, side, err, paths, expected))
            installed = json.loads(tree["project/node_modules/" + package + "/package.json"][2])
            locked = json.loads(tree["project/package-lock.json"][2])["packages"]["node_modules/" + package]
            if (installed["version"], locked["version"]) != (selected, selected):
                raise AssertionError((label, side, installed, locked))
    print("Optional peers: 5 exact metadata lengths and repeated reads match.")


def check_mixed_integrity(npm, binary, isolated_env):
    # Derived cases. The original registry fixture does not supply integrity.
    # Only the newly resolved version has a digest, so its cache lookup can
    # delay the request behind other archives. Pin one socket and one worker.
    blob = package_bytes({"name": "fetcher", "version": "1.0.0"})
    sha = hashlib.sha512(blob).hexdigest()
    cached = f"cache/_cacache/content-v2/sha512/{sha[:2]}/{sha[2:4]}/{sha[4:]}"
    target = "/fetcher/-/fetcher-1.0.0.tgz"
    hint = "/hint/-/hint-1.0.0.tgz"
    direct = [hint, "/scanner/-/scanner-1.0.0.tgz", "/linter/-/linter-1.0.0.tgz"]
    for variant in ("cold", "warm", "online", "warm-online", "hint", "fetcher", "both", "corrupt"):
        case, serve, *_ = peer_case("install", False, with_integrity=True, known_length=True)
        label = "mixed-integrity-" + variant
        warm, online = variant.startswith("warm"), variant.endswith("online")
        if warm:
            case = replace(case, files={**case.files, cached: blob})
        if online:
            case = replace(case, args=case.args + " --prefer-online")
        expected = ["/fetcher", *direct]
        if online:
            expected.insert(1, target)
        elif not warm:
            expected.append(target)
        if variant == "corrupt":
            expected.append(target)  # pacote retries once on bad data

        def route(base, method, path, headers, body):
            if path == target and variant == "corrupt":
                return Reply(package_bytes({"name": "fetcher", "version": "1.1.0"}))
            if path == target and variant in ("fetcher", "both"):
                return Reply({"error": "fetcher error"}, 404)
            if path == hint and variant in ("hint", "both"):
                return Reply({"error": "hint error"}, 404)
            return serve(base, method, path, headers, body)

        a, b = pair("install_registry", (label, (case, route)), npm, binary, isolated_env)
        compare_results(label, a, b)
        for side, (code, _, stderr, tree, requests) in [("npm", a), ("vnpm", b)]:
            if [p for _, p, _, _ in requests] != expected:
                raise AssertionError((label, side, requests, expected))
            for method, path, headers, body in requests:
                wanted = integrity(blob) if path == target else None
                if method != "GET" or body or headers.get("pacote-integrity") != wanted:
                    raise AssertionError((label, side, method, path, headers, body))
            lock = "project/package-lock.json"
            if variant in ("hint", "fetcher", "both", "corrupt"):
                # The first failure in visit order is fetcher, even when
                # hint is the first request to receive an error response.
                if variant == "corrupt":
                    error = b"npm error code EINTEGRITY"
                else:
                    error = b"hint error" if variant == "hint" else b"fetcher error"
                    if b"npm error code E404" not in stderr:
                        raise AssertionError((label, side, stderr))
                if code != 1 or error not in stderr:
                    raise AssertionError((label, side, code, stderr))
                if tree[lock][2] != case.files[lock].encode() or any(
                        k.startswith("project/node_modules/") for k in tree):
                    raise AssertionError((label, side, "failed install published files"))
            else:
                entry = json.loads(tree[lock][2])["packages"]["node_modules/fetcher"]
                pkg = json.loads(tree["project/node_modules/fetcher/package.json"][2])
                if code or entry["integrity"] != integrity(blob) or pkg["version"] != "1.0.0":
                    raise AssertionError((label, side, code, stderr, entry, pkg))
    print("Mixed integrity: 8 cache, ordering, error and integrity cases match.")
