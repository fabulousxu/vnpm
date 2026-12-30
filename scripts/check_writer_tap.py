"""Capture unmodified allow-scripts-writer TAP calls and compare the pure Lean writer."""

import json
import re
import subprocess

from check_approval_writer import package, writer_titles
from check_data import json_equal
from reference import BIN, ROOT, SOURCE
from test_ports import guard


TEST = "test/lib/utils/allow-scripts-writer.js"
PRELOAD = ROOT / "scripts/js/approval-writer-tap.cjs"
METHODS = re.compile(r"\b(nameKeyFor|versionedKeyFor|isSingleVersionPin|keyTargetsNode|"
                     r"applyApprovalForPackage|applyDenyForPackage|isScriptAllowed)\(")


def run(command, cwd, env, raw, stdin=b""):
    p = subprocess.run(guard([], command), cwd=cwd, env=env, input=stdin,
                       capture_output=True, timeout=90)
    raw.with_suffix(".stdout").write_bytes(p.stdout)
    raw.with_suffix(".stderr").write_bytes(p.stderr)
    raw.with_suffix(".status").write_text(str(p.returncode) + "\n")
    if p.returncode or p.stderr:
        raise AssertionError(f"{command[0]} failed or wrote to stderr, see {raw}.*")
    return p.stdout


def report(raw, titles):
    text = re.sub(r"(?m)# time=\d+(?:\.\d+)?ms$", "# time", raw.decode())
    opened = re.findall(r"(?m)^# Subtest: (.*)$", text)
    closed = re.findall(r"(?m)^ok (\d+) - (.*) # time$", text)
    plans = list(map(int, re.findall(r"(?m)^    1\.\.(\d+)$", text)))
    if (not text.startswith("TAP version 13\n") or not text.endswith("\n1..66\n# time\n")
            or opened != titles or closed != [(str(i), t) for i, t in enumerate(titles, 1)]
            or len(plans) != 66 or min(plans) == 0 or sum(plans) != 128
            or len(re.findall(r"(?m)^    ok \d+ - ", text)) != 128
            or re.search(r"(?im)^\s*(?:not ok|bail out!)|#\s*(?:skip|todo)\b", text)):
        raise AssertionError("incomplete writer TAP")
    return text


def subject(node):
    if node is None:
        return None
    fields = {k: v for k, v in node.items() if k not in ("root", "isRegistryDependency", "edgesIn", "linksIn")}
    return dict(fields, registry=node.get("isRegistryDependency", False), edges=node.get("edgesIn", []),
                links=[subject(n) for n in node.get("linksIn", [])])


def project(call, npm):
    """Adapt arguments only. The Lean process sees neither test labels nor JS results."""
    method, args = call["method"], call["args"]
    if method == "isSingleVersionPin":
        # Approval.single checks both the package identity and the key type.
        # All parseable inputs in this fixture refer to the same package.
        return dict(action="single", base=str(npm), nodes=[package("pkg")], keys=args)
    if method in ("nameKeyFor", "versionedKeyFor"):
        nodes, row = args, dict(action="keys")
    elif method == "isScriptAllowed":
        nodes, row = args[:1], dict(action="roundtrip")
    elif method == "keyTargetsNode":
        nodes, row = args[1:], dict(action="targets", keys=args[:1])
    elif method in ("applyApprovalForPackage", "applyDenyForPackage"):
        existing, nodes, *options = args
        row = dict(action="approve" if method == "applyApprovalForPackage" else "deny",
                   existing=existing, **(options[0] if options else {}))
    else:
        raise ValueError(method)
    base = (nodes[0] or {}).get("root", {}).get("path", str(npm)) if nodes else str(npm)
    return dict(row, base=base, nodes=[subject(n) for n in nodes])


def expected(call, value):
    method, result = call["method"], call["result"]
    if method in ("nameKeyFor", "versionedKeyFor"):
        [[name, versioned]] = value
        return result, name if method == "nameKeyFor" else versioned
    if method in ("isSingleVersionPin", "keyTargetsNode"):
        return [result], value
    if method == "isScriptAllowed":
        [(key, grant)] = call["args"][1].items()
        if grant is not True:
            raise AssertionError("unexpected generated policy")
        return [key, result], value
    if set(result) not in ({"allowScripts", "changes"}, {"allowScripts", "changes", "warning"}):
        raise AssertionError(f"unexpected writer fields: {result!r}")
    changes = [[e["key"], e["change"]] for e in result["changes"]]
    warnings = [result["warning"]] if "warning" in result else []
    return [json.dumps(result["allowScripts"], separators=(",", ":"), ensure_ascii=False),
            changes, warnings], value


def remote_difference(call, wanted, actual):
    """Record both exact results for the nameless remote archive in upstream test 45."""
    url = "https://example.com/pkg.tgz"
    before = json.dumps({url: False}, separators=(",", ":"))
    message = (f"{url} is a versioned deny; run `npm install-scripts deny this package` "
               "to widen the deny to all versions of this package, or remove the entry "
               "to approve this package.")
    if (call["method"] != "applyApprovalForPackage" or call["args"][0] != {url: False}
            or not json_equal(wanted, [before, [], [message]]) or not json_equal(actual, [before, [], []])):
        raise AssertionError(f"unexpected remote writer results: {call!r}, {wanted!r}, {actual!r}")


