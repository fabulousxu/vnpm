"""Offline publication with the service responses from mock-registry/lib/provenance.js."""

import base64
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case
from check_fetch import normalize_cache
from check_oidc import API
from check_publish_cli import project, route
from check_publish_provenance import GITLAB, PUBLIC
from mock_registry import Registry, Reply, run_cli
from reference import BIN, REVISION, ROOT, SOURCE
from sigstore_runtime import EXPECTED, digest, install
from test_ports import guard


SERVICE = ROOT / "scripts/js/attestation-services.cjs"
PACKAGE = {"name": "@npmcli/test-package", "version": "1.0.0"}
STEM = "@npmcli/test-package-1.0.0"
KEY = "@npmcli%2ftest-package"


def fixtures(base, env):
    # Only the fixed original test fixture is exported. No command or
    # module lookup ever executes in the source checkout.
    source = base / "provenance.cjs"
    source.write_bytes(subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "show", REVISION + ":mock-registry/lib/provenance.js"]))
    js = "process.stdout.write(JSON.stringify(require(process.argv[1]).fixtures(process.argv[2])))"
    command = ["node", "--no-global-search-paths", "-e", js, SERVICE, source]
    raw = subprocess.run(guard([], command), cwd=base, env=env, timeout=20, capture_output=True)
    if raw.returncode or raw.stderr:
        raise AssertionError(("mock service responses", raw.returncode, raw.stderr))
    return json.loads(raw.stdout)


def programs(npm, binary, base, runtime, data, raw):
    # The subprocess normally invokes Node with an empty environment.
    # Supply the same test-only HTTP responses to both sides at the Node
    # executable boundary. Do not edit the provider tree or the CLI.
    node = Path(shutil.which("node")).resolve(strict=True)
    tools = base / "tools"
    tools.mkdir(exist_ok=True)
    for key, directory in (("npm", npm), ("vnpm", runtime)):
        preload = base / (key + ".cjs")
        record = raw / key / "signed.json"
        record.parent.mkdir(parents=True)
        args = ", ".join(map(json.dumps, (str(directory), str(record), data)))
        preload.write_text("require(" + json.dumps(str(SERVICE)) + ").transport(" + args + ")\n")
    wrapper = tools / "node"
    wrapper.write_text("#!/bin/sh\n" +
                       'if [ "$PWD" = ' + shlex.quote(str(runtime)) + ' ]; then\n' +
                       "  exec " + shlex.join([str(node), "--require", str(base / "vnpm.cjs")]) + ' "$@"\n' +
                       'fi\nexec ' + shlex.quote(str(node)) + ' "$@"\n')
    wrapper.chmod(0o700)
    return [("npm", [node, "--no-global-search-paths", "--require", base / "npm.cjs", npm / "bin/npm-cli.js"]),
            ("vnpm", [binary])]


def check_calls(result, github, explicit, url, files):
    identity = (PUBLIC if github else GITLAB)["NPM_ID_TOKEN"]
    grant = "Bearer fixture-grant"
    lookup = ("GET", "/-/package/" + KEY + "/visibility", grant)
    expected = []
    if github:
        expected.append(("GET", "/identity?audience=npm%3A127.0.0.1", "Bearer fixture-request"))
    expected.append(("POST", API + KEY, "Bearer " + identity))
    if not explicit:
        expected.append(lookup)
    expected.extend([("GET", "/" + KEY, grant), lookup])
    if github:
        expected.append(("GET", "/identity?audience=sigstore", "Bearer fixture-request"))
    expected.append(("PUT", "/" + KEY, grant))
    calls = [(m, p, h.get("authorization")) for m, p, h, _ in result.requests]
    if (calls != expected or any(body for *_, body in result.requests[:-1])
            or any("http://" + h["host"] + "/" != url for _, _, h, _ in result.requests)):
        raise AssertionError(("identity and publication sequence", github, explicit))
    for name, contents in files.items():
        if result.files[name][2] != contents.encode():
            raise AssertionError(("fixture configuration changed", name))
    provider = "GitHub Actions" if github else "GitLab CI"
    line = "npm notice publish Signed provenance statement with source and build information from "
    log = "npm notice publish Provenance statement published to transparency log: "
    if not result.stderr.endswith((line + provider + "\n" + log +
                                   "https://search.sigstore.dev/?logIndex=2513258\n").encode()):
        raise AssertionError(("publication notices", github, explicit))


