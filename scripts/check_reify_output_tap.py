"""Compare actual arguments and proc-log events from the pinned reify-output test."""

from itertools import product
import json
import re

from check_data import json_equal
from check_writer_tap import run
from reference import BIN, ROOT, SOURCE


TEST = "test/lib/utils/reify-output.js"
PRELOAD = ROOT / "scripts/js/reify-output-tap.cjs"


def matrix():
    for added, removed, changed, audited, buffered in product(
            range(3), range(3), range(3), range(3), (True, False)):
        yield dict(added=added, removed=removed, changed=changed,
                   audited=audited, json=buffered), "install"
    for buffered in (True, False):
        yield dict(added=0, removed=0, changed=0, audited=2, json=buffered), "audit"


def report(raw):
    text = re.sub(r"(?m)# time=\d+(?:\.\d+)?ms$", "# time", raw.decode())
    labels = re.findall(r"(?m)^        ok 1 - (\{.*\})$", text)
    expected = [json.dumps(fields, separators=(",", ":")) for fields, _ in matrix()]
    if (not text.startswith("TAP version 13\n") or not text.endswith("\n1..19\n# time\n")
            or len(re.findall(r"(?m)^ *# Subtest: ", text)) != 32
            or len(re.findall(r"(?m)^    # Subtest$", text)) != 164
            or len(re.findall(r"(?m)^ *ok \d+.* # time$", text)) != 196
            or len(re.findall(r"(?m)^ *ok (?!.*# time)", text)) != 198
            or labels != expected or len(labels) != 164
            or re.search(r"(?im)^\s*(?:not ok|bail out!)|#\s*(?:skip|todo)\b", text)):
        raise AssertionError("incomplete reify-output TAP")
    return text


def check_matrix(calls):
    # The first twelve calls cover funding and audit status. The next 164
    # are unnamed TAP cases. Check their arguments independently of snapshots.
    if len(calls) != 190:
        raise AssertionError("incomplete reify-output calls")
    for row, (fields, command) in zip(calls[12:176], matrix(), strict=True):
        d = row["input"]
        actions = (["some random unexpected junk"] + ["ADD"] * fields["added"]
                   + ["REMOVE"] * fields["removed"] + ["CHANGE"] * fields["changed"])
        if (actions != [c["action"] for c in d["children"]]
                or d["config"]["command"] != command or d["config"]["json"] is not fields["json"]
                or not json_equal(d["inventory"], fields["audited"])
                or bool(d["auditReport"]) != bool(fields["audited"])):
            raise AssertionError(f"reify-output matrix changed for {fields}, {command}")


def expected(row):
    cfg = row["input"]["config"]
    ref = row["reference"]
    if ("before" in ref or ("after" in ref) != (cfg.get("command") == "audit")
            or len(row["input"]["elapsed"]) != int(not (cfg["silent"] or cfg["json"]))):
        raise AssertionError("unexpected exit-code or clock observation")
    stdout = stderr = ""
    visits = []
    for event in ref["output"]:
        match event:
            case ["standard"]:
                stdout += "\n"
            case ["standard", str(text)]:
                stdout += text + "\n"
            case ["buffer", dict(doc)]:
                stdout += json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
            case _:
                raise AssertionError(f"unexpected output event: {event!r}")
    for event in ref["logs"]:
        match event:
            case ["silly", action, location]:
                visits.append([action, location])
            case ["warn", "install-scripts", str(body)]:
                # npm prepends the level and title to each displayed line.
                for line in body.split("\n"):
                    stderr += "npm warn install-scripts" + (" " + line if line else "") + "\n"
            case _:
                raise AssertionError(f"unexpected log event: {event!r}")
    return [stdout, stderr, ref.get("after", 0), visits]


def check_reify_output_tap(npm, node, env, raw, binary=BIN / "dataProbe"):
    if npm.resolve().is_relative_to(SOURCE) or any(raw.iterdir()):
        raise ValueError("reify-output TAP needs an isolated export and an empty output directory")
    cmd = [node, "--no-global-search-paths"]
    trace = raw / "calls.jsonl"
    baseline = run([*cmd, TEST], npm, env, raw / "original")
    observed = run([*cmd, "--require", PRELOAD, TEST], npm,
                   env | {"VNPM_REIFY_TRACE": str(trace)}, raw / "observed")
    if report(baseline) != report(observed):
        raise AssertionError("reify-output TAP assertions changed under observation")
    calls = [json.loads(line) for line in trace.read_bytes().splitlines()]
    check_matrix(calls)
    inputs = json.dumps([json.dumps(row["input"]) for row in calls]).encode()
    (raw / "inputs.json").write_bytes(inputs)
    wanted = [expected(row) for row in calls]
    (raw / "expected.json").write_text(json.dumps(wanted, indent=2) + "\n")
    result = json.loads(run([binary, "reifyOutput"], npm, env, raw / "lean", inputs))
    failures = [n for n, (a, b) in enumerate(zip(wanted, result, strict=True), 1)
                if not json_equal(a, b)]
    if failures:
        raise AssertionError(f"reify-output mismatches at calls {failures}, see {raw}")
    print("reify-output: 198 original assertions, 190 matching calls including all "
          "164 change-summary snapshots.")
