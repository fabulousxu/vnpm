"""Large pkg set writes. Compare both processes and independently check the saved map."""

from concurrent.futures import ThreadPoolExecutor
import json

from check_cli import Case, worker_count
from check_pkg import project
from offline_pair import pair


def manifest(kind, count):
    # Reverse the input order so the save has observable work to do.
    names = [f"package-{i:06d}" for i in reversed(range(count))]
    if kind in ("unicode", "mixed"):
        names[0] = "é"
        names[1] = "e\u0301"
    data = {"name": "app", "version": "1.0.0", "dependencies": dict.fromkeys(names, "^1")}
    if kind in ("optional", "mixed"):
        data["optionalDependencies"] = dict.fromkeys(names[::2], "^2")
    if kind in ("peer", "mixed"):
        data["peerDependencies"] = dict.fromkeys(names, "^3")
    return Case(["pkg", "set", "description=updated", "--offline"], files=project(data))


def workloads():
    sizes = {"ascii": (128, 8192), "unicode": (128, 2048, 8192, 16384),
             "optional": (128, 8192), "peer": (128, 1024, 4096), "mixed": (128, 2048, 4096)}
    return {f"{kind}-{n}": manifest(kind, n) for kind, counts in sizes.items() for n in counts}


def verify_manifest(label, npm, vnpm):
    if npm != vnpm or npm[:3] != (0, b"", b""):
        raise AssertionError((label, npm[:3], vnpm[:3],
                              [k for k in npm[3].keys() | vnpm[3].keys() if npm[3].get(k) != vnpm[3].get(k)]))
    kind, size = label.split("-")
    n = int(size)
    obj = json.loads(npm[3]["project/package.json"][2])
    if obj["description"] != "updated" or (obj["name"], obj["version"]) != ("app", "1.0.0"):
        raise AssertionError((label, "manifest edit lost"))
    # Stable order for equivalent spellings, ASCII keys in ascending
    # order. Restored optional/peer overlaps are appended in input order.
    names = [f"package-{i:06d}" for i in range(n)]
    if kind in ("unicode", "mixed"):
        names = ["é", "e\u0301", *names[:-2]]
    orig = json.loads(manifest(kind, n).files["project/package.json"])
    absent = set(orig.get("optionalDependencies", {}))
    retained = [k for k in names if k not in absent]
    peers = orig.get("peerDependencies", {})
    expected = {
        "dependencies": [(k, "^3" if k in peers else "^1") for k in retained]
                        + [(k, "^3") for k in peers if k in absent],
        "optionalDependencies": [(k, "^2") for k in names if k in absent],
        "peerDependencies": [(k, "^3") for k in names if k in peers],
    }
    for field, values in expected.items():
        if bool(values) != (field in obj) or list(obj.get(field, {}).items()) != values:
            raise AssertionError((label, field, "saved membership, order or version"))


def check_pkg_scale(npm, binary, isolated_env):
    def one(row):
        i, (label, case) = row
        verify_manifest(label, *pair(npm, binary, isolated_env, case, i))

    jobs = workloads()
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(one, enumerate(jobs.items())))
    print(f"Package edit scale: {len(jobs)} CLI writes and ordered manifests match.")


def overlap_cases():
    from itertools import product
    # The original peer order controls any keys re-created after the
    # optional pruning step. Array indices still enumerate numerically.
    for keys in (["m", "r", "t", "k"], ["é", "e\u0301", "x", "𐐀"],
                 ["10", "2", "01", "test"], ["@s/q", "@s/a", "@s/b", "@s/o"]):
        for names in (keys, keys[::-1]):
            for optional, peers in product((names, names[:1], names[::2], []),
                                           (names, names[1:], names[:2])):
                doc = {"name": "app", "dependencies": dict.fromkeys(names, "^1"),
                       "optionalDependencies": dict.fromkeys(optional, "^2"),
                       "peerDependencies": {s: f"3.{i}.0" for i, s in enumerate(reversed(peers))}}
                for args in (["set", "description=updated"], ["delete", "version"],
                             ["set", "--json", "dependencies=" + json.dumps(dict.fromkeys(names[:2], "*"))]):
                    yield Case(["pkg", *args, "--offline"], files=project(doc))