def inspect_upload(result, raw):
    method, path, headers, body = result.requests[-1]
    if method != "PUT" or path != "/" + KEY or headers.get("authorization") != "Bearer fixture-grant":
        raise AssertionError(("unexpected registry operation", method, path))
    (raw / "upload.json").write_bytes(body)
    doc = json.loads(body)
    files = doc["_attachments"]
    if list(files) != [STEM + ".tgz", STEM + ".sigstore"]:
        raise AssertionError(("attachments", list(files)))
    content = base64.b64decode(files[STEM + ".tgz"]["data"], validate=True)
    attached = files[STEM + ".sigstore"]
    bundle = json.loads(attached["data"])
    receipt = json.loads((raw / "signed.json").read_bytes())
    envelope = bundle["dsseEnvelope"]
    if envelope != json.loads(receipt["envelope"]) or bundle["mediaType"] != attached["content_type"]:
        raise AssertionError("the submitted envelope differs from the independently checked signer request")
    payload = json.loads(base64.b64decode(envelope["payload"], validate=True))
    expected = {"name": "pkg:npm/%40npmcli/test-package@1.0.0",
                "digest": {"sha512": hashlib.sha512(content).hexdigest()}}
    if payload["subject"] != [expected]:
        raise AssertionError(("subject", payload["subject"]))
    if (headers["content-length"] != str(len(body)) or
            attached["length"] != len(attached["data"].encode("utf-16-le")) // 2):
        raise AssertionError("incorrect request or attachment length")
    # The ephemeral signature is different on every invocation. Preserve
    # the original bytes and remove only that verified value and the two
    # independently checked lengths. Compare all other bytes unchanged.
    signature, = envelope["signatures"]
    value = signature["sig"].encode()
    count = b'"length":' + str(attached["length"]).encode() + b'}'
    if not value or body.count(value) != 1 or body.count(count) != 1:
        raise AssertionError("ambiguous variable field in the registry payload")
    stable = body.replace(value, b"<verified-signature>").replace(count, b'"length":0}')
    result.requests[-1] = (method, path, {**headers, "content-length": str(len(stable))}, stable)
    return receipt["publicKey"]


def check_attestation_services(npm, binary, isolated_env):
    # test/lib/commands/publish.js "default registry success github",
    # "default registry success gitlab" and "setting provenance true".
    with tempfile.TemporaryDirectory(prefix="publish-services-", dir=npm.parent) as directory:
        base = Path(directory)
        env = isolated_env(base)
        data = fixtures(base, env)
        runtime = install(npm, base / "app")
        target = base / "app/bin/vnpm"
        target.parent.mkdir()
        shutil.copy2(binary, target)
        reports = BIN.parent / "publish_services-raw"
        reports.mkdir(exist_ok=True)
        reports = Path(tempfile.mkdtemp(dir=reports))
        for name, explicit in (("github", False), ("gitlab", False), ("github", True)):
            github = name == "github"

            def reply(url, method, path, headers, body):
                if path == "/identity?audience=npm%3A127.0.0.1":
                    return Reply({"value": PUBLIC["NPM_ID_TOKEN"]})
                if path == "/identity?audience=sigstore":
                    return Reply({"value": data["identity"]})
                if path == API + KEY:
                    return Reply({"token": "fixture-grant"})
                if path == "/-/package/" + KEY + "/visibility":
                    return Reply({"public": True})
                if path == "/" + KEY and method in ("GET", "PUT"):
                    return route()(url, method, path, headers, body)
                raise AssertionError(("unexpected request", method, path))

            with Registry(reply) as registry:
                url = registry.url
                files = {k: v.replace("{AUTH_SCOPE}", url.removeprefix("http:")) for k, v in project(PACKAGE).items()}
                if explicit:
                    files["home/.npmrc"] += "provenance=true\n"
                values = ({k: str(v).lower() if isinstance(v, bool) else v for k, v in data["globals"].items()}
                          if github else GITLAB | {"SIGSTORE_ID_TOKEN": data["identity"],
                          "CI_PROJECT_URL": "https://gitlab.example.invalid/test", "CI_JOB_ID": "42",
                          "CI_PIPELINE_ID": "1", "CI_CONFIG_PATH": "pipeline.yml", "CI_COMMIT_SHA": "abc"})
                if github:
                    values["ACTIONS_ID_TOKEN_REQUEST_URL"] = url + "identity"
                values["PATH"] = str(base / "tools") + os.pathsep + env["PATH"]
                sample = Case("publish", files=files, env=values)
                folder = reports / (name + ("-explicit" if explicit else "-automatic"))
                results, keys = [], []
                for label, command in programs(npm, target, base, runtime, data, folder):
                    case = base / "case"
                    result = run_cli(registry, case, sample, guard([registry.server.server_port], command), isolated_env)
                    raw = folder / label
                    (raw / "stdout").write_bytes(result.stdout)
                    (raw / "stderr").write_bytes(result.stderr)
                    (raw / "requests.json").write_text(json.dumps([(m, p, h) for m, p, h, _ in result.requests]))
                    if result.code != 0 or result.stdout != b"+ @npmcli/test-package@1.0.0\n":
                        raise AssertionError((label, name, explicit, result.code, result.stdout, result.stderr, folder))
                    check_calls(result, github, explicit, url, files)
                    keys.append(inspect_upload(result, raw))
                    result.files = normalize_cache(result.files, raw, result.start, result.end, pacote=True)
                    results.append(result.result())
                    shutil.rmtree(case)
                if keys[0] == keys[1] or results[0] != results[1]:
                    raise AssertionError(("publication mismatch", folder,
                                          [n for n, (a, b) in enumerate(zip(*results, strict=True)) if a != b]))
        if digest(runtime) != EXPECTED:
            raise AssertionError("provider closure changed")
        print(f"Publish: 3 CI provenance pairs with offline service fixtures matched. Raw output in {reports}.")
