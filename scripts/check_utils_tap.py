"""Run utility TAP comparisons from one private npm export."""

from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile

from check_explain_tap import check_explain_tap
from check_reify_output_tap import check_reify_output_tap
from check_sbom_tap import check_sbom_tap, pinned_inputs
from check_writer_tap import check_writer_tap
from reference import BIN, REVISION, SOURCE, check_temp_root, isolated_env
from upstream import full_reference, validate_links
from upstream_registry import require_loopback


def sources(env):
    files = pinned_inputs(env)
    for path in ("test/lib/utils/allow-scripts-writer.js", "lib/utils/allow-scripts-writer.js",
                 "workspaces/arborist/lib/script-allowed.js", "lib/utils/allow-scripts-cmd.js",
                 "test/lib/utils/reify-output.js", "lib/utils/reify-output.js",
                 "lib/utils/audit-error.js", "lib/utils/allow-scripts-remediation.js",
                 "tap-snapshots/test/lib/utils/reify-output.js.test.cjs",
                 "test/fixtures/eresolve-explanations.js",
                 "test/lib/utils/explain-dep.js", "lib/utils/explain-dep.js",
                 "test/lib/utils/explain-eresolve.js", "lib/utils/explain-eresolve.js",
                 "tap-snapshots/test/lib/utils/explain-dep.js.test.cjs",
                 "tap-snapshots/test/lib/utils/explain-eresolve.js.test.cjs"):
        files[path] = subprocess.check_output(
            ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
             "cat-file", "blob", f"{REVISION}:{path}"],
            env=env | {"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=20)
    return files


def check_sources(npm, pinned):
    for name, content in pinned.items():
        path = npm / name
        if path.resolve() != path or path.read_bytes() != content:
            raise AssertionError(f"changed utility source, schema or snapshot: {name}")


def check_utils_tap(npm, node, env, raw):
    require_loopback()
    if (npm.resolve().is_relative_to(SOURCE) or raw.resolve().is_relative_to(npm.resolve())
            or any(raw.iterdir())):
        raise ValueError("use an isolated npm export with a separate empty output directory")
    pinned = sources(env)
    checksums = {path: sha256(data).hexdigest() for path, data in pinned.items()}
    (raw / "inputs.json").write_text(json.dumps({"revision": REVISION, "sha256": checksums}, indent=2) + "\n")
    check_sources(npm, pinned)
    for label, check in (("writer", check_writer_tap), ("reify-output", check_reify_output_tap),
                         ("explain", check_explain_tap), ("sbom", check_sbom_tap)):
        target = raw / label
        target.mkdir()
        with tempfile.TemporaryDirectory(dir=npm.parent, prefix=label + ".") as temp:
            clean = env | isolated_env(Path(temp)) | {"PATH": env["PATH"]}
            try:
                check(npm, node, clean, target)
            finally:
                check_sources(npm, pinned)
                validate_links(npm)


def main():
    require_loopback()
    if not (BIN / "dataProbe").is_file():
        raise FileNotFoundError("run lake build dataProbe first")
    raw = Path(tempfile.mkdtemp(prefix="utils-tap.", dir=BIN.parent))
    print(f"Utility TAP records: {raw}", flush=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-utils.", dir=check_temp_root()) as temp:
        npm, node, env = full_reference(Path(temp).resolve())
        check_utils_tap(npm, node, env, raw)


if __name__ == "__main__":
    main()
