"""Offline host lookup with a prepopulated ping response in a private namespace."""
import json
import os
import socket
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from check_cache import put, run as cache_api
from check_cli import Case, fixture, snapshot
from private_https import isolate
from reference import isolated_env, reference_command


def worker(npm, binary):
    isolate(["fixture.invalid"], "VNPM_PING_FD")
    os.close(int(os.environ.pop("VNPM_PING_FD")))
    # The private namespace has only a loopback interface, and host
    # lookup uses its temporary hosts file exclusively.
    host = "ur.npmlocal.npmtest"
    try:
        socket.getaddrinfo(host, 443)
    except socket.gaierror as err:
        if err.errno != socket.EAI_NONAME:
            raise
    else:
        raise AssertionError("expected an unresolved fixture hostname")
    flags = [[], ["--json"], ["--silent"], ["--heading=sandbox"], ["--color=always"],
             ["--color=always", "--json"], ["--loglevel=warn"], ["--json", "--silent"]]
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        for registry in ["https://" + host + "/", "https://" + host + ":4873/custom/"]:
            url = registry + "-/ping"
            key = "make-fetch-happen:request-cache:" + url
            for options in flags:
                args = ["ping", *options]
                results = []
                for exe in [reference_command(npm, args), [binary]]:
                    root.mkdir()
                    cwd, env = fixture(Case("ping"), root, isolated_env)
                    # test/lib/commands/ping.js preloads a response under
                    # this key. Verify it really can be read before ping.
                    cache = root / "cache/_cacache"
                    operations = [put(key, b"{}", time=42, metadata={"url": url}), dict(op="get", key=key)]
                    _, (metadata, body) = cache_api(npm, env, None, cache, operations)
                    if metadata == "error" or json.loads(metadata)["key"] != key or body != "e30=":
                        raise AssertionError(("ping cache seed", key, metadata, body))
                    initial = snapshot(root)
                    env.update(npm_config_registry=registry, npm_config_offline="false", npm_config_fetch_retries="0")
                    p = subprocess.run([*exe, *args], cwd=cwd, env=env, capture_output=True, timeout=40)
                    state = snapshot(root)
                    if p.returncode != 1 or state != initial or b"PONG" in p.stderr:
                        raise AssertionError(("cached ping must fail without mutation", registry, p))
                    if "--silent" not in options and b"ENOTFOUND" not in p.stderr:
                        raise AssertionError(("expected host lookup error", registry, p))
                    results.append((p.returncode, p.stdout, p.stderr, state))
                    shutil.rmtree(root)
                if results[0] != results[1]:
                    raise AssertionError(("cached ping", registry, args, results[0][:3], results[1][:3]))


def check_cached_ping(npm, binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        subprocess.run([sys.executable, Path(__file__).resolve(), npm.resolve(), binary.resolve()],
                       cwd=npm, env=isolated_env(Path(td)), check=True, timeout=180)
    print("Cached ping: 16 host lookup failures match, including JSON, silent and non-default port.")


if __name__ == "__main__":
    worker(Path(sys.argv[1]), Path(sys.argv[2]))
