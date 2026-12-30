"""Exercise @npmcli/config's single-null domain without changing host interfaces."""

import os
from pathlib import Path
import subprocess
import sys

from check_cli import Case, check_cases
from check_options import check_options
from reference import BIN, isolated_env


def cases():
    for flag in ("--no-local-address", "--no-no-local-address"):
        for value in ("null", "false", "true", "127.0.0.1"):
            yield Case(["config", "get", "local-address", flag, value, "--json"])
            yield Case(["config", "get", "local-address", flag + "=" + value, "--json"])
    for value in ("127.0.0.1", "::1", "invalid-address", "null", "false", "0.0.0.0"):
        for args in ("get local-address", "config list", "config list --json", "prefix"):
            yield Case(args + " --local-address=" + value)
            yield Case(args, env={"npm_config_local_address": value})
            for path in ("home/.npmrc", "project/.npmrc", "prefix/npmrc"):
                yield Case(args, files={path: f"local-address={value}\n"})
        yield Case("config set local-address=" + value)
    for args in ("get local-address", "config list --json", "prefix"):
        for flag in ("--no-local-address", "--local-address", "--local-address=",
                     "--local-address=127.0.0.1 --local-address=null",
                     "--local-address=null --local-address=::1"):
            yield Case(args + " " + flag)


def check_no_addresses(npm, binary, env):
    # An isolated network namespace starts with the loopback interface down.
    # Do not change the network stack of this driver or of the other fixtures.
    subprocess.run(["unshare", "--user", "--map-current-user", "--net", "--",
                    sys.executable, "-E", "-s", Path(__file__).resolve(), npm, binary],
                   env=env, check=True, timeout=180)


if __name__ == "__main__":
    target, executable = map(Path, sys.argv[1:])
    inspect = """const os = require('node:os')
      const { definitions } = require('@npmcli/config/lib/definitions')
      console.log(JSON.stringify([os.networkInterfaces(), definitions['local-address'].type]))"""
    probe = subprocess.check_output(["node", "--no-global-search-paths", "-e", inspect],
                                    cwd=target, env=os.environ, timeout=30)
    if probe != b"[{},[null]]\n":
        raise AssertionError(f"Unexpected local-address domain: {probe!r}")
    check_options(target, dict(os.environ), BIN / "argvProbe")
    check_cases("No interface addresses", list(cases()), target, executable, isolated_env)
