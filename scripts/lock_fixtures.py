"""Extract lock data and manifests from the pinned Arborist tests, without scripts."""

import io
from pathlib import Path
import subprocess
import tarfile

from reference import REVISION, SOURCE


def export_locks(root):
    subtree = "workspaces/arborist/test/fixtures"
    files = ["package-lock.json", "package.json", "npm-shrinkwrap.json", ".package-lock.json"]
    archive = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--",
        *(f":(glob){subtree}/**/{name}" for name in files),
    ])
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        for entry in tar:
            if entry.isfile() and Path(entry.name).name in files:
                tar.extract(entry, root, filter="data")
    folder = root / subtree
    locks = sorted(folder.rglob("package-lock.json"))
    if len(locks) != 94:
        raise SystemExit(f"expected all 94 pinned Arborist package locks, found {len(locks)}")
    return folder
