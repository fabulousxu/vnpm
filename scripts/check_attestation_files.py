"""Supplied provenance beats CI auto-attestation on the real, loopback-only CLI.

test/lib/commands/publish.js: "CLI config provenance-file takes precedence over
OIDC auto-provenance" and its publishConfig counterpart. Use a pre-existing
archive, an upstream attestation and the unchanged verifiers on both sides.
"""

import base64
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import tempfile

from check_cli import Case
from check_fetch import normalize_cache
from check_install_registry import integrity
from check_oidc import API
from check_publish_cli import project, route
from check_publish_provenance import PUBLIC
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN, ROOT, reference_command
from sigstore_runtime import EXPECTED, digest, install
import signed_repository as tuf
from test_ports import guard


STEM = "tuf-js-1.0.0"
ARCHIVE = STEM + ".tgz"
NAME = "tuf-js"
PACKAGE = NAME + "@1.0.0"
TARBALL = "/tuf-js/-/" + ARCHIVE
LOOKUP = "/identity?audience=npm%3A127.0.0.1"
GRANT = "Bearer fixture-grant"
PIN = "d5dc6c4301120f30022634dd607438c09d5ffe87fb8c02d629f2441d205651007fe544c9531f525ba1875e9e266752af7414490a91a3b2ca0f1468b886fc3cfc"
TARGETS = ("2.root.json", "timestamp.json", "snapshot.json", "targets.json", "targets/trusted_root.json")


def supplied(npm, package):
    path = npm / "test/fixtures/sigstore" / ("valid-" + package + "-attestations.json")
    items = json.loads(path.read_bytes())["attestations"]
    bundle, = [x["bundle"] for x in items if x["predicateType"].startswith("https://slsa.dev/")]
    return bundle


def archive(bundle):
    root = ROOT / "Tests/Fixtures/Provenance"
    path = root / ARCHIVE
    if path.resolve(strict=True) != path or not path.is_file():
        raise AssertionError("expected an ordinary pinned archive")
    contents = path.read_bytes()
    payload = json.loads(base64.b64decode(bundle["dsseEnvelope"]["payload"], validate=True))
    expected = [{"name": "pkg:npm/" + PACKAGE, "digest": {"sha512": PIN}}]
    if hashlib.sha512(contents).hexdigest() != PIN or payload["subject"] != expected:
        raise AssertionError("archive or upstream attestation changed")
    with tarfile.open(path, mode="r:gz") as reader:
        if reader.extractfile("package/LICENSE").read() != (root / "LICENSE").read_bytes():
            raise AssertionError("fixture license differs from the original archive")
    return contents


def registry_reply(repository, contents, setting):
    def respond(url, method, path, headers, body):
        if path.startswith(tuf.MIRROR):
            return tuf.serve(repository, method, path, headers, body)
        if (method, path) == ("GET", LOOKUP):
            return Reply({"value": PUBLIC["NPM_ID_TOKEN"]})
        if (method, path) == ("POST", API + NAME):
            return Reply({"token": "fixture-grant"})
        if (method, path) == ("GET", TARBALL):
            return Reply(contents)
        if method == "GET" and path == "/" + NAME and headers.get("authorization") != GRANT:
            # Exercise the source manifest, re-read and flattening code.
            # A registry manifest can carry settings without repacking
            # the signed archive. No fixture package code is loaded.
            pkg = {"name": NAME, "version": "1.0.0",
                   "publishConfig": {"provenance-file": setting},
                   "dist": {"tarball": url + TARBALL[1:], "integrity": integrity(contents)}}
            return Reply({"name": NAME, "versions": {"1.0.0": pkg}, "dist-tags": {"latest": "1.0.0"}})
        if path == "/" + NAME and method in ("GET", "PUT"):
            return route()(url, method, path, headers, body)
        raise AssertionError(("unexpected offline request", method, path))
    return respond


def sample(registry, repository, contents, bundle, other, direct, option):
    files = {k: v.replace("{AUTH_SCOPE}", registry.url.removeprefix("http:")) for k, v in project().items()}
    files["project/proof.json"] = json.dumps(bundle)
    files["project/other.json"] = json.dumps(other)
    if direct:
        files["project/" + ARCHIVE] = contents
    args = ["publish", "./" + ARCHIVE if direct else PACKAGE, "--ignore-scripts", "--fetch-retries=0"]
    if option:
        args.append("--provenance-file=" + option)
    env = {"GITHUB_ACTIONS": "true", "ACTIONS_ID_TOKEN_REQUEST_URL": registry.url + "identity",
           "ACTIONS_ID_TOKEN_REQUEST_TOKEN": "fixture-request"}
    case = tuf.attach(Case(args, files=files, env=env), registry.url, repository)
    # The publication library uses the provider's default cache, separate
    # from npm audit's cache. Only the HTTP transport is mapped to loopback.
    default = "home/.local/share/sigstore-js/tuf-repo-cdn.sigstore.dev/root.json"
    case.files[default] = case.files.pop(tuf.CACHE + "root.json")
    return case


