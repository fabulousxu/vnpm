"""Public Git archives and object stores. No credentials or public network."""

import base64
import hashlib
import io
import json
import tarfile
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from check_cli import snapshot, worker_count
from concurrent.futures import ThreadPoolExecutor
from check_fetch import normalize_cache
from check_git_hosted import PROJECTS, SPECS, archive_paths, service
from check_git_source import source
from private_https import isolate
from reference import BIN, ROOT, isolated_env


def events(raw, limit):
    def tick(match):
        ms = int(match[1])
        if not 0 <= ms <= limit:
            raise AssertionError((ms, limit))
        return ' 0ms'
    for row in raw:
        if row[0] == 'http':
            row[2] = re.sub(r" (\d+)ms(?= |$)", tick, row[2])
    return raw


def execute(npm, root, raw, spec, options, original, server=None, cert=None, protocol='file'):
    dest = raw / ('js' if original else 'lean')
    dest.mkdir(parents=True)
    work = root / "work"
    work.mkdir()
    env = isolated_env(work)
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL=protocol, GIT_TERMINAL_PROMPT="0")
    if cert:
        env.update(NODE_EXTRA_CA_CERTS=str(cert), GIT_SSL_CAINFO=str(cert))
    cwd = work / "project"
    (cwd / "out").mkdir()
    opts = dict(retry={"retries": 0}, ignoreScripts=True, packDestination=str(cwd / "out"))
    opts.update(options)
    if opts.get("cache") is True:
        opts["cache"] = str(work / "cache/_cacache")
    cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/git-pack.cjs",
           npm / "workspaces/libnpmpack" if original else "vnpm"]
    if protocol == "ssh":
        from check_git_ssh import transport
        from test_ports import guard
        env.update(transport(server, not original))
        ssh = Path(env["HOME"]) / ".ssh"
        ssh.mkdir()
        (ssh / "known_hosts").write_text(server.known_hosts())
        cmd = guard([server.server_port], cmd)
    data = json.dumps({"spec": spec, "opts": opts}).encode()
    (dest / "input").write_bytes(data)
    offset = len(server.requests) if server else 0
    start = time.time_ns() // 1_000_000
    proc = subprocess.run(cmd, input=data, capture_output=True, cwd=cwd, env=env, timeout=40)
    end = time.time_ns() // 1_000_000
    if protocol == "ssh":
        server.wait()
    traffic = server.requests[offset:] if server else []
    (dest / "http").write_text(repr(traffic))
    (dest / "stdout").write_bytes(proc.stdout)
    (dest / "stderr").write_bytes(proc.stderr)
    (dest / "exit").write_text(str(proc.returncode))
    if proc.returncode or proc.stderr:
        raise AssertionError((dest, proc.returncode, proc.stderr))
    row = json.loads(proc.stdout)
    row["events"] = events(row["events"], end - start)
    files = normalize_cache(snapshot(work), dest / "cache", start, end, pacote=True)
    (dest / "tree").write_text(repr(files))
    shutil.rmtree(work)
    return row["result"], row["events"], files, traffic


def same(raw, a, b):
    for field, x, y in zip(("return", "log", "files", "http"), a, b, strict=True):
        if x != y:
            if isinstance(x, dict):
                changes = [key for key in x.keys() | y.keys() if x.get(key) != y.get(key)]
                if field == "return" and x.get("ok") and y.get("ok"):
                    changes = [key for key in x["ok"] if x["ok"][key] != y["ok"].get(key)]
                raise AssertionError((raw, field, changes, str(x)[:230], str(y)[:230]))
            raise AssertionError((raw, field, str(x)[:600], str(y)[:600]))


def payload(data, write, version, package='sample', *, contents=None):
    value = data[0]["ok"]
    blob = base64.b64decode(value["bytes"], validate=True)
    integrity = 'sha512-' + base64.b64encode(hashlib.sha512(blob).digest()).decode()
    if value["integrity"] != integrity or not value["resolved"] or not value["from"]:
        raise AssertionError(value)
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz') as tf:
        pkg = json.loads(tf.extractfile("package/package.json").read())
        if (pkg["name"], pkg["version"]) != (package, contents or version):
            raise AssertionError(pkg)
    output = {k: v for k, v in data[2].items() if k.startswith("project/out/")}
    expected = {f"project/out/{package}-{version}.tgz": ("file", 0o644, blob)} if write else {}
    if output != expected:
        raise AssertionError(output)


def cases():
    # For HTTPS SourceHut inputs the second request uses the Git
    # transport. The first request can still fail source policy.
    for name, host in SPECS:
        yield name, host, {"allowGit": "none"}, "EALLOWGIT"
        yield name, host, {"allowGit": "root"}, "EALLOWGIT"
        if not name.startswith('https://git.sr.ht/'):
            for opts in [{}, {"dryRun": False, "ignoreScripts": False}, {"cache": True},
                         {"allowRemote": "none"}, {"cache": True, "dryRun": False}]:
                yield name, host, opts, None


SUB = "%3A%3Apath%3Asub"


def subdirs():
    for name, host in (SPECS[0], SPECS[2], SPECS[3], SPECS[4], SPECS[5]):
        for label in ("", "sample@"):
            for cache in (False, True):
                yield label + name, host, {"dryRun": False, "cache": cache}


