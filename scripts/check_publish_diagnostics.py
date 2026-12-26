"""Publication fallback with synthetic identities on one guarded loopback port."""

import json
from pathlib import Path
import re
import shutil
import tempfile

from check_arborist_cli import heap_size
from check_cli import Case
from check_fetch import normalize_cache
from check_oidc import ACTIONS, API
from check_publish_cli import project, route
from check_publish_provenance import PUBLIC, jwt
from check_trace import normalize
from mock_registry import Registry, Reply, run_cli
from reference import BIN, reference_command
from test_ports import guard


IDENTITY = "/identity?x=a+b&n=%7E&f=&audience=npm%3A127.0.0.1"


def cases():
    # test/lib/commands/publish.js: acquisition, exchange and missing CI inputs.
    failed = "Failed to fetch id_token from GitHub: "
    yield ACTIONS, Reply({}, 500), None, "verbose", failed + "received an invalid response"
    yield ACTIONS, Reply({"value": None}), None, "verbose", failed + "missing value"
    denied = Reply({"message": "oidc token exchange failed"}, 500)
    message = "Failed token exchange request with body message: "
    private = Reply({"value": jwt(repository_visibility="private")})
    public = Reply({"value": PUBLIC["NPM_ID_TOKEN"]})
    for identity in (private, public):
        yield ACTIONS, identity, denied, "verbose", message + "oidc token exchange failed"
    yield ACTIONS, private, Reply({}, 500), "verbose", message + "Unknown error"
    yield ACTIONS, private, Reply({"token": None}), "verbose", (
        "Failed because token exchange was missing the token in the response body")
    yield ACTIONS | {"ACTIONS_ID_TOKEN_REQUEST_URL": ""}, None, None, "silly", (
        "Skipped because incorrect permissions for id-token within GitHub workflow")
    for provider in ("GITLAB_CI", "CIRCLECI"):
        yield {provider: "true", "NPM_ID_TOKEN": ""}, None, None, "silly", (
            "Skipped because no id_token available")
    malformed = ACTIONS | {"ACTIONS_ID_TOKEN_REQUEST_URL": "//example.invalid"}
    yield malformed, None, None, "verbose", "Failure with message: Invalid URL"


def checked_traces(i, npm_obs, vnpm_obs, url, level, message, identity, exchange, heap, notices):
    # The commands still differ in their ancillary logs. Check the entire
    # streams independently, including each reference-only line in order.
    # Keep the raw bytes and bound each clock field to its invocation.
    traces = []
    for obs in (npm_obs, vnpm_obs):
        traces.append(normalize((*obs.result()[:4], obs.start/1000, (obs.end+1)/1000))[2])
    original, actual = traces

    def timed(prefix, suffix=""):
        begin, end = f"npm http fetch {prefix} ".encode(), f"ms{suffix}\n".encode()
        match, = re.finditer(re.escape(begin) + rb"(\d+)" + re.escape(end), original)
        if int(match[1]) > npm_obs.end - npm_obs.start + 2:
            raise AssertionError(("publish request duration", i))
        return match[0]

    event = f"npm {level} oidc {message}\n".encode()
    publish = f"npm notice Publishing to {url} with tag latest and default access\n".encode()
    if not notices.endswith(publish):
        raise AssertionError(("publish notice", i))
    tar = notices[:-len(publish)]
    before, after = actual.split(tar + event + publish)
    if (not tar or not after.startswith(b"npm verbose cwd ") or actual.count(event) != 1
            or b"npm http fetch " in actual or b"npm verbose publish " in actual
            or b"npm silly packumentCache " in actual):
        raise AssertionError(("publish diagnostic order", i))
    extra = b"npm verbose publish [ '.' ]\n"
    if level == "silly":
        extra += f"npm silly packumentCache heap:{heap} maxSize:{heap//4} maxEntrySize:{heap//8}\n".encode()
    requests = b""
    if identity:
        target = url.rstrip("/") + IDENTITY
        if identity.status == 500:
            requests += f"npm http fetch GET {target} attempt 1 failed with 500\n".encode()
        requests += timed(f"GET {target} {identity.status}")
    if exchange:
        requests += timed(f"POST {exchange.status} {url.rstrip('/')}{API}p")
    get = timed(f"GET 200 {url}p", " (cache skip)")
    put = timed(f"PUT 201 {url}p")
    if original != before + extra + tar + requests + event + get + publish + put + after:
        raise AssertionError(("publish trace mismatch", i))


def check_publish_diagnostics(npm, binary, isolated_env):
    samples = list(cases())
    heap = heap_size(npm)
    for i, (env, identity, exchange, level, message) in enumerate(samples):
        def reply(base, method, path, headers, body):
            if path == IDENTITY and identity:
                return identity
            if path == API + "p" and exchange:
                return exchange
            if path != "/p" or method not in ("GET", "PUT"):
                raise AssertionError("unexpected auxiliary request")
            return route()(base, method, path, headers, body)

        with Registry(reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            url = server.url
            scope = url.removeprefix("http:")
            files = {k: v.replace("{AUTH_SCOPE}", scope) for k, v in project().items()}
            values = {k: v.replace("{URL}", url) for k, v in env.items()}
            expected = []
            if identity:
                expected.append(("GET", IDENTITY, "Bearer fixture-request"))
            if exchange:
                expected.append(("POST", API + "p", "Bearer " + identity.body["value"]))
            expected += [(method, "/p", "Bearer fixture-only") for method in ("GET", "PUT")]
            results = []
            for args in ("publish", "publish --loglevel=" + level):
                case = Case(args, files=files, env=values)
                for name, cmd in (("npm", reference_command(npm, ["publish"])), ("vnpm", [binary])):
                    obs = run_cli(server, root, case, guard([server.server.server_port], cmd), isolated_env)
                    mode = "default" if args == "publish" else level
                    raw = BIN.parent / "publish_diagnostics-raw" / f"{i}-{mode}-{name}"
                    obs.files = normalize_cache(obs.files, raw, obs.start, obs.end, pacote=True)
                    (raw / "stderr").write_bytes(obs.stderr)
                    if (obs.code != 0 or obs.stdout != b"+ p@1.2.3\n"
                            or obs.files["home/.npmrc"][2] != files["home/.npmrc"].encode()
                            or [(m, p, h.get("authorization")) for m, p, h, d in obs.requests] != expected
                            or any(d for m, p, h, d in obs.requests[:-1])
                            or list(json.loads(obs.requests[-1][3])["_attachments"]) != ["p-1.2.3.tgz"]):
                        raise AssertionError(("publish fallback or unexpected provenance", i))
                    results.append(obs)
                    shutil.rmtree(root)
            plain, baseline, left, right = results
            if (plain.result() != baseline.result() or left.files != right.files
                    or left.requests != right.requests or b" oidc " in plain.stderr):
                raise AssertionError(("publish streams, configuration or requests", i))
            checked_traces(i, left, right, url, level, message, identity, exchange, heap, plain.stderr)
    print(f"Publish: {len(samples)} fallback cases match, ancillary trace differences checked separately.")