def check_writer_tap(npm, node, env, raw, binary=BIN / "dataProbe"):
    if npm.resolve().is_relative_to(SOURCE) or any(raw.iterdir()):
        raise ValueError("writer TAP needs an isolated reference and an empty output directory")
    titles = writer_titles(env)
    trace = raw / "calls.jsonl"
    cmd = [node, "--no-global-search-paths"]
    baseline = run([*cmd, TEST], npm, env, raw / "original")
    instrumented = run([*cmd, "--require", PRELOAD, TEST], npm,
                       env | {"VNPM_APPROVAL_TRACE": str(trace)}, raw / "observed")
    if report(baseline, titles) != report(instrumented, titles):
        raise AssertionError("writer assertions changed under observation")
    calls = [json.loads(line) for line in trace.read_bytes().splitlines()]
    sites = [(i, op) for i, line in enumerate((npm / TEST).read_text().splitlines(), 1)
             for op in METHODS.findall(line)]
    if len(sites) != 90 or sites != [(c["line"], c["method"]) for c in calls]:
        raise AssertionError("missing, reordered or additional writer calls")
    inputs = json.dumps([json.dumps(project(c, npm)) for c in calls]).encode()
    (raw / "inputs.json").write_bytes(inputs)
    answers = json.loads(run([binary, "approvalWriter"], npm, env, raw / "lean", inputs))
    differences = []
    for call, result in zip(calls, answers, strict=True):
        want, got = expected(call, result)
        if not json_equal(want, got):
            differences.append(dict(line=call["line"], expected=want, actual=got))
    (raw / "differences.json").write_text(json.dumps(differences, indent=2) + "\n")
    if [d["line"] for d in differences] != [538]:
        raise AssertionError(f"writer discrepancy changed, see {raw / 'differences.json'}")
    remote_difference(next(c for c in calls if c["line"] == 538),
                      differences[0]["expected"], differences[0]["actual"])
    print("Writer: 66 original TAP subtests, 128 assertions. 89 of 90 observed calls match. "
          "One warning differs for the nameless remote archive (line 538).")

    # Also compare at the upstream call boundary, before the CLI has
    # grouped its input and removed subjects without a trusted identity.
    direct = json.dumps([json.dumps(dict(project(c, npm), writer=True)) for c in calls]).encode()
    (raw / "package-inputs.json").write_bytes(direct)
    answers = json.loads(run([binary, "approvalWriter"], npm, env, raw / "package", direct))
    for call, result in zip(calls, answers, strict=True):
        want, got = expected(call, result)
        if not json_equal(want, got):
            raise AssertionError(("package writer", call["line"], want, got))
    print(f"Package writer before CLI grouping: all {len(answers)} original calls match.")
    check_grouped_writes(npm, cmd, env, raw, binary, calls)


def check_grouped_writes(npm, cmd, env, raw, binary, calls):
    # The package writer alone has no CLI grouping step. Compare this step
    # at both ends, preserving the earlier cross-boundary check verbatim.
    selected = [c for c in calls if c["method"] in ("applyApprovalForPackage", "applyDenyForPackage")]
    if len(selected) != 58:
        raise AssertionError("review package writer calls")
    rows = [dict(project(c, npm), grouped=True) for c in selected]
    remote = next(i for i, c in enumerate(selected) if c["line"] == 538)
    unknown, = rows[remote]["nodes"]
    existing = rows[remote]["existing"]
    a, b = package("a"), package("b")
    for action in ("approve", "deny"):
        for pin in (True, False):
            for nodes in ([unknown], [a, unknown, b, dict(unknown, name=""), package("a", "2.0.0")],
                          [unknown, b, a, unknown, b], [dict(unknown, name=""), unknown]):
                rows.append(dict(base=str(npm), nodes=nodes, action=action, existing=existing, pin=pin, grouped=True))
    payload = json.dumps([json.dumps(row) for row in rows]).encode()
    (raw / "group-inputs.json").write_bytes(payload)
    program = f"""
const compare = require({json.dumps(str(ROOT / 'scripts/js/approval-groups.cjs'))})
const Command = require('./lib/utils/allow-scripts-cmd.js')
const inputs = JSON.parse(require('node:fs').readFileSync(0, 'utf8'))
compare(inputs, Command, process.env.TMPDIR).then(results => {{
  console.log(JSON.stringify(results))
}})
"""
    expected_rows = json.loads(run([*cmd, "-e", program], npm, env, raw / "groups-reference", payload))
    answers = json.loads(run([binary, "approvalWriter"], npm, env, raw / "groups-lean", payload))
    for i, (row, expected_row, answer) in enumerate(zip(rows, expected_rows, answers, strict=True)):
        if not json_equal(expected_row, answer):
            raise AssertionError(("command grouping", i, row, expected_row, answer))
    unchanged = json.dumps(existing, separators=(",", ":"))
    if answers[remote] != [[], ["skipping pkg: no trusted identity for policy key"], [], [], unchanged]:
        raise AssertionError(("unidentified archive diagnostic", answers[remote]))
    print(f"Approval command: {len(selected)} writer inputs and {len(rows) - len(selected)} additional "
          "grouping, warning, summary and policy comparisons match.")
