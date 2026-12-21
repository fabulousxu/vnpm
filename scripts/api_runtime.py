"""Install the JS network and stream adapters from the pinned Git export."""

import json
from pathlib import Path
import shutil
import tempfile

from reference import BIN, REVISION, export_reference
from sigstore_runtime import digest, materialize

EXPECTED = "af089db248c00724e0f4497910655af084643cad05b3bf14409c15b9c49937d4"
ROOTS = {"make-fetch-happen": "16.0.1", "jsonparse": "1.3.1", "minipass": "7.1.3"}


def prepare(source, stage):
    inventory = stage / "inventory.json"
    packages = {}
    for name, version in ROOTS.items():
        materialize(source, stage, name, version)
        for item, actual in json.loads(inventory.read_text())["packages"].items():
            if packages.setdefault(item, actual) != actual:
                raise ValueError(f"conflicting dependencies for {item}")
    for item, version in packages.items():
        doc = json.loads((stage / item / "package.json").read_text())
        if doc["name"] in {"npm", "npm-registry-fetch", "npm-package-arg", "@npmcli/arborist"}:
            raise AssertionError(f"unexpected package {doc['name']}")
        if doc["version"] != version:
            raise AssertionError(item)
    data = {"revision": REVISION, "packages": dict(sorted(packages.items()))}
    inventory.write_text(json.dumps(data, indent=2) + "\n")
    return len(packages)


def install(source, app):
    lib = app / "lib"
    if lib.is_symlink():
        raise ValueError("linked library directory")
    lib.mkdir(exist_ok=True, parents=True)
    target = lib / "vnpm-registry"
    with tempfile.TemporaryDirectory(dir=lib) as tmp:
        stage = Path(tmp) / "provider"
        count = prepare(source, stage)
        actual = digest(stage)
        if count != 40 or actual != EXPECTED:
            raise ValueError(f"unexpected registry dependency set: {count} packages, {actual}")
        if target.exists() or target.is_symlink():
            if digest(target) != actual:
                raise ValueError("refusing to replace a different registry adapter")
        else:
            stage.rename(target)
    print(f"JS registry runtime: {count} pinned dependencies, sha256={actual}.")
    return target


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-registry-") as td:
        source = Path(td) / "npm"
        export_reference(source)
        install(source, BIN.parent)
