"""Offline prototype for hosted Git objects exposed by the Arborist API."""

from pathlib import Path
import tempfile

from api_runtime import prepare, deploy
from reference import BIN, export_reference

EXPECTED = "8750c25d879b1175d30a35885b185caf2fb5f1fed32fadad5169457f3712d07d"
ROOTS = {"hosted-git-info": "10.1.1"}


def stage(source, dest):
    return prepare(source, dest, ROOTS)


def install(source, app):
    return deploy(source, app, "arborist", stage, 2, EXPECTED)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-arborist-provider-") as td:
        source = Path(td) / "npm"
        export_reference(source)
        install(source, BIN.parent)
