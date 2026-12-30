"""Checks for the optional strict installation comparison. No package is run."""

from collections import Counter
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch

from compare_smoke_tree import differences, dispatch, inventory, report_directory, verified_index
from mock_registry import Reply
from reference import check_temp_root


def example():
    lock = stat.S_IFREG | 0o644, "lock"
    return {"exit": 0, "stdout": b"{}", "stderr": b"",
            "inventory": {"package-lock.json": lock, "node_modules/.package-lock.json": lock},
            "requests": [("GET", "/a", {}, ""), ("GET", "/b", {}, "")], "paths": Counter({"/a": 1, "/b": 1}),
            "cache": {"index": (stat.S_IFREG, "raw")}, "verified-index": {"index": (0o644, "checked")}}


class StrictComparison(unittest.TestCase):
    def directory(self):
        temp = tempfile.TemporaryDirectory(dir=check_temp_root())
        self.addCleanup(temp.cleanup)
        return Path(temp.name)

    def test_observations(self):
        self.assertEqual(differences(example(), example()), {})
        self.assertEqual(differences(example(), example() | {"exit": -9}), {"exit": [0, -9]})
        failed = example() | {"exit": 1}
        self.assertEqual(differences(failed, failed), {"exit": [1, 1]})
        with self.assertRaises(ValueError):
            differences(example(), {})

    def test_output_bytes(self):
        first = example() | {"stderr": b"a\nb\n"}
        second = example() | {"stderr": b"b\na\n", "stdout": b"{}\n"}
        self.assertEqual(differences(first, second),
                         {"stderr": {"first": 0, "npmLength": 4, "vnpmLength": 4},
                          "stdout": {"first": 2, "npmLength": 2, "vnpmLength": 3}})

    def test_raw_traffic(self):
        original, reversed_order = example(), example()
        reversed_order["requests"].reverse()
        self.assertEqual(differences(original, reversed_order),
                         {"requests": {"first": 0, "npmLength": 2, "vnpmLength": 2}})
        reversed_order["requests"].insert(0, original["requests"][0])
        reversed_order["paths"]["/a"] += 1
        self.assertEqual(differences(original, reversed_order),
                         {"requests": {"first": 2, "npmLength": 2, "vnpmLength": 3}, "paths": ["/a"]})

    def test_raw_cache(self):
        first, second = example(), example()
        second["cache"]["index"] = (stat.S_IFREG, "other")
        self.assertEqual(differences(first, second), {"cache": ["index"]})
        second["verified-index"]["extra"] = (0o644, "new")
        self.assertEqual(differences(first, second), {"cache": ["index"], "verified-index": ["extra"]})

    def test_invalid_index_keeps_raw_input(self):
        root = self.directory()
        path = root / "_cacache/index-v5/00/00/a"
        path.parent.mkdir(parents=True)
        path.write_bytes(b"\ninvalid\t{}")
        log = self.directory()
        with self.assertRaises(AssertionError):
            verified_index(root, inventory(root), log, 1, 2)
        self.assertEqual((log / "index/a").read_bytes(), path.read_bytes())

    def test_both_locks_required(self):
        copies = example(), example()
        for result in copies:
            result["inventory"]["node_modules/.package-lock.json"] = (stat.S_IFLNK, "target")
        self.assertEqual(differences(*copies), {"missing-locks": [
            ["npm", "node_modules/.package-lock.json"], ["vnpm", "node_modules/.package-lock.json"]]})

    def test_file_tree(self):
        base = self.directory()
        package = base / "file"
        package.write_bytes(b"one")
        package.chmod(0o644)
        (base / "empty").mkdir()
        link = base / "dangling"
        link.symlink_to("missing")
        before = inventory(base)
        self.assertEqual(set(before), {"file", "empty", "dangling"})
        self.assertEqual(before["dangling"][1], "missing")
        self.assertTrue(stat.S_ISDIR(before["empty"][0]))
        self.assertIsNone(before["empty"][1])
        package.chmod(0o755)
        self.assertNotEqual(before["file"][0], inventory(base)["file"][0])
        package.write_bytes(b"two")
        self.assertNotEqual(before["file"][1], inventory(base)["file"][1])

    def test_report_directory(self):
        base = self.directory()
        snapshot = base / "snapshot"
        source = base / "source"
        for path in (source, snapshot):
            path.mkdir()
        (base / "link").symlink_to(source)
        with patch("compare_smoke_tree.SOURCE", source):
            for path in (source / "new", base / "link/new", snapshot / "new", Path("relative")):
                with self.assertRaises(ValueError):
                    report_directory(path, snapshot)
            out = base / "report"
            report_directory(out, snapshot)
            self.assertEqual(out.stat().st_mode & 0o777, 0o700)
            with self.assertRaises(FileExistsError):
                report_directory(out, snapshot)

    def test_dispatch(self):
        class Fixture:
            def reply(self, path):
                return Reply(path.encode())

        serve = dispatch(Fixture())
        url = "http://127.0.0.1:3111/"
        valid = {"host": "127.0.0.1:3111"}
        self.assertEqual(serve(url, "GET", "/a", valid, b"").body, b"/a")
        for method, headers, body in [("POST", valid, b""), ("GET", valid, b"x"),
                                       ("GET", {"host": "another.invalid"}, b""),
                                       ("GET", valid | {"authorization": "fixture"}, b""),
                                       ("GET", valid | {"npm-otp": "fixture"}, b"")]:
            with self.assertRaises(ValueError):
                serve(url, method, "/a", headers, body)


if __name__ == "__main__":
    unittest.main()
