"""Audit the pinned npm root TAP and its per-subtest vnpm evidence map.

The map describes test intent. This reader never runs vnpm and cannot
promote a reference result or a link to a successful vnpm comparison.
"""
from __future__ import annotations

import argparse
import ast
from collections import Counter
from dataclasses import dataclass, field
from functools import lru_cache
import hashlib
import json
from pathlib import Path
import re
import subprocess

from reference import REVISION, ROOT, SOURCE


EVIDENCE = ROOT / "scripts/root_evidence"
KINDS = {"differential", "model", "reference", "gap", "platform", "difference"}
# The nine files chosen in docs/P11-PLAN.md before the full B1 audit.
A4_SAMPLE = {
    "test/lib/commands/ls.js", "test/lib/commands/install.js", "test/lib/commands/config.js",
    "test/lib/utils/display.js", "test/lib/utils/validate-lockfile.js", "test/lib/utils/get-workspaces.js",
    "test/lib/npm.js", "test/lib/cli/entry.js", "test/bin/npx-cli.js",
}
# Reviewed Linux TAP for the pinned revision. Re-audit titles, occurrence
# numbers, plans, skip reasons and evidence group boundaries on an update.
TAP_DIGEST = "b67b485700308a0c24797971592e41eed8380c91d5fb114f30092b6c965e7e5f"
KEY_DIGEST = "a80fb8d21bd899195cf724943caf8801a5b1914869e133287c995bc3dbcffc91"
COVERAGE_DIGEST = "cffecfda171db1784d716910dcebcf85f7521184b11761ee6e83e2919000991f"


