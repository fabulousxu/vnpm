"""Pinned process transport and node-gyp for JS development workspaces."""

from pathlib import Path
import shutil
import tempfile

from api_runtime import prepare, deploy
from reference import BIN, ROOT, export_reference

EXPECTED = "b9680901be7804b2690a6fee12f307f9deda55044d9af8281bc125cea9202695"
ROOTS = {"@npmcli/promise-spawn": "10.0.1", "node-gyp": "13.0.0"}
SHIM = Path("node_modules/@npmcli/run-script/lib/node-gyp-bin/node-gyp")


def stage(source, dest):
    count = prepare(source, dest, ROOTS)
    target = dest / SHIM
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / "bin/node-gyp-bin/node-gyp", target)
    target.chmod(0o755)
    return count


def install(source, app):
    dest = deploy(source, app, "child", stage, 21, EXPECTED)
    if (dest / SHIM).stat().st_mode & 0o777 != 0o755:
        raise ValueError("unexpected shim mode")
    return dest


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-child-") as td:
        source = Path(td) / "npm"
        export_reference(source)
        install(source, BIN.parent)
