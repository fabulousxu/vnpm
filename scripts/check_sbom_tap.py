"""Exercise npm's two unmodified SBOM utility TAP files against real Lean formatters.

The standalone CLI comparisons in check_sbom.py cover loading and graph selection.
These fixtures instead supply selected JS nodes, including deliberately repeated
objects and flags that would not naturally arise in an installed tree.
"""

import json
from pathlib import Path
import re
import subprocess
import time

from check_sbom import normalize
from reference import REVISION, ROOT, SOURCE


SUITES = {"cyclonedx": (28, 25), "spdx": (18, 16)}  # TAP subtests, snapshots
PRELOAD = ROOT / "scripts/js/sbom-tap.cjs"


def pinned_inputs(env):
    files = ["test/schemas/spdx/spdx-2.3.schema.json"]
    files += [f"test/schemas/cyclonedx/{s}.schema.json" for s in ("bom-1.5", "jsf-0.82", "spdx")]
    for fmt in SUITES:
        files.extend([f"test/lib/utils/sbom-{fmt}.js", f"lib/utils/sbom-{fmt}.js",
                      f"tap-snapshots/test/lib/utils/sbom-{fmt}.js.test.cjs"])
    git = ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE, "cat-file", "blob"]
    return {path: subprocess.check_output([*git, f"{REVISION}:{path}"],
                                          env=env | {"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
            for path in files}


def run(cmd, cwd, env, prefix, stdin=b""):
    start = time.time_ns()
    p = subprocess.run(cmd, cwd=cwd, env=env, input=stdin, capture_output=True, timeout=90)
    stop = time.time_ns()
    prefix.with_suffix(".stdout").write_bytes(p.stdout)
    prefix.with_suffix(".stderr").write_bytes(p.stderr)
    prefix.with_suffix(".json").write_text(json.dumps({"start": start, "stop": stop, "status": p.returncode}))
    if p.returncode or p.stderr:
        raise AssertionError(f"SBOM process failed or wrote to stderr, see {prefix}.*")
    return p.stdout, (start, stop)


def tap_report(raw, fmt):
    tests, snapshots = SUITES[fmt]
    plans = re.findall(rb"^1\.\.(\d+)$", raw, re.M)
    passed = re.findall(rb"^ok (\d+) - ", raw, re.M)
    schema = raw.split(b"# Subtest: schema validation\n")
    if (not raw.startswith(b"TAP version 13\n") or plans != [str(tests).encode()] or
            list(map(int, passed)) != list(range(1, tests + 1)) or
            re.search(rb"(?im)^\s*not ok|#\s*(?:skip|todo)\b", raw) or
            raw.count(b" - must match snapshot\n") != snapshots or len(schema) != 2 or
            schema[1].count(b" - expect truthy value\n") != snapshots or
            f"    1..{snapshots}\nok {tests} - schema validation ".encode() not in schema[1]):
        raise AssertionError(f"incomplete {fmt} TAP report")
    # Check every TAP assertion and name. Only durations change between runs.
    return re.sub(rb"(?m)# time=\d+(?:\.\d+)?ms$", b"# time", raw)


def check_sbom_tap(npm, node, env, raw):
    npm, raw = npm.resolve(strict=True), raw.resolve(strict=True)
    if npm.is_relative_to(SOURCE) or raw.is_relative_to(SOURCE) or raw.is_relative_to(npm) or any(raw.iterdir()):
        raise ValueError("SBOM TAP needs an isolated reference and an empty output directory")
    pinned = pinned_inputs(env)

    def check_files():
        for path, expected in pinned.items():
            if (npm / path).read_bytes() != expected:
                raise AssertionError(f"changed SBOM source, schema or snapshot: {path}")

    # Use Lake's built Graph.Sbom modules with an isolated HOME in the probe.
    lib, sysroot = subprocess.check_output(["lake", "env", "printenv", "LEAN_PATH", "LEAN_SYSROOT"],
                                          cwd=ROOT, text=True).splitlines()
    lean = [Path(sysroot) / "bin/lean", "--run", ROOT / "Tests/SbomProbe.lean"]
    ids = set()
    check_files()
    for fmt, (tests, snapshots) in SUITES.items():
        test = f"test/lib/utils/sbom-{fmt}.js"
        cmd = [node, "--no-global-search-paths"]
        ref = raw / f"{fmt}-npm"
        candidate = raw / f"{fmt}-vnpm"
        probe = raw / f"{fmt}-lean"
        requests = ref.with_suffix(".requests.jsonl")
        answers = probe.with_suffix(".stdout")
        baseline, _ = run([*cmd, test], npm, env, raw / f"{fmt}-original")
        expected = tap_report(baseline, fmt)
        check_files()

        def replay(prefix, **inputs):
            options = {"format": fmt, "trace": str(prefix), **inputs}
            output, elapsed = run([*cmd, "--require", PRELOAD, test], npm,
                                  env | {"VNPM_SBOM_TAP": json.dumps(options)}, prefix)
            check_files()
            if tap_report(output, fmt) != expected:
                raise AssertionError(f"TAP assertions changed, see {prefix}.*")
            return elapsed

        ref_times = replay(ref)
        # Pass only projected input nodes to Lean. No npm document, test name
        # or expected snapshot is part of the formatter's input.
        inputs = requests.read_bytes()
        docs, lean_times = run(lean, npm.parent, env | {"LEAN_PATH": lib}, probe, inputs)
        replay(candidate, requests=str(requests), answers=str(answers))
        if (candidate.with_suffix(".requests.jsonl").read_bytes() != inputs or
                candidate.with_suffix(".documents.jsonl").read_bytes() != docs):
            raise AssertionError(f"altered inputs or Lean answers during {fmt} replay")
        original = ref.with_suffix(".documents.jsonl").read_bytes().splitlines()
        if len(original) != tests - 1 or len(inputs.splitlines()) != len(original):
            raise AssertionError(f"incomplete formatter trace for {fmt}")
        for index, (a, b) in enumerate(zip(original, docs.splitlines(), strict=True), 1):
            left, uid = normalize(a, *ref_times)
            right, vid = normalize(b, *lean_times)
            if left != right or uid == vid or uid in ids or vid in ids:
                raise AssertionError(f"{fmt} call {index}: document mismatch or reused UUID, see {raw}")
            ids.update([uid, vid])
        print(f"SBOM {fmt}: {tests} original and {tests} Lean-backed TAP subtests passed, "
              f"{snapshots} snapshots, {len(original)} live document pairs validated by AJV.")
