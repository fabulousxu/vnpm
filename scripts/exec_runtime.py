"""Verified exit and prompt I/O for the development libnpmexec adapter."""

from pathlib import Path
import tempfile

from api_runtime import prepare, deploy
from reference import BIN, export_reference

EXPECTED = "4be911b094c12d41300a03603a127c867e8141e7fb168192ee655067f3539042"
ROOTS = {"signal-exit": "4.1.0", "read": "6.0.0"}


def stage(source, dest):
    return prepare(source, dest, ROOTS)


def install(source, app):
    return deploy(source, app, "exec", stage, 3, EXPECTED)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-exec-") as td:
        source = Path(td) / "npm"
        export_reference(source)
        install(source, BIN.parent)
