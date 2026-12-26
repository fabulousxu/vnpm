"""Compare the actual explain-dep and explain-eresolve TAP calls with Lean."""

from collections import Counter
import json
import re
import subprocess
from pathlib import Path
import tempfile

from check_data import json_equal
from reference import BIN, ROOT, SOURCE
from test_ports import guard


PRELOAD = ROOT / "scripts/js/explain-tap.cjs"
SUITES = {
    "explain-dep": (
        ["prodDep", "deepDev", "optional", "peer", "bundled", "extraneous", "overridden",
         "packageExtensions", "npmExtension", "manyDeps", "workspaces"],
        ["print color", "print nocolor", "explain color deep", "explain nocolor shallow"],
        ["circular dependency does not recurse infinitely", "circular dependency from other side",
         "explainEdge without seen parameter", "ellipses test one", "ellipses test two"],
        {("printNode", True, "undefined"): 11, ("printNode", False, "undefined"): 11,
         ("explainNode", True, "Infinity"): 11, ("explainNode", False, "2"): 13,
         ("explainNode", False, "Infinity"): 2, ("explainEdge", False, "2"): 1}),
    "explain-eresolve": (
        ["cycleNested", "withShrinkwrap", "chain-conflict", "gatsby",
         "no current node, but has current edge", "no current node, no current edge, idk",
         "eslint-plugin case"],
        ["report with color", "report from color", "report with no color", "same report written for object",
         "explain with color, depth of 2", "explain with no color, depth of 6"], [],
        {("report", True, "undefined"): 7, ("report", False, "undefined"): 7,
         ("explain", True, "2"): 7, ("explain", False, "6"): 7}),
}


def run(command, cwd, env, raw, stdin=b""):
    p = subprocess.run(guard([], command), cwd=cwd, env=env, input=stdin,
                       capture_output=True, timeout=90)
    raw.with_suffix(".stdout").write_bytes(p.stdout)
    raw.with_suffix(".stderr").write_bytes(p.stderr)
    raw.with_suffix(".status").write_text(str(p.returncode) + "\n")
    if p.returncode or p.stderr:
        raise AssertionError(f"explanation process failed or wrote to stderr, see {raw}.*")
    return p.stdout


def check_tap(suite, data):
    titles, assertions, extra, _ = SUITES[suite]
    lines = ["TAP version 13", "# Subtest: basic"]
    for number, title in enumerate(titles, 1):
        lines.append(f"    # Subtest: {title}")
        lines.extend(f"        ok {i} - {s}" for i, s in enumerate(assertions, 1))
        lines.extend([f"        1..{len(assertions)}", f"    ok {number} - {title} # time", "    "])
    lines.extend(f"    ok {i} - {s}" for i, s in enumerate(extra, len(titles) + 1))
    lines.extend([f"    1..{len(titles) + len(extra)}", "ok 1 - basic # time", "", "1..1", "# time", ""])
    # Each TAP process has independent durations. Keep both unmodified streams.
    if re.sub(r"(?m)# time=\d+(?:\.\d+)?ms$", "# time", data.decode()) != "\n".join(lines):
        raise AssertionError(f"incomplete or unexpected {suite} TAP output")


def check_explain_tap(npm, node, env, raw, binary=BIN / "dataProbe"):
    if (npm.resolve().is_relative_to(SOURCE) or raw.resolve().is_relative_to(npm.resolve())
            or any(raw.iterdir())):
        raise ValueError("explain TAP requires a private export and an empty output directory")
    cmd = [node, "--no-global-search-paths"]
    for suite, (_, _, _, counts) in SUITES.items():
        out = raw / suite
        out.mkdir()
        test = f"test/lib/utils/{suite}.js"
        check_tap(suite, run([*cmd, test], npm, env, out / "original"))
        trace = out / "calls.jsonl"
        check_tap(suite, run([*cmd, "--require", PRELOAD, test], npm,
                             env | {"VNPM_EXPLAIN_TRACE": str(trace)}, out / "observed"))
        calls = [json.loads(line) for line in trace.read_bytes().splitlines()]
        items = [c["data"] for c in calls]
        if Counter((d["method"], d["color"], d["depth"]) for d in items) != counts:
            raise AssertionError(f"unexpected {suite} method calls")
        inputs = json.dumps([json.dumps(d, ensure_ascii=False) for d in items], ensure_ascii=False).encode()
        (out / "inputs.json").write_bytes(inputs)
        with tempfile.TemporaryDirectory(dir=npm.parent, prefix="explain.") as cwd:
            answers = json.loads(run([binary, "explainErrors"], cwd, env, out / "lean", inputs))
            if any(Path(cwd).iterdir()):
                raise AssertionError("pure explanation renderer wrote to its working directory")
        for i, (call, actual) in enumerate(zip(calls, answers, strict=True), 1):
            if not json_equal(call["result"], actual):
                raise AssertionError(f"{suite} call {i} differs, see {out}")
        print(f"{suite}: {len(calls)} observed calls match Lean.")
