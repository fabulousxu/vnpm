"""Exercise the versioned, length-delimited buffer transport."""

import json
from pathlib import Path
import subprocess
import tempfile

from check_archive import tar_bytes
from reference import ROOT, isolated_env
from test_ports import guard


def check_api_binary(npm):
    with tempfile.TemporaryDirectory(prefix="vnpm-api-binary-") as td:
        root = Path(td)
        for i, name in enumerate(("plain", "@a/b", "dash-2")):
            doc = {"name": name, "version": "1.0.0", "bin": "./cli.sh", "custom": [None, 2, "a"]}
            for suffix in ("tar", "tgz"):
                (root / f"{i}.{suffix}").write_bytes(tar_bytes(
                    {"package/package.json": json.dumps(doc), "package/cli.sh": "#!/bin/sh\nexit 0\n",
                     "package/asset": b"\xff\x00" * 800}, compressed=suffix == "tgz"))
        command = ["node", "--no-global-search-paths", ROOT / "scripts/js/binary.cjs", npm]
        proc = subprocess.run(guard([], command), cwd=root, env=isolated_env(root), capture_output=True, timeout=120)
        if proc.returncode or proc.stderr:
            raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
        report = json.loads(proc.stdout)
        if report != {"accepted": 264, "refused": 130, "invalid": 17, "manifests": 6}:
            raise AssertionError(report)
        print(f"Binary API: {report}.")
