"""Exercise the ledger reader without running either npm implementation."""
import json
from pathlib import Path
import tempfile
import unittest

from root_ledger import (Suite, coverage_paths, digest, follow_up, identity, index_tap, merge,
                         named_distribution, parse_tap, read_evidence, reference_counts, summary)


FILE = "test/lib/sample.js"
TAP = """TAP version 13
# Subtest: test/lib/sample.js
    ok 1 - platform condition # SKIP not on this host
    # Subtest: outer
        # Subtest: duplicate
            ok 1 - first assertion
            1..1
        ok 1 - duplicate # time=0.1ms
        # Subtest: duplicate
            # Subtest
                ok 1 - anonymous assertion
                1..1
            ok 1 # time=1ms
            1..1
        ok 2 - duplicate # time=2ms
        1..2
    ok 2 - outer # time=3ms
    # Subtest: zero
        1..0
    ok 3 - zero # time=4ms
    1..3
ok 1 - test/lib/sample.js # time=6ms
1..1
# time=7ms
All files | 100 | 100 | 100 | 100 |
 npm | 100 | 100 | 100 | 100 |
  index.js | 100 | 100 | 100 | 100 |
 npm/lib | 100 | 100 | 100 | 100 |
  cli.js | 100 | 100 | 100 | 100 |
-----|-----|-----|-----|-----|-----
"""


def index(tap=TAP):
    return index_tap(parse_tap(tap.encode()))


class TapTests(unittest.TestCase):
    def test_preorder_occurrences_and_root_assertions(self):
        nodes = index()
        self.assertEqual(list(nodes), [(FILE, "direct", 1)] + [(FILE, "ids", i) for i in range(1, 5)])
        self.assertIn("# SKIP", nodes[FILE, "direct", 1]["assertion"])
        parent, first, second, last = (nodes[FILE, "ids", i] for i in range(1, 5))
        self.assertEqual(parent["assertions"], [])
        self.assertEqual(first["path"], ["outer", "duplicate"])
        self.assertEqual(second["path"], first["path"])
        self.assertEqual((first["occurrence"], second["occurrence"]), (1, 2))
        self.assertEqual(first["assertions"], ["first assertion"])
        self.assertEqual(second["anonymous_plans"], [1])
        self.assertEqual(second["assertions"], ["anonymous assertion"])
        self.assertEqual(last["plan"], 0)
        self.assertEqual(TAP.splitlines()[last["tap_line"] - 1].strip(), "# Subtest: zero")
        self.assertEqual(reference_counts(nodes), dict(files=1, named=4, anonymous=1, direct=1,
                                                      empty_plans=1, containers=1, results=3, skipped=1))

    def test_full_coverage_scope(self):
        self.assertEqual(coverage_paths(TAP.encode()), ["index.js", "lib/cli.js"])
        for changed in [TAP.replace("cli.js | 100", "cli.js | 99.5"),
                        TAP.replace(" npm |", " bogus |"),
                        TAP.replace(" npm/lib |", " npm/lib | 100 |"),
                        TAP.split("-----")[0]]:
            with self.assertRaises(ValueError):
                coverage_paths(changed.encode())

    def test_malformed_tap(self):
        for old, new in [
                ("TAP version 13", "TAP version 12"),
                ("1..3", "1..4"),
                ("1..2", "1..1"),
                ("1..0", ""),
                ("1..0", "1..0\n        1..0"),
                ("ok 1 - first", "not ok 1 - first"),
                ("ok 1 - first", "ok 2 - first"),
                ("ok 2 - duplicate", "ok 2 - wrong name"),
                ("# Subtest: duplicate", " # Subtest: duplicate"),
                ("# SKIP not on this host", "# SKIP no tests found"),
                ("first assertion", "first assertion # TODO"),
                ("1..2", "Bail out!\n        1..2"),
                ("ok 1 - " + FILE, "ok 1 - test/lib/other.js"),
                ("1..1\n# time", "1..2\n# time"),
                ("| 100 |", "| 99 |")]:
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                index(TAP.replace(old, new, 1))
        with self.assertRaises(ValueError):
            index(TAP[:TAP.index("    ok 2 - outer")])

    def test_duplicate_file(self):
        section = TAP[TAP.index("# Subtest: test/"):TAP.index("\n1..1\n# time")].replace(
            "ok 1 - test/lib/sample.js", "ok 2 - test/lib/sample.js")
        with self.assertRaisesRegex(ValueError, "duplicate TAP test file"):
            index(TAP.replace("\n1..1\n# time", "\n" + section + "\n1..2\n# time"))

    def test_semantic_identity(self):
        def fingerprint(report):
            return digest(identity(parse_tap(report.encode())[FILE], (FILE,)))
        original = fingerprint(TAP)
        self.assertEqual(fingerprint(TAP.replace("3ms", "9.7ms")), original)
        swapped = TAP.replace("first assertion", "placeholder").replace(
            "anonymous assertion", "first assertion").replace("placeholder", "anonymous assertion")
        for changed in [TAP.replace("duplicate", "parameterized 17"),
                        TAP.replace("# Subtest: zero", "# Subtest: zero "),
                        TAP.replace("anonymous assertion", "changed"),
                        TAP.replace("not on this host", "other reason"), swapped]:
            self.assertNotEqual(fingerprint(changed), original)
        self.assertEqual(index(TAP.replace("# Subtest: zero", "# Subtest: zero "))[FILE, "ids", 4]["path"],
                         ["zero "])

    def test_concurrent_completion_is_limited_to_the_four_async_assertions(self):
        path = ("test/lib/commands/deprecate.js", "completion")
        before = Suite("completion", 1, ["b", "c", "a", "d", "e", "f"])
        after = Suite("completion", 1, ["a", "d", "b", "c", "e", "f"])
        self.assertEqual(identity(before, path), identity(after, path))
        self.assertEqual(before.rows, ["b", "c", "a", "d", "e", "f"])
        self.assertNotEqual(identity(before, (FILE, "completion")), identity(after, (FILE, "completion")))
        after.rows[4:] = ["f", "e"]
        self.assertNotEqual(identity(before, path), identity(after, path))
        after.rows[:] = ["b", "b", "a", "d", "e", "f"]
        self.assertNotEqual(identity(before, path), identity(after, path))


class MappingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.root = self.base / "repo"
        self.directory = self.root / "scripts/root_evidence"
        self.directory.mkdir(parents=True)
        self.shard = self.directory / "sample.json"
        self.suite = self.root / "scripts/check_sample.py"
        self.suite.write_text("def good():\n    return True  # bad\n")
        self.group = dict(file=FILE, ids=[1, 2, 3, 4], kind="differential",
                          evidence=["scripts/check_sample.py#good"], note="参数与行为对照")
        self.direct = dict(file=FILE, direct=[1], kind="platform", evidence=[], note="原平台跳过")

    def read(self, *groups):
        self.shard.write_text(json.dumps(groups))
        return read_evidence(self.directory, self.root)

    def test_join_cannot_promote_reference_results(self):
        rows = self.read(dict(self.group, kind="reference", evidence=[]), self.direct)
        self.assertEqual(summary(rows), {"ids": {"reference": 4}, "direct": {"platform": 1}})
        self.assertTrue(all("passed" not in row for row in merge(index(), rows)))
        with self.assertRaisesRegex(ValueError, "platform"):
            merge(index(), self.read(self.group, dict(self.direct, kind="reference")))

    def test_follow_up_is_by_entry_and_category(self):
        rows = self.read(dict(self.group, kind="gap"), self.direct,
                         dict(self.group, kind="gap", file="test/other.js", ids=[1]),
                         dict(self.group, kind="reference", file="test/container.js"))
        self.assertEqual(follow_up(rows), {
            "gap": [{"file": FILE, "entries": 4}, {"file": "test/other.js", "entries": 1}],
            "platform": [{"file": FILE, "entries": 1}],
            "difference": [],
        })

    def test_named_distribution_excludes_file_root_numbers(self):
        rows = merge(index(), self.read(dict(self.group, ids=[1], kind="reference"),
                                        dict(self.group, ids=[2, 3, 4]), self.direct))
        sample = dict(rows[2], file="test/lib/commands/ls.js", group="tree.json[9]", kind="gap")
        result = named_distribution([*rows, sample])
        self.assertEqual(result["A4"], dict(files=1, named=1, groups=1, results=1, kinds={"gap": 1}))
        self.assertEqual(result["B1"], dict(files=1, named=4, groups=2, results=2,
                                            kinds={"differential": 3, "reference": 1}))
        self.assertEqual(result["shards"], {"tree.json": result["A4"], "sample.json": result["B1"]})

    def test_exact_ids_per_file_across_shards(self):
        self.assertEqual(len(merge(index(), self.read(self.group, self.direct))), 5)
        for group in [dict(self.group, ids=[1, 2, 4]), dict(self.group, ids=[1, 2, 3, 4, 5]),
                      dict(self.group, file="test/elsewhere.js"), dict(self.group, ids=[2, 3, 4, 5])]:
            with self.subTest(group=group), self.assertRaisesRegex(ValueError, "incomplete"):
                merge(index(), self.read(group, self.direct))
        (self.directory / "another.json").write_text(json.dumps([self.group]))
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.read(self.group)

    def test_mapping_format(self):
        for change in [dict(ids=[1, 1]), dict(ids=[True]), dict(ids=[0]), dict(ids=[1.5]),
                       dict(ids=[]), dict(direct=[2]), dict(kind="passed"), dict(evidence=[]),
                       dict(note=" "), dict(result="success")]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.read(dict(self.group, **change))
        self.shard.write_text('[{"ids":[1],"ids":[2]}]')
        with self.assertRaisesRegex(ValueError, "duplicate JSON"):
            read_evidence(self.directory, self.root)

    def test_real_local_anchors(self):
        for anchor in ["", "#L1", "#1-2", "#L1-L2", "#good"]:
            self.read(dict(self.group, evidence=["scripts/check_sample.py" + anchor]))
        (self.root / "scripts/upstream.py").write_text("def reference(): pass\n")
        (self.base / "external.py").write_text("def good(): pass\n")
        (self.root / "scripts/check_link.py").symlink_to(self.base / "external.py")
        for link in ["scripts/check_sample.py#bad", "scripts/check_sample.py#goo", "scripts/check_sample.py#",
                     "scripts/check_sample.py#3", "scripts/check_sample.py#L2-L1", "scripts/check_link.py#good",
                     "scripts/check_absent.py", "../external.py", str(self.suite), "scripts/upstream.py#reference"]:
            with self.subTest(link=link), self.assertRaises(ValueError):
                self.read(dict(self.group, evidence=[link]))

    def test_calls_and_definitions_exclude_comments_and_messages(self):
        for path, code in [
            ("Tests/Sample.lean", 'def run := Sample.call "message" -- comment\n/- block -/'),
            ("scripts/js/sample.cjs", "const run = Sample.call('message') // comment\n/* block */"),
        ]:
            file = self.root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(code)
            for name in ["run", "call", "Sample.call"]:
                self.read(dict(self.group, evidence=[path + "#" + name]))
            for name in ["message", "comment", "block"]:
                with self.subTest(path=path, name=name), self.assertRaisesRegex(ValueError, "anchor"):
                    self.read(dict(self.group, evidence=[path + "#" + name]))


if __name__ == "__main__":
    unittest.main()
