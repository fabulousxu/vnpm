"""Pin libnpmdiff's binary extension table, including its upstream MIT notice."""

import json
from pathlib import Path
import tempfile

from reference import ROOT, export_reference


def generate(npm):
    source = npm / "node_modules/binary-extensions"
    names = json.loads((source / "binary-extensions.json").read_text())
    if not all(isinstance(s, str) and s.isascii() for s in names):
        raise ValueError("invalid extension table")
    rows = [", ".join(json.dumps(s) for s in names[i:i+10]) for i in range(0, len(names), 10)]
    return (
        "-- Generated from binary-extensions.json by scripts/binary_data.py.\n"
        "/-\n" + (source / "license").read_text().strip() + "\n-/\n"
        "namespace Vnpm.Diff\n\ndef binaryExtensions : List String := [\n  " +
        ",\n  ".join(rows) + "]\n\nend Vnpm.Diff\n"
    )


def check_binary_data(npm):
    if (ROOT / "Vnpm/Diff/Binary.lean").read_text() != generate(npm):
        raise SystemExit("binary extension table differs from libnpmdiff's dependency")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-binary-") as tmp:
        path = Path(tmp) / "npm"
        export_reference(path)
        print(generate(path), end="")
