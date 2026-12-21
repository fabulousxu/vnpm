"""Type-check every native entry against the pinned Lean compiler's declarations."""
from collections import defaultdict
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
IR = ROOT / ".lake/build/ir"
FOREIGN = re.compile(r'@\[extern "(vnpm_\w+)"\]')
EXPORTED = re.compile(r"^LEAN_EXPORT\s+lean_obj_res\s+(vnpm_\w+)\s*\(", re.MULTILINE)


def signatures():
    found = {}
    for file in sorted((ROOT / "Vnpm").rglob("*.lean")):
        names = FOREIGN.findall(file.read_text())
        if not names:
            continue
        generated = (IR / file.relative_to(ROOT).with_suffix(".c")).read_text()
        for name in names:
            proto, = re.findall(rf"^lean_object\* {name}\(([^)]*)\);$", generated, re.MULTILINE)
            if name in found:
                raise AssertionError(f"duplicate extern declaration {name}")
            # A C11 empty parameter list makes no argument-count assertion.
            found[name] = f"lean_object* {name}({proto or 'void'});"
    if not found:
        raise AssertionError("no Lean native prototypes")
    return found


def check_native():
    declarations = signatures()
    sources = defaultdict(list)
    for file in sorted((ROOT / "native").glob("*.c")):
        for name in EXPORTED.findall(file.read_text()):
            sources[name].append(file)
    if sources.keys() != declarations.keys():
        raise AssertionError(("native and Lean exports differ", sources.keys() ^ declarations.keys()))
    groups = defaultdict(list)
    for name, prototype in declarations.items():
        file, = sources[name]
        groups[file].append(prototype)
    lean = Path(subprocess.check_output(["lean", "--print-prefix"], cwd=ROOT, text=True).strip())
    for file, protos in groups.items():
        unit = f'#include "{file.relative_to(ROOT)}"\n' + "\n".join(protos) + "\n"
        subprocess.run(["/usr/bin/cc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                        "-Wstrict-prototypes", "-isystem", lean / "include", "-fsyntax-only",
                        "-x", "c", "-"], cwd=ROOT, input=unit, text=True, check=True)
    print(f"Native ABI: {len(declarations)} declarations in {len(groups)} C files verified.")


if __name__ == "__main__":
    subprocess.run(["lake", "build", "Vnpm"], cwd=ROOT, check=True)
    check_native()