def digest(value):
    data = json.dumps([REVISION, value], ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    return hashlib.sha256(data.encode()).hexdigest()


def tracked_js(*paths):
    output = subprocess.check_output(["git", "--no-optional-locks", "-C", SOURCE,
                                      "ls-tree", "-r", "--name-only", "-z", REVISION, "--", *paths])
    return {p for p in output.decode().split("\0") if p.endswith(".js")}


def pinned_files():
    files = {p for p in tracked_js("test") if not p.startswith("test/fixtures/")}
    if len(files) != 129:
        raise ValueError(f"unexpected root test file count: {len(files)}")
    return files


@dataclass
class Suite:
    name: str
    line: int
    rows: list[Suite | str] = field(default_factory=list)
    plan: int | None = None

    def finish(self):
        if self.plan != len(self.rows):
            raise ValueError(f"line {self.line}: {self.name!r} planned {self.plan}, got {len(self.rows)}")


# Read the nested TAP 13 subset emitted by the pinned root_test driver.
# Printed CLI output may be interleaved inside a test. Check control
# records, closing names, all plans and even anonymous child subtests.
def parse_tap(raw):
    lines = raw.decode().splitlines()
    if not lines or lines[0] != "TAP version 13" or lines.count(lines[0]) != 1:
        raise ValueError("expected a single root TAP 13 report on stdout")
    stack = [Suite("", 1)]
    for no, line in enumerate(lines[1:], 2):
        body = line.lstrip()
        if re.match(r"(?i)^(?:not ok\b|bail out!)", body):
            raise ValueError(f"line {no}: failed TAP result: {body}")
        if not re.match(r"^(?:# Subtest|ok\b|1\.\.)", body):
            continue
        depth, extra = divmod(len(line) - len(body), 4)
        if extra or depth >= len(stack) or not line.startswith("    " * depth):
            raise ValueError(f"line {no}: invalid TAP indentation")
        here = stack[depth]
        opened = re.fullmatch(r"# Subtest(?:: (.+))?", body)
        plan = re.fullmatch(r"1\.\.(\d+)", body)
        result = re.fullmatch(r"ok (\d+)(?: - (.*))?", re.sub(r" # time=\d+(?:\.\d+)?ms$", "", body))
        if opened and depth == len(stack) - 1:
            stack.append(Suite(opened[1] or "", no))
        elif plan and depth == len(stack) - 1 and here.plan is None:
            here.plan = int(plan[1])
        elif result and int(result[1]) == len(here.rows) + 1:
            name = result[2] or ""
            if re.search(r" # (?:TODO\b|SKIP no tests found)", name, re.I):
                raise ValueError(f"line {no}: unexpected directive: {name}")
            if depth == len(stack) - 2:
                child = stack.pop()
                child.finish()
                # TAP retains trailing whitespace at the opening, but
                # strips it from the closing result. Keep the raw opening.
                if child.name.rstrip() != name:
                    raise ValueError(f"line {no}: closed {child.name!r} as {name!r}")
                here.rows.append(child)
            elif depth == len(stack) - 1 and depth > 0:
                here.rows.append(name)
            else:
                raise ValueError(f"line {no}: expected a subtest result")
        else:
            raise ValueError(f"line {no}: unexpected TAP record: {body}")
    if len(stack) != 1:
        raise ValueError(f"unclosed TAP subtest: {stack[-1].name!r}")
    root = stack[0]
    root.finish()
    files = {suite.name: suite for suite in root.rows}
    if len(files) != len(root.rows):
        raise ValueError("duplicate TAP test file")
    coverage = [s for s in lines if s.startswith("All files")]
    if len(coverage) != 1 or not re.fullmatch(r"All files(?:\s*\|\s*100){4}\s*\|\s*", coverage[0]):
        raise ValueError("missing or incomplete reference coverage")
    return files


def coverage_paths(raw):
    """Read every coverage row, including the file scope of the 100% totals."""
    lines = raw.decode().splitlines()
    start = [n for n, line in enumerate(lines) if line.startswith("All files")]
    if len(start) != 1 or not re.fullmatch(r"-+(?:\|-+){5}", lines[-1]):
        raise ValueError("missing or incomplete reference coverage table")
    directory = None
    files = []
    for number, line in enumerate(lines[start[0]:-1]):
        row = re.fullmatch(r"([^|]+?)(?:\s*\|\s*100){4}\s*\|\s*", line)
        if not row:
            raise ValueError(f"incomplete reference coverage: {line}")
        name = row[1]
        if number == 0 and name == "All files":
            continue
        if name == " npm" or name.startswith(" npm/"):
            directory = name[4:].lstrip("/")
        elif directory is not None and name.startswith("  ") and name.endswith(".js"):
            files.append((Path(directory) / name[2:]).as_posix())
        else:
            raise ValueError(f"unexpected reference coverage label: {name!r}")
    return files


def reference_coverage(raw):
    files = coverage_paths(raw)
    if digest(files) != COVERAGE_DIGEST:
        raise ValueError("reference coverage file list changed")
    scope = tracked_js("index.js", "bin", "lib", "scripts/disable-agent-for-tests.js")
    return {"reported": files, "unlisted_in_scope": sorted(scope - set(files))}


def identity(suite, path):
    # test/lib/commands/deprecate.js awaits four independent assertions
    # in Promise.all. Their completion order varies. Keep each result and
    # multiplicity, and preserve execution order in the raw TAP and report.
    rows = [identity(row, path + (row.name,)) if isinstance(row, Suite) else row
            for row in suite.rows]
    if path == ("test/lib/commands/deprecate.js", "completion") and all(
            isinstance(item, str) for item in rows[:4]):
        rows[:4] = sorted(rows[:4])
    return [suite.name, rows]


def index_tap(files):
    """File-local preorder for named nodes, independent of TAP file scheduling."""
    nodes = {}
    for file, top in sorted(files.items()):
        occurrences = Counter()
        named = 0

        def visit(suite, path, parent):
            nonlocal named
            for number, row in enumerate(suite.rows, 1):
                if isinstance(row, str):
                    if suite is top:
                        nodes[file, "direct", number] = {"assertion": row}
                    elif parent is not None:
                        parent["assertions"].append(row)
                elif not row.name:
                    if parent is None:
                        raise ValueError(f"{file}: anonymous subtest with no named parent")
                    parent["anonymous_plans"].append(row.plan)
                    visit(row, path, parent)
                else:
                    names = path + (row.name,)
                    occurrences[names] += 1
                    item = {"path": list(names), "occurrence": occurrences[names],
                            "tap_line": row.line, "plan": row.plan, "assertions": [], "anonymous_plans": []}
                    named += 1
                    nodes[file, "ids", named] = item
                    visit(row, names, item)

        visit(top, (), None)
    return nodes


def reference_index(raw):
    files = parse_tap(raw)
    expected = pinned_files()
    if files.keys() != expected:
        raise ValueError("TAP file list does not match the pinned npm revision")
    fingerprint = digest({f: identity(s, (f,)) for f, s in files.items()})
    if fingerprint != TAP_DIGEST:
        raise ValueError(f"root TAP contents changed, review titles, plans and assertions ({fingerprint})")
    nodes = index_tap(files)
    check_keys(nodes, expected)
    return nodes


def json_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate JSON object key")
    return result


@lru_cache(maxsize=32)
def python_symbols(text):
    names = set()
    for node in ast.walk(ast.parse(text)):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            names.add(node.name)
        elif isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store):
            names.add(node.id)
    return names


