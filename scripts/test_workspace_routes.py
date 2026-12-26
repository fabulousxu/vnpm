"""Check workspace route accounting without running npm or real lifecycle scripts."""

from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import api_arb_tap
import api_tap
import check_workspace_routes as routes


def tap(*files):
    result = ["TAP version 13"]
    for number, path in enumerate(files, 1):
        result += [f"# Subtest: {path}", "    ok 1 - platform # SKIP", "    1..1",
                   f"ok {number} - {path} # time=1.4ms"]
    return ("\n".join([*result, f"1..{len(files)}"]) + "\n").encode()


def load(workspace, test, request, adapter):
    return {"test": test, "request": request, "adapter": str(workspace / routes.STAGING / adapter)}


class PinnedInputs(unittest.TestCase):
    def test_catalog_and_documents(self):
        self.assertEqual(routes.inventory(), routes.DEST.read_text())
        paths = [p for files in routes.pinned().values() for p in files]
        self.assertEqual(len(routes.pinned()), 12)
        self.assertEqual(sum(p.startswith("test/") for p in paths), 101)
        self.assertEqual(sum(p.startswith("tap-snapshots/") for p in paths), 35)
        self.assertEqual(sum(map(len, api_arb_tap.IMPORTS.values())), 248)
        self.assertEqual(sum(map(len, api_tap.SUITES.values())), 343)

    def test_missing_input_or_load(self):
        name = "libnpmfund"
        table = routes.library_routes(name, api_tap.SUITES[name])
        files = routes.pinned()[name]
        for changed, loads in [
            ({"test/other.js": "x"}, table),
            ({**files, "tap-snapshots/test/other.js.test.cjs": "y"}, table),
            (files, {"test/index.js": []}),
            (files, {"test/index.js": [("../lib/index.js", "missing.js")]}),
        ]:
            with self.subTest(files=changed, loads=loads), self.assertRaises(AssertionError):
                routes.check_plan(name, changed, loads)

    def test_default_differential_drivers(self):
        program = '''def main():
    subprocess.run([sys.executable, ROOT / "scripts/api_tap.py", "a", "b"], check=True)
    subprocess.run([sys.executable, ROOT / "scripts/api_arb_tap.py"], check=True)
'''
        routes.check_drivers(program, ["a", "b"])
        for old, new in [(', "b"', ''), ('"b"', '"a"'), ('api_arb_tap', 'other'), ('True', 'False')]:
            modified = program.replace(old, new)
            with self.subTest(program=modified), self.assertRaises(AssertionError):
                routes.check_drivers(modified, ["a", "b"])


class LiveRecords(unittest.TestCase):
    def test_file_identity(self):
        paths = ["test/index.js", "test/vnpm-bridge.js"]
        report = tap(*paths)
        routes.check_tap(report, paths)
        for old, new in [
            (b"test/index.js", b"test/other.js"),
            (b"test/index.js", b"test/vnpm-bridge.js"),
            (b"# Subtest: test/index.js", b"# Subtest: test/else.js"),
            (b"ok 1 - test/", b"not ok 1 - test/"),
            (b"ok 2 - test/", b"ok 1 - test/"),
            (b" # time=1.4ms", b" # SKIP"),
            (b"1..2", b"1..1"),
        ]:
            with self.subTest(old=old, new=new), self.assertRaises(AssertionError):
                routes.check_tap(report.replace(old, new), paths)

    def test_library_import_order_and_target(self):
        workspace = Path("/temporary/workspaces/libnpmdiff")
        test = "test/tarball.js"
        table = routes.library_routes("libnpmdiff", [(test, "../lib/tarball.js")])
        source = load(workspace, test, "pacote", "diff-fetch.cjs")
        adapter = load(workspace, test, "../lib/tarball.js", "libnpmdiff/lib/tarball.js")
        got = routes.observed_routes(workspace, tap(test), [source, adapter], table, [])
        self.assertEqual(got, table)
        for bad in [[adapter], [adapter, source], [source, adapter, adapter],
                    [source, {**adapter, "request": "other"}],
                    [source, {**adapter, "test": "test/other.js"}],
                    [source, {**adapter, "adapter": source["adapter"]}]]:
            with self.subTest(calls=bad), self.assertRaises(AssertionError):
                routes.observed_routes(workspace, tap(test), bad, table, [])
        outside = {**adapter, "adapter": str(workspace / "lib/tarball.js")}
        with self.assertRaises(ValueError):
            routes.observed_routes(workspace, tap(test), [source, outside], table, [])

    def test_arborist_mirror_and_fixture(self):
        workspace = Path("/temporary/workspaces/arborist")
        mirrored = "vnpm-adapter/workspaces/arborist/test/node.js"
        ordinary = "test/arborist/index.js"
        report = tap(mirrored, workspace / ordinary, "test/vnpm-example.js")
        table = routes.arborist_routes({"node": ["node", "node"], "arborist/index": ["index"]})
        node = load(workspace, mirrored, "../lib/node.js", "arborist/lib/node.js")
        index = load(workspace, ordinary, "../lib/index.js", "arborist/lib/index.js")
        registry = load(workspace, routes.REGISTRY, "@npmcli/arborist", "arborist/lib/index.js")
        calls = [node, index, registry, node]
        params = (table, ["test/vnpm-example.js"], {"test/node.js"}, 1)
        got = routes.observed_routes(workspace, report, calls, *params)
        self.assertEqual(got, table)
        self.assertNotIn(routes.REGISTRY, got)
        for bad in (calls[:-1], [node, node, index], [node, index, registry, {**node, "test": ordinary}]):
            with self.subTest(calls=bad), self.assertRaises(AssertionError):
                routes.observed_routes(workspace, report, bad, *params)

    def test_report_scoped_to_one_run(self):
        name = "libnpmfund"
        test = "test/index.js"
        table = routes.library_routes(name, api_tap.SUITES[name])
        before = routes.pinned()[name]
        with tempfile.TemporaryDirectory() as tmp, patch.object(routes, "ROOT", Path(tmp)):
            workspace = Path(tmp) / "workspaces" / name
            target = workspace / "lib/index.js"
            target.parent.mkdir(parents=True)
            target.write_bytes(b"")
            calls = [load(workspace, test, "../lib/index.js", "libnpmfund/lib/index.js")]
            params = (workspace, tap(test), calls, table, [])
            with self.assertRaises(AssertionError):
                routes.record_routes(*params, {test: "changed"})
            self.assertFalse((Path(tmp) / ".lake").exists())
            with redirect_stdout(StringIO()):
                routes.record_routes(*params, before)
                routes.record_routes(*params, before)
            reports = list((Path(tmp) / ".lake/build/differential").glob("routes-*.json"))
            self.assertEqual(len(reports), 2)
            for report in reports:
                self.assertNotIn(tmp, report.read_text())
                data = json.loads(report.read_text())
                self.assertEqual(data["inputs"], before)
                self.assertEqual(data["loads"][test], [["../lib/index.js", "libnpmfund/lib/index.js"]])


if __name__ == "__main__":
    unittest.main()
