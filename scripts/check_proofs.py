"""Audit source coverage, declaration owners and transitive kernel dependencies."""
import json
import os
import re
import subprocess
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / ".lake/build/proofs"
DRIVERS = ("Main", "Vnpx", "Prefix", "Arborist", "Api", "Manual")


class Decl(NamedTuple):
    name: str
    user: str
    module: str
    line: int
    kind: str
    types: list[str]
    uses: list[str]
    axioms: list[str]
    unsafe: bool
    partial: bool
    projection: bool


def command():
    script = (ROOT / "scripts/proof_inventory.lean").read_text()
    roots = []
    for name in DRIVERS:
        source = (ROOT / (name + ".lean")).read_text()
        # The root aggregator already imports the dependencies of the drivers.
        body = re.sub(r"^import Vnpm(?:\.\w+)*\n", "", source, flags=re.MULTILINE)
        ns = f"Driver{name}"
        script += f"\nnamespace {ns}\n{body}\nend {ns}\n"
        roots.append("``" + ns + ".main")
    return script + "\nrun_cmd Inventory.dump #[" + ", ".join(roots) + "]\n"


def inventory():
    subprocess.run(["lake", "build", "Vnpm"], cwd=ROOT, check=True)
    DEST.mkdir(parents=True, exist_ok=True)
    output = DEST / "kernel.jsonl"
    subprocess.run(["lake", "env", "lean", "--stdin"], cwd=ROOT, check=True,
                   input=command(), text=True, env={**os.environ, "VNPM_PROOF_INDEX": str(output)})
    with output.open() as data:
        modules = set(json.loads(next(data)))
        entries = dict(json.loads(next(data)) for _ in DRIVERS)
        declarations = [Decl(*json.loads(row)) for row in data]
    return modules, entries, declarations


# Inline attributes precede the visibility marker. Keep the theorem
# name tied to its Lean selection range even if more syntax is added.
PREFIX = r"^\s*(?:@\[[^\]\n]*\]\s*)*(?:(?:private|protected|public)\s+)?"
CLAIM = re.compile(PREFIX + r"theorem\s+([^\s(:{]+)")
FUNCTION = re.compile(PREFIX + r"(?:def|abbrev)\s+(\S+)")
ALLOWED = {"propext", "Classical.choice", "Quot.sound"}


def path(module):
    return Path(module.replace(".", "/") + ".lean")


def closure(entries, by_name):
    # Only definition bodies. Kernel terms still contain erased arguments.
    stack, seen = list(entries), set()
    while stack:
        name = stack.pop()
        if name not in seen:
            seen.add(name)
            stack.extend(by_name[name].uses)
    return seen


def inspect(modules, entries, declarations):
    actual = {Path("Vnpm.lean")} | {p.relative_to(ROOT) for p in (ROOT / "Vnpm").rglob("*.lean")}
    expected = {path(m) for m in modules}
    if actual != expected:
        raise AssertionError(("Vnpm imports", sorted(actual - expected), sorted(expected - actual)))
    sources = {m: (ROOT / path(m)).read_text().splitlines() for m in modules}
    declared = {(m, i) for m, lines in sources.items()
                for i, line in enumerate(lines, 1) if CLAIM.match(line)}
    by_name = {d.name: d for d in declarations}
    if len(by_name) != len(declarations):
        raise AssertionError("ambiguous kernel name")
    if set(entries) != {f"Driver{d}.main" for d in DRIVERS} or not all(entries.values()):
        raise AssertionError(entries)
    via = {key: closure(names, by_name) for key, names in entries.items()}
    live = set.union(*via.values())
    special, generated, claims, functions = [], [], {}, set()
    for d in declarations:
        if d.kind == "axiom" or not ALLOWED.issuperset(d.axioms):
            raise AssertionError((d.name, d.kind, d.axioms))
        # Lean emits private recursive implementations and constructor tags.
        # These have no source declaration and cannot be used as new proofs.
        if d.unsafe and (d.line or not d.user.endswith(".ctorIdx._impl")):
            raise AssertionError(("unexpected unsafe declaration", d.name))
        if d.partial and (d.line or not d.user.endswith("._unsafe_rec")):
            raise AssertionError(("unexpected partial declaration", d.name))
        if d.kind == "extern":
            if not d.module.startswith("Vnpm.Runtime.") or not d.line:
                raise AssertionError(("unexpected external", d.name))
            special.append(d)
        if not d.line:
            continue
        line = sources[d.module][d.line-1]
        if d.kind == "theorem" and (match := CLAIM.match(line)):
            key = (d.module, d.line)
            if key in claims or not d.user.endswith("." + match[1]):
                raise AssertionError(("theorem location", key, d.user))
            claims[key] = d
        elif d.kind == "theorem":
            # Check the other direction too. A located kernel theorem
            # must not silently disappear when the source syntax changes.
            derived = line.lstrip().startswith("deriving ") and d.user.rsplit(".", 1)[-1].startswith("inst")
            if not (d.projection or derived):
                raise AssertionError(("unclassified theorem", d.user, d.module, d.line, line))
            generated.append(d)
        if d.kind == "definition" and not d.module.startswith("Vnpm.Proofs.") and FUNCTION.match(line):
            functions.add(d.name)
    if not claims or claims.keys() != declared:
        raise AssertionError(("theorem inventory", sorted(declared - claims.keys())))
    for mod in modules:
        if mod.startswith("Vnpm.Proofs.") and not any(m == mod for m, _ in claims):
            raise AssertionError(("no named theorem in proof module", mod))

    rows, referenced = [], set()
    for (module, line), d in sorted(claims.items()):
        mentioned = functions.intersection(d.types)
        found = live.intersection(mentioned)
        referenced.update(found)
        rows.append(dict(name=d.user, source=str(path(module)), line=line,
                         private=d.name != d.user, axioms=sorted(d.axioms),
                         drivers=sorted(k for k, v in via.items() if v.intersection(mentioned)),
                         direct=sorted(found), other=sorted(mentioned - live),
                         statement=sorted(d.types)))
    def location(d):
        return dict(name=d.name, source=str(path(d.module)), line=d.line)
    return dict(
        counts=dict(modules=len(modules), kernel=len(declarations), claims=len(rows),
                    private=sum(r["private"] for r in rows), direct=sum(bool(r["direct"]) for r in rows),
                    functions=len(functions), reachable=len(live & functions), mentioned=len(referenced),
                    extern=len(special), unsafe=sum(d.unsafe for d in declarations),
                    partial=sum(d.partial for d in declarations)),
        entrypoints=entries, extern=[location(d) for d in sorted(special)],
        unreferenced=[location(by_name[n]) for n in sorted((live & functions) - referenced)],
        outside=[location(by_name[n]) for n in sorted(functions - live)],
        generated_theorems=[dict(**location(d), kind="projection" if d.projection else "deriving")
                            for d in sorted(generated)],
        theorems=rows,
    )


def main():
    report = inspect(*inventory())
    (DEST / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(f"Proof inventory: {report['counts']}. Report in {DEST / 'report.json'}.")


if __name__ == "__main__":
    main()
