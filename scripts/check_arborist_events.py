"""Check the idealTree timer protocol at the CLI, including repeated constructors."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import tempfile

from check_arborist_ideal import SIMPLE, EXTRA, INSTALLED, DECLARED, MEMBERS, PINNED, inputs, workspace
from check_cli import Case, worker_count
from reference import BIN
from tree_doctor import Measured, compare, pair


class Operations(Measured):
    """The solver may construct a second Arborist to scan the actual tree.

    Count calls afresh in each stream. The ith occurrence on stderr and
    the ith occurrence in the log file must agree to the nanosecond.
    """

    def stream(self, data):
        self.occurrences = {}
        return super().stream(data)

    def check(self, label, value, scale):
        count = self.occurrences.get(label, 0)
        self.occurrences[label] = count + 1
        if count:
            label = label + b"\0" + str(count + 1).encode()
        super().check(label, value, scale)

    def validate(self):
        super().validate()
        ideal = self.times.get(b"idealTree", self.result.wall)
        script = self.times.get(b"bin:ideal:script", self.result.wall)
        stages = [b"idealTree:" + name for name in (b"init", b"inflate", b"userRequests",
                                                     b"buildDeps", b"fixDepFlags")]
        total = sum(self.times.get(name, 0) for name in stages)
        if not total <= ideal <= script:
            raise AssertionError(("ideal phases", self.times))
        if self.times.get(b"arborist:ctor\0002", 0) > self.times.get(stages[0], self.result.wall):
            raise AssertionError(("nested constructor", self.times))
        steps = [ns for key, ns in self.times.items() if key.startswith(b"idealTree:")
                 and key not in stages and not key.startswith(b"idealTree:inflate:")]
        if sum(steps) > self.times.get(b"idealTree:buildDeps", self.result.wall):
            raise AssertionError(("step durations", self.times))


def cases():
    for files, flags in inputs():
        for mode in ("--quiet --timing=always", "--loglevel=info --timing"):
            yield Case(f"ideal --offline {flags} {mode}", files=files, env={"UV_THREADPOOL_SIZE": "1"})
    for files in (SIMPLE, EXTRA, INSTALLED, DECLARED, MEMBERS, PINNED):
        for flag in ("--workspaces=z", "--workspaces=z --include-workspace-root"):
            yield Case(f"ideal {flag} --offline --loglevel=info --timing", files=files,
                       env={"UV_THREADPOOL_SIZE": "1"})
        for mode in ("--colors --loglevel=info --timing", "--colors --quiet --timing=always",
                     "--loglevel=verbose --timing", "--loglevel=error --timing=always",
                     "--loglevel=silent --timing=always", "--no-timing --loglevel=info"):
            yield Case(f"ideal --offline {mode}", files=files, env={"UV_THREADPOOL_SIZE": "1"})


def collect(npm, root, tests):
    def check(item):
        i, case = item
        js, lean = pair(npm, case, root / str(i))
        a, b = Operations(js).normalize(), Operations(lean).normalize()
        return i, case, compare(a, b), a, b

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return list(pool.map(check, enumerate(tests)))


def check_events(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="events-", dir=dest))
    direct, mixed = [], []
    for case in cases():
        external = "--include-workspace-root --add=../p" in case.args
        (mixed if external else direct).append(case)
    for i, case, issues, js, lean in collect(npm, root, direct):
        if issues or js[0] or lean[0]:
            raise AssertionError((i, case, issues, js[0], lean[0], root))
    for i, case in enumerate(mixed):
        workspace(npm, case, root / f"external-{i}", Operations)
    print(f"Arborist ideal operations: {len(direct)} CLI matches and {len(mixed)} independent "
          f"workspace traces. Repeated timers and nested durations checked. Raw logs at {root}.")