# Test code often points at a call, not the function's definition. Ignore
# ordinary comments and quoted messages when locating such references.
LEAN_NON_CODE = re.compile(r'"(?:\\.|[^"\\])*"|--[^\n]*|/-[\s\S]*?-/')
JS_NON_CODE = re.compile(r"""(["'`])(?:\\.|(?!\1)[^\\])*\1|//[^\n]*|/\*[\s\S]*?\*/""")


@lru_cache(maxsize=32)
def source_tokens(text, suffix):
    if suffix == ".lean":
        return LEAN_NON_CODE.sub(" ", text)
    if suffix in (".js", ".cjs", ".mjs"):
        return JS_NON_CODE.sub(" ", text)
    return text


def anchor_exists(text, suffix, anchor):
    lines = re.fullmatch(r"L?(\d+)(?:-L?(\d+))?", anchor)
    if lines:
        return 1 <= int(lines[1]) <= int(lines[2] or lines[1]) <= len(text.splitlines())
    if suffix == ".py":
        return anchor in python_symbols(text)
    return re.search(r"(?<!\w)" + re.escape(anchor) + r"(?!\w)", source_tokens(text, suffix)) is not None


def check_link(link, root, cache):
    path, mark, anchor = link.partition("#")
    candidate = root / path
    if (not path or Path(path).is_absolute() or ".." in Path(path).parts or
            Path(path).as_posix() != path or candidate.resolve() != candidate
            or not candidate.is_file() or any(p.startswith(".") for p in Path(path).parts)):
        raise ValueError(f"invalid evidence path: {link!r}")
    if mark:
        if path not in cache:
            cache[path] = candidate.read_text(encoding="utf-8")
        if not anchor.strip() or not anchor_exists(cache[path], candidate.suffix, anchor):
            raise ValueError(f"missing evidence anchor: {link!r}")


def read_evidence(directory=EVIDENCE, root=ROOT):
    root = root.resolve()
    cache = {}
    rows = {}
    for shard in sorted(directory.glob("*.json")):
        if shard.is_symlink() or not shard.resolve().is_relative_to(root):
            raise ValueError(f"invalid evidence shard: {shard}")
        groups = json.loads(shard.read_text(encoding="utf-8"), object_pairs_hook=json_object)
        if not isinstance(groups, list) or not groups:
            raise ValueError(f"expected nonempty groups: {shard}")
        for index, row in enumerate(groups, 1):
            source = f"{shard.name}[{index}]"
            if not isinstance(row, dict):
                raise ValueError(f"{source}: expected object")
            field_name = "ids" if "ids" in row else "direct"
            if set(row) != {"file", field_name, "kind", "evidence", "note"}:
                raise ValueError(f"{source}: invalid fields")
            file, kind, links = row["file"], row["kind"], row["evidence"]
            if (not isinstance(file, str) or not isinstance(kind, str) or kind not in KINDS or
                    not isinstance(row["note"], str) or not row["note"].strip() or
                    not isinstance(row[field_name], list) or not row[field_name] or
                    not isinstance(links, list) or not all(isinstance(s, str) for s in links)):
                raise ValueError(f"{source}: invalid evidence group")
            for link in links:
                check_link(link, root, cache)
            if kind in ("differential", "model", "difference") and not any(
                    path.startswith(("Tests/", "Vnpm/Proofs/", "scripts/check_", "scripts/js/"))
                    for path in links):
                raise ValueError(f"{source}: vnpm test or proof evidence required for {kind}")
            for number in row[field_name]:
                key = file, field_name, number
                if type(number) is not int or number < 1:
                    raise ValueError(f"{source}: invalid ID {number!r}")
                if key in rows:
                    raise ValueError(f"{source}: duplicate {key} from {rows[key]['group']}")
                rows[key] = dict(kind=kind, group=source, note=row["note"], evidence=links)
    return rows


def check_keys(rows, files):
    names = {key[0] for key in rows}
    if names != files:
        raise ValueError(f"unexpected root evidence files: missing {sorted(files - names)}, "
                         f"extra {sorted(names - files)}")
    if digest(sorted(rows)) != KEY_DIGEST:
        raise ValueError("unexpected root evidence IDs, run with --tap to locate the mismatch")


def summary(rows):
    return {key: dict(sorted(Counter(row["kind"] for (_, tag, _), row in rows.items()
                                    if tag == key).items())) for key in ("ids", "direct")}


