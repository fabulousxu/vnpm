"""TLS handshake tests with throwaway identities. No system trust-store changes."""

import os
from pathlib import Path
import shutil
import ssl
import subprocess
import tempfile

from check_cli import Case
from check_view import packument
from mock_registry import Registry, Reply, compare_results, run_cli


def identity(base, name, env):
    cert = base / (name + ".pem")
    key = base / (name + ".key")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                    "-days", "1", "-subj", "/CN=" + name, "-addext", "subjectAltName=IP:127.0.0.1",
                    "-keyout", key, "-out", cert], cwd=base, env=env, check=True, capture_output=True, timeout=30)
    return cert, key


def check_tls(npm, binary, isolated_env):
    programs = [["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]
    count = 0
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        base = Path(temp)
        root = base / "work"
        env = {"HOME": temp, "PATH": "/usr/bin:/bin", "OPENSSL_CONF": os.devnull}
        cert, key = identity(base, "server", env)
        client_cert, client_key = identity(base, "client", env)
        for mutual in [False, True]:
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(cert, key)
            if mutual:
                tls.load_verify_locations(client_cert)
                tls.verify_mode = ssl.CERT_REQUIRED
            with Registry(lambda *_: Reply(packument()), tls=tls) as server:
                if not mutual:
                    for args in ["view p version", "view p version --json", "view p version --silent"]:
                        observations = []
                        for program in programs:
                            r = run_cli(server, root, Case(args), program, isolated_env)
                            if r.code != 1 or r.requests:
                                raise AssertionError("connection without test CA succeeded")
                            observations.append(r.result())
                            shutil.rmtree(root)
                        compare_results("untrusted self-signed leaf", *observations)
                        count += 1
                scope = server.url.removeprefix("https:")
                config = f"cafile={cert}\n"
                if mutual:
                    config += f"{scope}:certfile={client_cert}\n{scope}:keyfile={client_key}\n"
                for location in ["home/.npmrc", "project/.npmrc"]:
                    for args in ["view p version", "view p name --json", "view p dist.shasum --offline"]:
                        case = Case(args, files={location: config})
                        observations = []
                        for program in programs:
                            r = run_cli(server, root, case, program, isolated_env)
                            offline = "--offline" in args
                            if r.code != int(offline) or len(r.requests) != int(not offline):
                                raise AssertionError((program, args, mutual, r.code, r.stderr, r.requests))
                            observations.append(r.result())
                            shutil.rmtree(root)
                        compare_results(f"tls mutual={mutual} {args}", *observations)
                        count += 1
    print(f"TLS: {count} local server and mutual certificate CLI cases match.")
