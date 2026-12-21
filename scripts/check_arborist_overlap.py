"""Record real overlapping time spans separately from direct JS/Lean pairs."""

from dataclasses import replace
import json
from pathlib import Path
import shlex
import tempfile

from check_arborist_fix import Repair, samples, timed_repair
from check_arborist_labels import samples as labels
from check_arborist_log import LOG
from mock_registry import Registry
from reference import BIN, ROOT
from tree_doctor import run

SCRIPT = "bin:audit:script"
EXPECTED = [
    ("start", SCRIPT), ("start", "audit"), ("start", "reify"),
    ("end", "audit"), ("end", "reify"), ("end", SCRIPT),
]


def observe(npm, dest, sample, eager):
    case, route = sample[:2]
    if not timed_repair(case):
        raise AssertionError(case.args)
    with Registry(route, accept_order=True) as service, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        args = shlex.split(case.args) + ["--registry=" + service.url, "--fetch-retries=0"]
        files = {k: v.replace("{URL}", service.url) if isinstance(v, str) else v for k, v in case.files.items()}
        cli = ["node", *(["--no-lazy", "--single-threaded"] if eager else []), "--no-global-search-paths", "--require",
               ROOT / "scripts/js/audit-clock.cjs", npm / "workspaces/arborist/bin/index.js"]
        data = run(replace(case, args=args, files=files), Path(td) / "fixture", cli, [service.server.server_port])
        data.archive(dest)
        (dest / "command").write_text(shlex.join([*map(str, cli), *args]))
        (dest / "http").write_text(repr(service.requests))
    clock = Repair(data)
    status, out, _, _ = clock.normalize([LOG] if "--logfile=logs/output.log" in args else [])
    if status or out != b"resolved 2 deps in <time>s\n":
        raise AssertionError((case.args, status, out, dest))
    raw = data.files["project/time-events.json"][2]
    (dest / "time-events.json").write_bytes(raw)
    events = json.loads(raw)
    ticks = [int(n) for _, _, n in events]
    if ([(op, name) for op, name, _ in events] != EXPECTED or ticks != sorted(set(ticks)) or
            ticks[-1] - ticks[0] > data.wall):
        raise AssertionError((case.args, data.wall, events))
    for key in ("audit", "reify", SCRIPT):
        if not 0 < clock.times[key.encode()] <= data.wall:
            raise AssertionError((case.args, clock.times))
    return ticks[3] - ticks[2]


def check_overlap(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="clock-", dir=parent))
    repairs = list(samples())
    inputs = [repairs[i] for i in (18, 93, 156, 198, 6, 24, 94)] + [list(labels())[i] for i in (161, 97)]
    for eager in (False, True):
        spans = [observe(npm, root / f"{int(eager)}-{i}", entry, eager) for i, entry in enumerate(inputs)]
        if len(spans) != 9 or min(spans) <= 0:
            raise AssertionError(spans)
        print(f"Arborist upstream only, eager={eager}, audit/reify overlap in ns {spans}, raw data in {root}.")
