"""Measure package manifest edits with overlapping dependencies and Unicode keys."""

import json

from benchmark import main, measure_tasks
from check_pkg_scale import verify_manifest, workloads


def keep_manifest(dest, result):
    kind, mode, data = result[3]["project/package.json"]
    if kind != "file":
        raise AssertionError((dest, kind))
    (dest / "package.json").write_bytes(data)
    (dest / "mode.json").write_text(json.dumps(mode) + "\n")


def measure(base, raw, samples, previous=None):
    cases = workloads()
    tasks = [(name, False) for name in cases]
    measure_tasks(base, raw, samples, previous, cases, tasks,
                  compare=verify_manifest, capture=keep_manifest)


if __name__ == "__main__":
    main(measure, __doc__)
