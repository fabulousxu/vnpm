"""Run all registered groups of differential.py in separate offline processes."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from queue import SimpleQueue

from reference import BIN, ROOT


def jobs_option():
    parser = argparse.ArgumentParser(description="Run the full offline npm/vnpm comparison.")
    parser.add_argument("--jobs", type=int, default=1,
                        help="run independent groups in private loopback namespaces (default: serial)")
    jobs = parser.parse_args().jobs
    if jobs < 1:
        parser.error("--jobs must be positive")
    return jobs


class Groups:
    """Source order is the original serial order. Workers start from fresh trees."""

    def __init__(self):
        self.tasks = {}
        self.launchers = set()

    def group(self, fn):
        name = fn.__name__
        if name in self.tasks or not name.isidentifier():
            raise ValueError(f"Invalid or duplicate differential group: {name}")
        self.tasks[name] = fn
        return fn

    def cli(self, fn):
        self.group(fn)
        self.launchers.add(fn.__name__)
        return fn

    def serial(self):
        for task in self.tasks.values():
            task()

    def isolated(self, name, npm):
        # Later CLI groups assume the earlier launcher checks have copied
        # both binaries into the reference's bin/ at this point.
        if name in self.launchers:
            for tool in ("vnpm", "vnpx"):
                shutil.copy2(BIN / tool, npm / "bin" / tool)
        self.tasks[name]()


def prepare_runtimes(npm):
    # Avoid racing independent first installations. The ordinary runtime
    # checks in each original group still execute and verify their digests.
    import api_runtime
    import arb_runtime
    import child_runtime
    import config_runtime
    import exec_runtime
    import sigstore_runtime

    for library in (api_runtime, arb_runtime, child_runtime, config_runtime, exec_runtime, sigstore_runtime):
        library.install(npm, BIN.parent)


def run_group(name, directory):
    path = directory / f"{name}.log"
    started = time.monotonic()
    print(f"Starting {name}. Raw output in {path}", flush=True)
    with path.open("xb") as log:
        result = subprocess.run([
            "bash", ROOT / "scripts/loopback.sh", sys.executable, "-u", Path(__file__).resolve(), name,
        ], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(f"{name} exited {result.returncode}. See {path}")
    # An early SystemExit(0) in a check must not count as group completion.
    marker = f"Completed group {name}\n".encode()
    with path.open("rb") as log:
        log.seek(max(0, path.stat().st_size - len(marker)))
        if log.read() != marker:
            raise RuntimeError(f"No completion record for {name}. See {path}")
    print(f"Passed {name} in {time.monotonic() - started:.1f}s.", flush=True)


def cpu_sets(available, jobs):
    cpus = sorted(available)
    if not cpus or jobs < 1:
        raise ValueError("CPU allocation needs at least one CPU and one job")
    count = min(len(cpus), jobs)
    return [cpus[i::count] for i in range(count)]


def run_all(tasks, jobs, directory):
    if not tasks or jobs < 1:
        raise ValueError("Expected a nonempty plan and a positive worker count")
    failures = []
    completed = set()
    # On Linux, affinity is per thread and inherited across exec. Allocate
    # the existing cores once, so nested fixture pools count only their share.
    allocations = cpu_sets(os.sched_getaffinity(0), min(jobs, len(tasks)))
    slots = SimpleQueue()
    for cpus in allocations:
        slots.put(cpus)

    def assign():
        os.sched_setaffinity(0, slots.get_nowait())

    with ThreadPoolExecutor(max_workers=len(allocations), initializer=assign) as pool:
        futures = {pool.submit(run_group, name, directory): name for name in tasks}
        for future in as_completed(futures):
            name = futures[future]
            try:
                future.result()
            except Exception as error:
                failures.append((name, error))
                print(f"Failed {name}: {error}", file=sys.stderr, flush=True)
            else:
                completed.add(name)
    if failures:
        raise RuntimeError(f"{len(failures)} differential group(s) failed: {failures}")
    if completed != set(tasks):
        raise AssertionError(("incomplete comparison", set(tasks) - completed))
    print(f"All {len(completed)} groups passed. Raw reports in {directory}", flush=True)


def parallel(groups, jobs, npm):
    prepare_runtimes(npm)
    parent = ROOT / ".lake/build/differential"
    if parent.resolve() != parent:
        raise ValueError(f"Refusing a linked log path: {parent}")
    parent.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix="groups-", dir=parent))
    run_all(groups.tasks, jobs, directory)


if __name__ == "__main__":
    # Internal subprocess entry. The public differential.py CLI always runs
    # every group, both release checks and the proof and build steps.
    from differential import main

    group, = sys.argv[1:]
    main(_group=group)
    print(f"Completed group {group}", flush=True)