def protections(call, policy, raw, sha):
    spec = "gh/alpha#" + sha
    base = {"dryRun": False}
    count = 0
    for i, (mode, opts, error, requests) in enumerate([
            ("escape", {}, "TAR_BAD_ARCHIVE", 1), ("dotgit", {}, "TAR_BAD_ARCHIVE", 1),
            ("redirect", {}, "EUNSAFEREDIRECT", 1), ("ok", {"offline": True}, "ENOTCACHED", 0),
            ("ok", {"integrity": 'sha512-' + base64.b64encode(bytes(64)).decode()}, "EINTEGRITY", 1)]):
        policy[:] = [mode, 0]
        value, _, files, traffic = call(raw / f"blocked-{i}", spec, {**base, **opts}, False)
        if (value["error"]["own"]["code"] != error or len(traffic) != requests or
                any(k.startswith("project/out/") for k in files)):
            raise AssertionError((mode, value, traffic))
        count += 1
    policy[:] = ["ok", 0]
    expected = call(raw / "public", spec, base, True)
    actual = call(raw / "public", spec, {**base, "headers": {"X-Secret": "test-only-secret"},
                  "registry": "https://codeload.github.com/", "otp": "123",
                  "//codeload.github.com/:_authToken": "test-only-secret"}, False)
    same(raw / "public", expected, actual)
    payload(actual, True, "1.2.0")
    count += 1
    for i, raw_spec in enumerate(["git+ssh://x@private.test/path", "git+https://user:secret@github.com/gh/alpha",
                                   "gh/alpha#main::path:../outside", "git+file://host/tmp/other"]):
        result, _, files, traffic = call(raw / f"input-{i}", raw_spec, base, False)
        if result.get("error", {}).get("own", {}).get("code") != "EGIT" or traffic or "secret" in repr(result):
            raise AssertionError((raw_spec, result, traffic))
        count += 1
    for cache in (True, False):
        opts = {**base, "cache": cache}
        folder = raw / ("replacement-" + str(cache))
        policy[:] = ["substitute", 1]
        expected = call(folder, spec, opts, True)
        policy[:] = ["substitute", 1]
        actual = call(folder, spec, opts, False)
        payload(expected, True, "1.2.0", contents="1.0.0")
        if (actual[0]["error"]["own"]["code"] != "EINTEGRITY" or expected[3] != actual[3]
                or len(actual[3]) != 2 or any(k.startswith("project/out/") for k in actual[2])):
            raise AssertionError((folder, actual[0], actual[3]))
        leaked = base64.b64decode(expected[0]["ok"]["bytes"])
        if any(v[0] == "file" and v[2] == leaked for v in actual[2].values()):
            raise AssertionError("mismatched repacked bytes in cache")
    if count != 10:
        raise AssertionError(count)


def hosted(npm, index, groups):
    isolate([*PROJECTS, 'codeload.github.com'], "VNPM_GIT_FD")
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_GIT_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1", 443):
        raise AssertionError("unexpected private listener")
    parent = BIN.parent / "differential"
    parent.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(dir=parent, prefix="hosted-pack-"))
    print(raw, flush=True)
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        commits = source(root / "source", isolated_env(root))
        prior = snapshot(root / "source")
        policy = ["ok", 0]
        sha = commits[1]
        with service(root, listener, commits, policy, archive_suffixes=('', SUB)) as (server, cert):
            def call(folder, spec, opts, original):
                return execute(npm, root, folder, spec, opts, original, server, cert)
            count = 0
            for i, (name, host, opts, error) in enumerate(cases()):
                if i % groups != index:
                    continue
                spec = name + "#" + sha
                folder = raw / str(i)
                a = call(folder, spec, opts, True)
                b = call(folder, spec, opts, False)
                same(folder, a, b)
                expected = 0 if opts.get("allowGit") == "none" else 1 if error else 2
                if error:
                    if b[0]["error"]["own"]["code"] != error:
                        raise AssertionError((folder, b[0]))
                else:
                    payload(b, opts.get("dryRun") is False, "1.2.0")
                count += 1
                if [(r[2]["host"], r[1]) for r in a[-1]] != [archive_paths(sha)[host]] * expected:
                    raise AssertionError((i, a[-1]))
            for i, (name, host, opts) in enumerate(subdirs()):
                if i % groups != index:
                    continue
                spec = name + "#" + sha + "::path:sub"
                folder = raw / f"subdir-{i}"
                a = call(folder, spec, opts, True)
                b = call(folder, spec, opts, False)
                same(folder, a, b)
                payload(b, True, "1.2.0", "inner")
                if [(r[2]["host"], r[1]) for r in a[-1]] != [archive_paths(sha + SUB)[host]] * 2:
                    raise AssertionError((folder, a[-1]))
                count += 1
            if index == 0:
                protections(call, policy, raw, sha)
        if snapshot(root / "source") != prior:
            raise AssertionError("source repository was modified")

        print(count)


def check_hosted_api(npm):
    groups = min(6, worker_count())

    def worker(index):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            result = subprocess.check_output([sys.executable, Path(__file__).resolve(), npm,
                                              str(index), str(groups)], env=isolated_env(Path(td)), timeout=210)
            root, count = result.decode().splitlines()
            return root, int(count)
    with ThreadPoolExecutor(max_workers=groups) as pool:
        results = list(pool.map(worker, range(groups)))
    count = sum(n for _, n in results)
    if count != 141 or count != len(list(cases())) + len(list(subdirs())):
        raise AssertionError(results)
    print(f"Hosted package API: {count} exact pairs across five providers, 10 guards and 2 substitutions.")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        check_hosted_api(Path(sys.argv[1]))
    else:
        hosted(Path(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]))
