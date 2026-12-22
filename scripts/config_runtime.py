"""Offline Node adapters for nopt types, INI, process events and CI metadata."""

from pathlib import Path
import tempfile

from api_runtime import prepare, deploy
from reference import BIN, export_reference

EXPECTED = "b4f9797177caa506c2b4a8057aab7a8ce346317c658d1abbab915ef923cf077d"
ROOTS = {"nopt": "10.0.1", "ini": "7.0.0", "proc-log": "7.0.0", "ci-info": "4.4.0"}


def stage(source, dest):
    return prepare(source, dest, ROOTS)


def install(source, app):
    return deploy(source, app, "config", stage, 5, EXPECTED)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-config-") as td:
        source = Path(td) / "npm"
        export_reference(source)
        install(source, BIN.parent)
