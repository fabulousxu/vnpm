"""Compare hosted Git through a local HTTP Git backend in a private network."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import gzip
import io
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tarfile
import tempfile

from check_cli import snapshot, worker_count
from check_data import check_values
from check_git_remote import execute, plan, sessions
from check_git_source import assert_cleanup_boundary, source
from git_fixture import backend, git_env
from mock_registry import Registry, Reply
from private_https import isolate
from reference import BIN, isolated_env
from upstream_registry import require_loopback


PROJECTS = {
    "github.com": "gh/alpha.git",
    "gitlab.com": "org/sub/p.git",
    "bitbucket.org": "a/b.git",
    "git.sr.ht": "~a/p",
    "gist.github.com": "abcdef.git",
}

SPECS = [
    ("gh/alpha", "github.com"),
    ("github:gh/alpha", "github.com"),
    ("gitlab:org/sub/p", "gitlab.com"),
    ("sourcehut:~a/p", "git.sr.ht"),
    ("gist:abcdef", "gist.github.com"),
    ("gist:user/abcdef", "gist.github.com"),
    ("bitbucket:a/b", "bitbucket.org"),
    ("git+ssh://git@github.com/gh/alpha", "github.com"),
    ("git+https://github.com/gh/alpha", "github.com"),
    ("git://github.com/gh/alpha", "github.com"),
    ("https://github.com/gh/alpha", "github.com"),
    ("https://git.sr.ht/~a/p", "git.sr.ht"),
    ("http://github.com/gh/alpha", "github.com"),
    ("git@github.com:gh/alpha.git", "github.com"),
    ("https://gist.github.com/abc/abcdef", "gist.github.com"),
    ("https://gitlab.com/org/sub/p.git", "gitlab.com"),
    ("https://bitbucket.org/a/b.git", "bitbucket.org"),
    ("git+ssh://git@git.sr.ht/~a/p.git", "git.sr.ht"),
]


def fields(npm, env):
    refs = ["", "#main", "#v1.2.0", "#semver:^1", "#semver:%3E%3D2", "#path:sub",
            "#v1.0.0::path:sub", "#" + "a"*40, "#" + "a"*40 + "::path:sub"]
    inputs = [name+ref for name, _ in SPECS for ref in refs]
    check_values(npm, env, BIN / "dataProbe", "gitHosted", inputs, """
      const npa = require('npm-package-arg')
      const Git = require('./node_modules/pacote/lib/git.js')
      const add = require('./node_modules/pacote/lib/util/add-git-sha.js')
      console.log(JSON.stringify(inputs.map(url => {
        const s = npa(url), fetcher = new Git(s, {})
        const pinned = npa(add(s,'a'.repeat(40))).hosted
        return [s.saveSpec, s.hosted.https(), fetcher.from,
          fetcher.resolved || Git.repoUrl(pinned, { noCommittish: false })]
      })))
    """, deny_tcp=True)


def bad_member(path):
    stream = io.BytesIO()
    with tarfile.open(mode="w:gz", fileobj=stream) as tar:
        entry = tarfile.TarInfo(path)
        entry.mode = 0o644
        entry.size = 4
        tar.addfile(entry, io.BytesIO(b"test"))
    return stream.getvalue()


def archive_paths(sha):
    return {
        "github.com": ("codeload.github.com", f"/gh/alpha/tar.gz/{sha}"),
        "gitlab.com": ("gitlab.com", f"/api/v4/projects/org%2Fsub%2Fp/repository/archive.tar.gz?sha={sha}"),
        "gist.github.com": ("codeload.github.com", f"/gist/abcdef/tar.gz/{sha}"),
        "git.sr.ht": ("git.sr.ht", f"/~a/p/archive/{sha}.tar.gz"),
        "bitbucket.org": ("bitbucket.org", f"/a/b/get/{sha}.tar.gz"),
    }


@contextmanager
def service(base, listener, commits, policy, *, archive_suffixes=('',)):
    cert, key = base/"git.pem", base/"key.pem"
    names = ",".join("DNS:" + h for h in [*PROJECTS, 'codeload.github.com'])
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                    "-days", "1", "-subj", "/CN=github.com", "-addext", "subjectAltName="+names,
                    "-keyout", key, "-out", cert], cwd=base, env=git_env(), check=True,
                   capture_output=True, timeout=30)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    git = backend(base)

    archives = {}
    for sha in commits:
        data = subprocess.check_output(["/usr/bin/git", "archive", "--format=tar.gz", "--prefix=p-1/", sha],
                                       env=git_env(), cwd=base/"source", timeout=30)
        for suffix in archive_suffixes:
            for hostname, tail in archive_paths(sha + suffix).values():
                archives[hostname,tail] = data

    def handle(url, method, path, headers, data):
        if (headers["host"], path) in archives:
            if method != "GET" or data or any(k in headers for k in
                                              ("authorization","npm-otp","cookie","proxy-authorization")):
                raise AssertionError((method, path, headers))
            if policy[0] == "sequence":
                status = policy[1].pop(0)
                if status == "html":
                    return Reply(b"<html>sign in</html>", headers={"content-type": "text/html",
                                                                    "cache-control": "no-store"})
                if status != 200:
                    return Reply({"error": "archive temporarily unavailable"}, status)
            if policy[0] == "404":
                return Reply({"error": "archive unavailable"}, 404)
            if policy[0] == "invalid":
                return Reply(b"<html>sign in</html>", headers={"content-type":"text/html", "cache-control":"no-store"})
            if policy[0] == "broken-gzip":
                return Reply(b"\x1f\x8b\x08\x00cut")
            if policy[0] == "truncated":
                return Reply(gzip.decompress(bad_member("pkg/package.json"))[:512])
            if policy[0] == "late-header":
                return Reply(gzip.decompress(bad_member("pkg/package.json"))[:1024] + b"broken")
            if policy[0] == "empty":
                return Reply(b"")
            if policy[0] == "escape":
                return Reply(bad_member("pkg/../wrong"))
            if policy[0] == "dotgit":
                return Reply(bad_member("pkg/.git/config"))
            if policy[0] == "redirect":
                return Reply(b"",302,{"location":"https://github.com/should-not-redirect"})
            payload = archives[headers["host"], path]
            if policy[0] == "substitute":
                policy[1] += 1
                if policy[1] == 3:
                    payload = archives[archive_paths(commits[0])["github.com"]]
            return Reply(payload,
                         headers={"content-type": "application/octet-stream", "cache-control": "no-store"})
        repo = "/" + PROJECTS[headers["host"]]
        if not path.startswith(repo + "/"):
            raise AssertionError((headers["host"], path))
        return git(url, method, "/source" + path[len(repo):], headers, data)

    with Registry(handle, tls=tls, listener=listener) as server:
        yield server, cert


def private(ports, argv):
    # The fixed HTTPS port is private to the namespace. It has no uplink
    # and all processes lost capabilities before creating the Git fixture.
    require_loopback()
    if ports != [443]:
        raise AssertionError(ports)
    return argv


def phases(host, sha, requests):
    repo = "/" + PROJECTS[host]
    result = []
    for method, path, headers, body in requests:
        if (headers.get("host"), path) == archive_paths(sha)[host]:
            if (headers.get("pacote-version") != "22.0.1" or headers.get("pacote-req-type") != "tarball"
                    or not headers["pacote-pkg-id"].startswith("git:") or "pacote-integrity" in headers):
                raise AssertionError((method, path, headers))
            result.append(("archive", headers["pacote-pkg-id"]))
        elif headers.get("host") == host and path.startswith(repo + "/"):
            result.extend(sessions("https", [(method, "/source"+path[len(repo):], headers, body)]))
        else:
            raise AssertionError((host, path, headers))
    return result


def sequence(host, sha, requests):
    return ["tar" if item[0] == "archive" else item for item in phases(host, sha, requests)]


def cases():
    for name, host in SPECS:
        for ref in ("", "#v1.0.0", "#semver:^1", "#path:sub", "#v1.0.0::path:sub", "#absent", "#semver:7"):
            yield name, host, "view", ref
        for command in ("pack", "install --no-progress", "cache add"):
            yield name, host, command, "#stable"
    for name, host in SPECS[:7]:
        yield name, host, "view --allow-git=none", ""
        yield name, host, "view", "#HEAD~1"
        yield name, host, "install --no-progress", "#semver:^1"
    for name, host in SPECS:
        for command in ("pack", "view", "cache add", "install --no-progress"):
            yield name, host, command, "#SHA"
    for name, host in SPECS[:7]:
        for command in ("pack", "view", "install --no-progress"):
            yield name, host, command, "#SHA-404"
            yield name, host, command, "#SHA-invalid"


def protections(execute_one, policy, sha):
    original = b'{"name":"here","version":"1.2.3"}'
    url = "gh/alpha#" + sha
    suffix = " " + url + " --allow-git=all --ignore-scripts --json"

    def test(kind, cmd, lean=True, **options):
        policy[:] = [kind, 0]
        key = f"hosted-protection-{kind}-{cmd.split()[0]}"
        return execute_one(key, cmd + suffix, lean, **options)

    def blocked(result, code, expected):
        observation, traffic = result
        status, stdout, stderr, tree = observation
        if (status != 1 or code not in stderr or code not in stdout
                or sequence("github.com", sha, traffic) != expected
                or tree.get("project/package.json") != ("file", 0o644, original)
                or any(k.startswith("project/") and k != "project/package.json" for k in tree)
                or any(k.endswith("/wrong") or k.endswith("/.git/config") for k in tree)):
            raise AssertionError((code, observation[:3], list(tree)[:20], len(traffic)))

    for cmd in ("pack", "install --no-progress"):
        for kind, code in (("escape", b"TAR_BAD_ARCHIVE"), ("dotgit", b"TAR_BAD_ARCHIVE"),
                           ("redirect", b"EINVALIDRESPONSE")):
            blocked(test(kind, cmd), code, ["tar"])
        (status, _, stderr, tree), left = test("substitute", cmd, False)
        if status != 0 or b"skipping integrity check" not in stderr:
            raise AssertionError((cmd, status, stderr))
        if cmd == "pack":
            with tarfile.open(fileobj=io.BytesIO(tree["project/sample-1.2.0.tgz"][2])) as tar:
                pkg = tar.extractfile("package/package.json").read()
        else:
            pkg = tree["project/node_modules/sample/package.json"][2]
        if json.loads(pkg)["version"] != "1.0.0":
            raise AssertionError(("expected changed last response in reference", cmd))
        vnpm = test("substitute", cmd)
        blocked(vnpm, b"EINTEGRITY", ["tar"]*3)
        if phases("github.com", sha, left) != phases("github.com", sha, vnpm[1]):
            raise AssertionError("substitution request mismatch")

    js, vn = [test("ok", "view --offline", lean) for lean in (False, True)]
    blocked(vn, b"ENOTCACHED", [])
    if js != vn:
        raise AssertionError(("offline", js[0][:3], vn[0][:3]))
    # A configured token and matching OTP origin do not opt a hosted
    # archive into registry authentication. The server rejects both.
    marker = "fixture-token-only"
    cfg = f"registry=https://codeload.github.com/\n//codeload.github.com/:_authToken={marker}\notp=123456\n"
    data, traffic = test("ok", "pack", files={"home/.npmrc":cfg})
    if (data[0] or sequence("github.com",sha,traffic) != ["tar"]*3 or marker in repr(traffic)
            or any(h.get("npm-auth-type") != "legacy" for _,_,h,_ in traffic)):
        raise AssertionError(("public request", data[:3], len(traffic)))


def completion(execute_one, policy, sha):
    from check_completion import candidate
    import shlex

    # Compare the whole Git request, including requested refs and depth.
    # An ordinary manifest query must not invoke the package's prepare hook.
    cases = [
        ("gh/alpha", "github.com", "#" + sha, "ok"),
        ("gh/alpha", "github.com", "#main", "ok"),
        ("gh/alpha", "github.com", "#" + sha, "404"),
        ("gitlab:org/sub/p", "gitlab.com", "#" + sha, "ok"),
        ("gh/alpha", "github.com", "#" + sha, "invalid"),
    ]
    for i, (name, host, ref, state) in enumerate(cases):
        policy[0] = state
        case = candidate(["npm", "--allow-git=all", "--ignore-scripts", "view", name + ref, ""])
        key = f"hosted-completion-{i}"
        (a, left), (b, right) = [execute_one(key, shlex.join(case.args), lean, extra=case.env)
                                 for lean in (False, True)]
        expected = [] if ref == "#main" else ["tar"]
        if ref == "#main" or state != "ok":
            expected.extend(plan("https", ["source"]))
        if a != b or left != right or sequence(host, sha, left) != expected:
            raise AssertionError((key, a[:3], b[:3], phases(host, sha, left), phases(host, sha, right)))
        if a[0] or a[1] or (b"TAR_BAD_ARCHIVE" in a[2]) != (state == "invalid"):
            raise AssertionError((key, a[:3]))
    policy[0] = "ok"


def worker(npm, binary, index, groups):
    isolate([*PROJECTS, 'codeload.github.com'], "VNPM_GIT_FD")
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_GIT_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1", 443):
        raise AssertionError("unrecognised private listener")
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base, root = Path(td), Path(td)/"fixture"
        env = isolated_env(base)
        repo = base/"source"
        commits = source(repo, env)
        before = snapshot(repo)
        residuals = []
        policy = ['ok']
        with service(base, listener, commits, policy) as (server, cert):
            def call(key, cmd, lean, drain=False, **options):
                return execute(npm, binary, isolated_env, server, cert, "https", root, key, cmd, lean,
                               drain=drain, protect=private, **options)

            for i, (name, host, command, ref) in enumerate(cases()):
                if i % groups != index:
                    continue
                key = f"hosted-{i}"
                flag = "" if "allow-git" in command else "--allow-git=all"
                sha = commits[1]
                fixed = ref.startswith("#SHA")
                policy[0] = ref.split("-")[1] if ref.startswith("#SHA-") else "ok"
                pin = "#"+sha if fixed else ref
                cmd = f"{command} {name}{pin} {flag} --ignore-scripts --json"
                a, l = call(key, cmd, False)
                b, r = call(key, cmd, True)
                expected = [] if "--allow-git=none" in cmd else plan("https", ["source"])
                if ref == "#semver:7":
                    expected = plan("https", [])
                    # pacote retries SSH even on a missing range, while vnpm
                    # reports the selector failure without trying another protocol.
                    if (a[0] != 128 or b"transport 'ssh' not allowed" not in a[2]
                            or b[0] != 1 or b"ETARGET" not in b[2] or a[3] != b[3]
                            or phases(host,sha,l) != expected or phases(host,sha,r) != expected):
                        raise AssertionError((key, cmd, a[:3], b[:3]))
                    residuals.append(-1)
                    continue
                repeat = command.startswith(("pack","install"))
                if repeat:
                    expected = [*plan("https", ["source"]*2), "tar"]
                if fixed:
                    expected = []
                    for j in range(3 if repeat else 1):
                        expected.append("tar")
                        if policy[0] in ("404", "invalid"):
                            expected.extend(plan("https", ["source"], j == 0))
                # SourceHut's original https input is hosted, but npa
                # treats its git+https resolved URL as an ordinary remote.
                if name.startswith("https://git.sr.ht/") and repeat:
                    expected = ["tar","tar",*plan("https", ["source"])] if fixed else plan("https", ["source"]*3)
                residue = 0
                if command.startswith(("pack", "install")) and not a[0]:
                    residue = assert_cleanup_boundary(key, a, b)
                    if sequence(host,sha,l) != expected or phases(host,sha,l) != phases(host,sha,r):
                        raise AssertionError((key, phases(host,sha,l), phases(host,sha,r), expected))
                    a, l = call(key+"-drained", cmd, False, True)
                if a != b or sequence(host,sha,l) != expected or phases(host,sha,l) != phases(host,sha,r):
                    changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                    raise AssertionError((key, cmd, a[:3], b[:3], changed[:8], phases(host,sha,l), phases(host,sha,r)))
                residuals.append(residue)
            if index == 0:
                protections(call, policy, commits[1])
                completion(call, policy, commits[1])
        if snapshot(repo) != before:
            raise AssertionError("unexpected Git mutation")
        print(json.dumps(residuals))


def check_git_hosted(npm, env, binary):
    fields(npm, env)
    groups = min(worker_count(), 10)
    def child(i):
        return json.loads(subprocess.check_output([sys.executable, Path(__file__).resolve(), npm, binary,
                     str(i), str(groups)], env=env, timeout=300))
    with ThreadPoolExecutor(max_workers=groups) as pool:
        items = [v for row in pool.map(child, range(groups)) for v in row]
    if len(items) != len(list(cases())):
        raise AssertionError(len(items))
    print(f"Hosted Git: {items.count(0)} direct matches, {sum(n>0 for n in items)} "
          f"additional matches after temporary clone cleanup, {items.count(-1)} SSH fallback differences.")
    print("Hosted archives: 10 path, redirect, offline, credential and repacked digest checks passed.")
    print("Hosted Git completion: 5 matches including discovery, depth and fallback requests.")


if __name__ == "__main__":
    worker(Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]))
