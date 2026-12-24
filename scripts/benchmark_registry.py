"""Run the pinned large-install companion with process time and RSS measurements."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
from statistics import median
import subprocess
import tempfile

from check_nested_registry import catalog, run
from package_release import isolate
from reference import BIN, ROOT, REVISION, export_reference


class Measurement:
    def __init__(self, driver, previous, index):
        self.driver = driver
        self.previous = previous
        self.index = index
        self.labels = []

    def order(self, programs):
        # Rotate first place and reverse direction after each rotation.
        if self.previous is not None:
            programs = [*programs, ("previous", [self.previous])]
        start = self.index % len(programs)
        programs = programs[start:] + programs[:start]
        if len(programs) > 2 and self.index // len(programs) % 2:
            programs = [programs[0], *reversed(programs[1:])]
        self.labels = [label for label, _ in programs]
        return programs

    def wrap(self, command, log):
        # measure.c uses execv and needs the absolute executable name.
        return [self.driver, log / "usage.json", shutil.which(str(command[0])), *command[1:]]


def measure(base, raw, samples, previous=None):
    driver = base / "measure"
    subprocess.run(["/usr/bin/cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-O2",
                    ROOT / "scripts/measure.c", "-o", driver], check=True, cwd=base)
    npm = base / "npm"
    export_reference(npm)
    binary = npm / "bin/vnpm"
    shutil.copy2(BIN / "vnpm", binary)
    files = {"node": Path(shutil.which("node")), "vnpm": binary}
    if previous is not None:
        files["previous"] = npm / "bin/previous"
        shutil.copy2(previous, files["previous"])
    meta = {"upstream": REVISION, "node": subprocess.check_output(["node", "-v"], env={"PATH": os.environ["PATH"]})
            .decode().strip(), "kernel": platform.release(), "machine": platform.machine(),
            "samples": samples, "cpus": sorted(os.sched_getaffinity(0))[:2],
            "sha256": {k: hashlib.sha256(v.read_bytes()).hexdigest() for k, v in files.items()}}
    (raw / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(json.dumps(meta), flush=True)
    data = catalog()
    for locked in (True, False):
        task = "locked" if locked else "unlocked"
        observations = {}
        for i in range(-1, samples):
            measurement = Measurement(driver, files.get("previous"), i)
            dest = raw / f"{task}-{i}"
            count = run(npm, binary, dest, data, locked, False, measurement=measurement)
            if count != (1264 if locked else 2337):
                raise AssertionError((task, i, count))
            for pos, name in enumerate(measurement.labels):
                usage = json.loads((dest / name / "usage.json").read_text())
                if usage["status"] != 0 or usage["ns"] <= 0 or usage["rssKiB"] <= 0:
                    raise AssertionError((task, i, name, usage))
                row = {"task": task, "index": i, "position": pos, "impl": name, "requests": count, **usage}
                with (raw / "results.jsonl").open("a") as log:
                    log.write(json.dumps(row) + "\n")
                if i >= 0:
                    observations.setdefault(name, []).append(row)
            print(f"{task} {i} {measurement.labels} {count} requests matched", flush=True)
        for name, rows in observations.items():
            times = [row["ns"] / 1e6 for row in rows]
            rss = [row["rssKiB"] / 1024 for row in rows]
            cpu = [(row["userUs"] + row["systemUs"]) / 1000 for row in rows]
            print(f"{task} {name} n={len(rows)} elapsed(ms) median={median(times):.2f} "
                  f"min={min(times):.2f} max={max(times):.2f} cpu(ms) median={median(cpu):.2f} "
                  f"rss(MiB) median={median(rss):.2f} max={max(rss):.2f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--samples", type=int, default=9)
    parser.add_argument("--previous", type=Path, help="trusted locally built vnpm executable for a three-way run")
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("samples must be positive")
    isolate()
    subprocess.run(["lake", "build", "vnpm"], cwd=ROOT, check=True)
    parent = BIN.parent / "benchmark"
    if parent.resolve() != ROOT / ".lake/build/benchmark":
        raise ValueError(f"unexpected build directory {parent}")
    parent.mkdir(exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="registry-", dir=parent))
    print(f"Raw measurements: {raw}", flush=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-perf-") as tmp:
        measure(Path(tmp), raw, args.samples, args.previous)


if __name__ == "__main__":
    main()
