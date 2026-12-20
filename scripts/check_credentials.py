"""Scope selection and redirects. Only synthetic credentials and loopback endpoints."""

from pathlib import Path
import shutil
import tempfile

from check_cli import Case
from check_view import packument
from mock_registry import Reply, Registry, run_cli


def configured(config, cmd="view p version", extra=None):
    return Case(cmd, files={"home/.npmrc": config + "\n", **(extra or {})})


def redirect(location, status=302, cache=False):
    def route(url, method, path, headers, data):
        if path == "/p" or path == "/nested/p":
            h = {"cache-control": "no-store"}
            if location is not None:
                h["location"] = location.replace("{URL}", url)
            return Reply({}, status, h)
        return Reply(packument(), headers={"cache-control": "public,max-age=120" if cache else "no-store"})
    return route


def cases():
    root = "{AUTH_SCOPE}:_authToken=mock-root"
    scoped = "{AUTH_SCOPE}nested/:_authToken=mock-child"
    for auth in [
        root, "{AUTH_SCOPE}:_auth=ZHVtbXk6ZHVtbXk=", "{AUTH_SCOPE}:username=dummy\n{AUTH_SCOPE}:_password=dGVzdA==",
        "{AUTH_SCOPE}:username=user", "{AUTH_SCOPE}:_password=YWJj",
        root + "\n{AUTH_SCOPE}:_auth=Zm9vOmJhcg==", "{AUTH_SCOPE}p:_authToken=mock-leaf",
        "{AUTH_SCOPE}p/:_authToken=mock-dir", scoped, root + "\n" + scoped,
        root + "\n{AUTH_SCOPE}nested:_authToken=mock-no-slash",
        scoped + "\n{AUTH_SCOPE}nested/p:_authToken=mock-specific",
        "//127.0.0.1:1/:_authToken=mock-wrong-port", "//localhost/:_authToken=mock-wrong-host",
    ]:
        for cmd in ["view p version", "view p version --registry={URL}nested/", "view @org/p version",
                    "view p version --otp=123456", "view p version --offline"]:
            yield configured(auth, cmd), Reply(packument())
    for s in ["@org:registry={URL}nested/", "@org:registry={URL}nested/deep/", "@org:registry={URL}other/"]:
        yield configured(scoped + "\n" + s, "view @org/p version"), Reply(packument("@org/p"))
    yield configured(root, extra={"project/.npmrc": "{AUTH_SCOPE}:_authToken=mock-project\n"}), Reply(packument())
    for status in [301, 302, 303, 307, 308]:
        for path in ["/new", "new", "{URL}new", "sub/../new?q=x", "/other/new#anchor"]:
            yield configured(root), redirect(path, status)
        for path in [None, "/p"]:
            yield configured(root, "view p version --json"), redirect(path, status)
    for path in ["../q", "./q", "?a=b", "/new/file", "{URL}nested/sub", "q#fragment"]:
        yield configured(root, "view p version --registry={URL}nested/"), redirect(path)
    for status in [200, 400, 401, 403, 404, 500]:
        yield configured(root), Reply(packument() if status == 200 else {"error": "denied"}, status,
                                      {"cache-control": "public,max-age=60"})
    for status in [302, 307]:
        yield configured(root), redirect("/new", status, cache=True)


def check_boundaries(npm, binary, isolated_env):
    """Compare both implementations while explicitly asserting the stricter vnpm rule."""
    commands = [["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]
    for same_host in [True, False]:
        with Registry(lambda *_: Reply(packument())) as target, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            # Changing only the port is cross-origin even when the hostname is unchanged.
            destination = target.url if same_host else target.url.replace("127.0.0.1", "localhost")
            with Registry(redirect(destination + "landing")) as source:
                auth = source.url.removeprefix("http:") + ":_authToken=synthetic-secret"
                case = configured(auth, "view p version --otp=912340")
                work = Path(td) / "work"
                observations = []
                destinations = []
                for i, command in enumerate(commands):
                    target.requests.clear()
                    r = run_cli(source, work, case, command, isolated_env)
                    if r.code or len(r.requests) != 1 or len(target.requests) != 1:
                        raise AssertionError((i, r.code, r.stdout, r.stderr, r.requests, target.requests))
                    first = r.requests[0][2]
                    if first.get("authorization") != "Bearer synthetic-secret" or first.get("npm-otp") != "912340":
                        raise AssertionError("missing initial synthetic credentials")
                    second = target.requests[0][2]
                    if i == 0:
                        if second.get("authorization") != ("Bearer synthetic-secret" if same_host else None):
                            raise AssertionError("reference redirect authorization changed")
                        if second.get("npm-otp") != "912340":
                            raise AssertionError("reference redirect OTP changed")
                    elif any(k in second for k in ("authorization", "cookie", "proxy-authorization", "npm-otp")):
                        raise AssertionError("credential forwarded across origins")
                    if b"synthetic-secret" in r.stdout + r.stderr or b"912340" in r.stdout + r.stderr:
                        raise AssertionError("credential in terminal output")
                    observations.append(r.result())
                    destinations.append(target.requests[0])
                    shutil.rmtree(work)
                m, path, headers, data = destinations[1]
                inherited = {"npm-otp": "912340"}
                if same_host:
                    inherited["authorization"] = "Bearer synthetic-secret"
                if destinations[0] != (m, path, headers | inherited, data):
                    raise AssertionError("unexpected destination request difference")
                if observations[0] != observations[1]:
                    raise AssertionError("source request or CLI response differs")
    print("Credential boundary: 2 deliberate redirect differences verified (port and host change).")


def check_path_boundary(npm, binary, isolated_env):
    """Same origin, outside the credential directory. Preserve the complete observations."""
    with Registry(redirect("/landing")) as source, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "work"
        auth = source.url.removeprefix("http:") + "nested/:_authToken=synthetic-secret"
        case = configured(auth, "view p version --registry={URL}nested/")
        observations = []
        for i, command in enumerate([["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]):
            r = run_cli(source, root, case, command, isolated_env)
            if r.code or [x[1] for x in r.requests] != ["/nested/p", "/landing"]:
                raise AssertionError((r.code, r.stdout, r.stderr, r.requests))
            wanted = ["Bearer synthetic-secret", "Bearer synthetic-secret" if i == 0 else None]
            if [x[2].get("authorization") for x in r.requests] != wanted:
                raise AssertionError("unexpected redirected path scope")
            observations.append(r)
            shutil.rmtree(root)
        a, b = observations
        if a.result()[:4] != b.result()[:4] or a.requests[0] != b.requests[0]:
            raise AssertionError("initial request or CLI mismatch")
        (m, p, h, body) = b.requests[1]
        if (m, p, h | {"authorization": "Bearer synthetic-secret"}, body) != a.requests[1]:
            raise AssertionError("unexpected difference in redirected request")
    print("Credential boundary: same-origin redirect outside configured path drops authorization.")