def check_request(result, directory, url, direct, positive, contents, bundle):
    expected = []
    if not direct:
        expected += [("GET", path, "Bearer fixture-only")
                     for path in ("/tuf-js", "/tuf-js", TARBALL, "/tuf-js")]
    expected += [("GET", LOOKUP, "Bearer fixture-request"),
                 ("POST", API + NAME, "Bearer " + PUBLIC["NPM_ID_TOKEN"]),
                 ("GET", "/" + NAME, GRANT)]
    if positive:
        expected += [("GET", tuf.MIRROR + path, None) for path in TARGETS]
        expected.append(("PUT", "/" + NAME, GRANT))
    calls = [(m, p, h.get("authorization")) for m, p, h, _ in result.requests]
    if (calls != expected or any(body for m, _, _, body in result.requests if m != "PUT")
            or any("http://" + h["host"] + "/" != url for _, _, h, _ in result.requests)):
        raise AssertionError(("unexpected request sequence", directory, calls))
    if not positive:
        message = b"Provenance subject pkg:npm/sigstore@1.0.0 does not match the package: pkg:npm/tuf-js@1.0.0"
        if result.code != 1 or result.stdout or message not in result.stderr:
            raise AssertionError(("wrong package accepted", directory, result.code, result.stderr[-500:]))
        return
    if result.code or result.stdout != b"+ tuf-js@1.0.0\n":
        raise AssertionError(("publication status", directory, result.code, result.stderr[-500:]))
    body = json.loads(result.requests[-1][3])
    attached = body["_attachments"]
    if (list(attached) != [ARCHIVE, STEM + ".sigstore"]
            or base64.b64decode(attached[ARCHIVE]["data"], validate=True) != contents
            or json.loads(attached[STEM + ".sigstore"]["data"]) != bundle):
        raise AssertionError(("submitted archive or provenance changed", directory))


def check_attestation_files(npm, binary, isolated_env):
    bundle = supplied(npm, NAME)
    other = supplied(npm, "sigstore")
    contents = archive(bundle)
    repository = tuf.signed(npm, {"trusted_root.json": tuf.seed(npm, "trusted_root.json")})
    root = BIN.parent / "publish_files-raw"
    root.mkdir(exist_ok=True)
    reports = Path(tempfile.mkdtemp(dir=root))
    with tempfile.TemporaryDirectory(prefix="publish-files-", dir=npm.parent) as tmp:
        base = Path(tmp)
        runtime = install(npm, base / "app")
        target = base / "app/bin/vnpm"
        target.parent.mkdir()
        shutil.copy2(binary, target)
        good, bad = "./proof.json", "./other.json"
        for name, setting, option, positive in [
            ("cli", None, good, True), ("publishConfig", good, None, True),
            ("override", bad, good, True), ("wrong-cli", good, bad, False),
            ("wrong-config", bad, None, False),
        ]:
            direct = setting is None
            with Registry(registry_reply(repository, contents, setting)) as registry:
                case = sample(registry, repository, contents, bundle, other, direct, option)
                results = []
                for label, cmd in [("npm", reference_command(npm, case.args)), ("vnpm", [target])]:
                    directory = reports / name / label
                    directory.mkdir(parents=True)
                    work = base / "case"
                    output = run_cli(registry, work, case, guard([registry.server.server_port], cmd), isolated_env)
                    (directory / "stdout").write_bytes(output.stdout)
                    (directory / "stderr").write_bytes(output.stderr)
                    (directory / "code").write_text(str(output.code))
                    (directory / "requests.json").write_text(json.dumps([
                        (m, path, headers, base64.b64encode(body).decode())
                        for m, path, headers, body in output.requests]))
                    check_request(output, directory, registry.url, direct, positive, contents, bundle)
                    output.files = normalize_cache(output.files, directory, output.start, output.end, pacote=True)
                    results.append(output.result())
                    shutil.rmtree(work)
                compare_results(("signed archive", name, reports), *results)
        if digest(runtime) != EXPECTED:
            raise AssertionError("provider closure changed")
    print(f"Provenance files: 3 verified pairs and 2 wrong-subject rejections matched. Raw output in {reports}.")