def named_distribution(ledger):
    """Two independent partitions of named nodes. File-root results use mappings.direct."""
    def describe(items):
        return {"files": len({row["file"] for row in items}), "named": len(items),
                "groups": len({row["group"] for row in items}),
                "results": sum(len(row["assertions"]) for row in items),
                "kinds": dict(sorted(Counter(row["kind"] for row in items).items()))}

    named = [row for row in ledger if "ids" in row]
    shards = {}
    for row in named:
        shards.setdefault(row["group"].rsplit("[", 1)[0], []).append(row)
    return {"A4": describe([row for row in named if row["file"] in A4_SAMPLE]),
            "B1": describe([row for row in named if row["file"] not in A4_SAMPLE]),
            "shards": {name: describe(shards[name]) for name in sorted(shards)}}


def follow_up(rows):
    """Rank files within each review category without summing unlike entries."""
    result = {}
    for kind in ("gap", "difference", "platform"):
        counts = Counter(file for (file, _, _), row in rows.items() if row["kind"] == kind)
        result[kind] = [{"file": file, "entries": counts[file]}
                        for file in sorted(counts, key=lambda file: (-counts[file], file))]
    return result


def reference_counts(nodes):
    named = [n for (_, kind, _), n in nodes.items() if kind == "ids"]
    direct = [n["assertion"] for (_, kind, _), n in nodes.items() if kind == "direct"]
    results = direct + [s for n in named for s in n["assertions"]]
    return {"files": len({key[0] for key in nodes}), "named": len(named), "direct": len(direct),
            "anonymous": sum(len(n["anonymous_plans"]) for n in named),
            "empty_plans": sum(n["plan"] == 0 for n in named),
            "containers": sum(not n["assertions"] and n["plan"] > 0 for n in named),
            "results": len(results), "skipped": sum(" # SKIP" in s for s in results)}


def check_root_evidence():
    """Static file/ID/anchor check for the default differential suite."""
    rows = read_evidence()
    check_keys(rows, pinned_files())
    print(f"Root test links only (no vnpm pass counts): {summary(rows)}")


def merge(nodes, rows):
    if rows.keys() != nodes.keys():
        missing = sorted(nodes.keys() - rows.keys())
        extra = sorted(rows.keys() - nodes.keys())
        raise ValueError(f"incomplete root evidence: {len(missing)} missing {missing[:5]}, "
                         f"{len(extra)} extra {extra[:5]}")
    for key, node in nodes.items():
        labels = node.get("assertions", [node.get("assertion", "")])
        if any(" # SKIP" in s for s in labels) and rows[key]["kind"] != "platform":
            raise ValueError(f"missing platform classification for skipped reference result: {key}")
    return [dict(file=file, **{field: number}, **node, **rows[file, field, number])
            for (file, field, number), node in nodes.items()]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--tap", type=Path, help="stdout of scripts/upstream.py test")
    source.add_argument("--links", action="store_true", help="check IDs and evidence links only")
    out = parser.add_mutually_exclusive_group()
    out.add_argument("--index", type=Path, help="extract only the reviewed reference index")
    out.add_argument("--report", type=Path, help="write reference observations joined with evidence links")
    args = parser.parse_args()
    if args.links:
        if args.index or args.report:
            parser.error("a report or index requires --tap")
        check_root_evidence()
        return
    raw = args.tap.read_bytes()
    nodes = reference_index(raw)
    data = {"revision": REVISION, "tap_sha256": hashlib.sha256(raw).hexdigest(),
            "reference_counts": reference_counts(nodes), "coverage": reference_coverage(raw),
            "vnpm_results": None}
    if args.index:
        data["reference"] = [dict(file=f, **{field: n}, **node)
                             for (f, field, n), node in nodes.items()]
        print(f"Reference index only: {data['reference_counts']}")
    else:
        rows = read_evidence()
        data["ledger"] = merge(nodes, rows)
        data["mappings"] = summary(rows)
        data["named_distribution"] = named_distribution(data["ledger"])
        data["follow_up"] = follow_up(rows)
        print(f"Root TAP and evidence links (no vnpm pass counts): {data['mappings']}")
    target = args.index or args.report
    if target:
        if target.resolve().is_relative_to(SOURCE):
            raise ValueError("output inside reference checkout")
        with target.open("x", encoding="utf-8") as stream:
            json.dump(data, stream, indent=2, ensure_ascii=False)
            stream.write("\n")


if __name__ == "__main__":
    main()
