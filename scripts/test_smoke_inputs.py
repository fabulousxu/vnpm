"""Check the offline inventory. Neither upstream smoke assertion runs here."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import check_smoke_inputs as inputs
from mock_registry import Reply
from reference import REVISION
from smoke_registry import ABBREV_ARCHIVE, fixture_dispatch


class Inventory(unittest.TestCase):
    """Small stand-ins for large install and large install, no lock and low memory."""

    def setUp(self):
        self.name = "@example/tool"
        self.version = "1.0.0"
        self.location = "node_modules/" + self.name
        self.tar = "/@example/tool/-/tool-1.0.0.tgz"
        self.body = b"only the bytes matter here"
        self.entry = {"version": self.version, "integrity": inputs.integrity(self.body),
                      "resolved": inputs.REGISTRY + self.tar}
        self.root = {"dependencies": {self.name: self.version}, "devDependencies": {}}
        self.packages = {"": copy.deepcopy(self.root), self.location: self.entry}
        self.lock = {"lockfileVersion": 3, "packages": self.packages}
        self.dist = {"integrity": self.entry["integrity"], "tarball": self.entry["resolved"]}
        record = {"name": self.name, "version": self.version, "dist": self.dist}
        self.doc = {"name": self.name, "versions": {self.version: record}}
        self.metadata = inputs.CONTENT + "example/tool.min.json"
        self.blobs = [("test/fixtures/other-name.tgz", self.body)]
        self.response = self.body

    def dispatch(self, host, method, path, headers, body):
        self.assertEqual((host, method, headers["host"], body),
                         (inputs.REGISTRY, "GET", "registry.npmjs.org", b""))
        if path == self.tar:
            return Reply(self.response) if self.response is not None else Reply(status=404)
        self.assertEqual(path, "/@example%2ftool")
        self.assertEqual(headers["accept"], "application/vnd.npm.install-v1+json")
        return Reply(json.dumps(self.doc).encode()) if self.doc else Reply(status=404)

    def report(self):
        records = [(self.metadata, json.dumps(self.doc).encode())] if self.doc else []
        return inputs.audit(self.root, self.lock, self.blobs + records, self.dispatch)

    def test_complete_with_two_slots_and_duplicate_bytes(self):
        self.packages["node_modules/a/node_modules/alias"] = {
            **self.entry, "name": self.name, "dev": True, "optional": True, "hasInstallScript": True,
        }
        self.blobs.append(("test/fixtures/second-copy.tar.gz", self.body))
        report = self.report()
        stats = report["summary"]
        self.assertFalse(inputs.missing_inputs(stats))
        self.assertEqual((stats["urls"], stats["matchedSlots"], stats["scriptSlots"]), (1, 2, 1))
        row, = report["locked"]
        self.assertEqual(row["archives"], [path for path, _ in self.blobs])
        self.assertEqual(row["locations"], [
            {"path": self.location},
            {"path": "node_modules/a/node_modules/alias",
             "dev": True, "optional": True, "hasInstallScript": True},
        ])
        self.assertEqual(report["unlockedRoots"][0]["metadata"][0]["path"], self.metadata)

    def test_digest_not_filename(self):
        self.blobs = [(inputs.CONTENT + self.tar[2:], b"wrong bytes")]
        stats = self.report()["summary"]
        self.assertEqual((stats["matchedUrls"], stats["matchedSlots"], stats["advertisedWithArchive"]), (0, 0, 0))
        self.assertEqual((stats["servedUrls"], stats["servedRoots"]), (1, 1))
        self.assertTrue(inputs.missing_inputs(stats))

    def test_offline_response_and_inventory_are_independent(self):
        for self.response, status in ((None, 404), (b"wrong bytes", 200)):
            with self.subTest(status=status):
                report = self.report()
                stats = report["summary"]
                self.assertEqual((stats["matchedUrls"], stats["servedUrls"], stats["servedRoots"]), (1, 0, 0))
                self.assertEqual(report["locked"][0]["endpoint"]["status"], status)
                self.assertFalse(report["unlockedRoots"][0]["endpoint"]["archive"]["matched"])
                self.assertTrue(inputs.missing_inputs(stats))

    def test_missing_metadata_does_not_reuse_the_lock(self):
        self.doc = None
        stats = self.report()["summary"]
        self.assertEqual((stats["absent"], stats["advertised"], stats["matchedLockedRoots"]), (1, 0, 1))
        self.assertTrue(inputs.missing_inputs(stats))

    def test_tag_must_resolve_to_an_advertised_version(self):
        self.root["dependencies"][self.name] = self.packages[""]["dependencies"][self.name] = "11.10."
        for tags in ({}, {"11.10.": "3.0.0"}, {"11.10.": self.version}):
            with self.subTest(tags=tags):
                self.doc["dist-tags"] = tags
                row, = self.report()["unlockedRoots"]
                self.assertEqual(row["kind"], "tag")
                expected = "advertised" if tags.get("11.10.") == self.version else "unlisted"
                self.assertEqual(row["status"], expected)
                self.assertTrue(row["metadata"][0]["lockedVersionPresent"])

    def test_version_is_not_a_tag(self):
        record = self.doc["versions"].pop(self.version)
        self.doc["versions"]["1.0.1"] = {**record, "version": "1.0.1"}
        self.doc["dist-tags"] = {self.version: "1.0.1"}
        stats = self.report()["summary"]
        self.assertEqual(stats["unlisted"], 1)
        self.assertTrue(inputs.missing_inputs(stats))

    def test_duplicate_input(self):
        self.blobs *= 2
        with self.assertRaisesRegex(ValueError, "duplicate fixture path"):
            self.report()
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            inputs.document(b'{"packages":{"a":{},"a":{}}}')

    def test_conflicting_integrity(self):
        other = inputs.integrity(b"different")
        self.packages["node_modules/alias"] = {**self.entry, "name": self.name, "integrity": other}
        with self.assertRaisesRegex(ValueError, "conflicting lock records"):
            self.report()
        del self.packages["node_modules/alias"]
        self.dist["integrity"] = other
        with self.assertRaisesRegex(ValueError, "conflicting metadata"):
            self.report()

    def test_bad_references_and_location(self):
        for field, invalid in [("resolved", "https://other.invalid/a.tgz"), ("integrity", "sha512-YQ==")]:
            with self.subTest(field=field):
                self.packages[self.location] = {**self.entry, field: invalid}
                with self.assertRaisesRegex(ValueError, "unexpected archive"):
                    self.report()
        self.packages["node_modules/../outside"] = self.entry
        self.packages[self.location] = self.entry
        with self.assertRaisesRegex(ValueError, "unexpected location"):
            self.report()

    def test_inconsistent_manifest(self):
        self.packages[""]["dependencies"] = {}
        with self.assertRaisesRegex(ValueError, "lock root disagrees"):
            self.report()


class PinnedInputs(unittest.TestCase):
    def test_reported_blockers(self):
        run = subprocess.run([sys.executable, inputs.__file__, "--json"], capture_output=True, timeout=90)
        self.assertEqual((run.returncode, run.stderr), (1, b""))
        report = json.loads(run.stdout)
        self.assertEqual((report["revision"], report["project"]), (REVISION, inputs.PROJECT))
        self.assertEqual(report["summary"], {
            "archives": 773, "arboristArchives": 760, "metadataFiles": 52,
            "urls": 1178, "matchedUrls": 109, "servedUrls": 0,
            "slots": 1306, "matchedSlots": 182, "scriptSlots": 3,
            "roots": 126, "absent": 100, "unlisted": 24, "advertised": 2,
            "matchedLockedRoots": 0, "advertisedWithArchive": 0, "servedRoots": 0,
        })
        locked, roots = report["locked"], report["unlockedRoots"]
        self.assertEqual(len({r["resolved"] for r in locked}), 1178)
        project, lock = [json.loads(inputs.git("cat-file", "blob", REVISION + ":" + inputs.PROJECT + name))
                         for name in ("package.json", "package-lock.json")]
        slots = lock["packages"]
        del slots[""]
        for row in locked:
            for loc in row["locations"]:
                path = loc["path"]
                entry = slots.pop(path)
                name = entry.get("name", path.rsplit("node_modules/", 1)[1])
                self.assertEqual(row["name"], name)
                for field in ("resolved", "integrity", "version"):
                    self.assertEqual(row[field], entry[field])
                for flag in ("dev", "optional", "devOptional", "os", "cpu", "hasInstallScript"):
                    self.assertEqual(loc.get(flag), entry.get(flag))
        self.assertFalse(slots)
        self.assertCountEqual([(r["group"], r["name"], r["spec"]) for r in roots],
                              [(group, name, spec) for group in ("dependencies", "devDependencies")
                               for name, spec in project[group].items()])
        self.assertEqual({r["path"] for row in locked for r in row["locations"] if r.get("hasInstallScript")}, {
            "node_modules/esbuild", "node_modules/fsevents",
            "node_modules/typed-scss-modules/node_modules/esbuild",
        })
        self.assertEqual({(r["name"], r["spec"]) for r in roots if r["status"] == "advertised"},
                         {("argparse", "2.0.1"), ("eslint-plugin-node", "11.1.0")})
        self.assertEqual({(r["name"], r["spec"], r["lockedVersion"]) for r in roots if r["kind"] == "tag"},
                         {("@emotion/react", "11.10.", "11.11.1")})
        self.assertEqual(sum(r["group"] == "devDependencies" for r in roots), 82)
        self.assertTrue(all(r["endpoint"]["status"] == 404 for r in locked + roots))

    def test_missing_reference_is_an_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "NPM_SRC": str(Path(tmp) / "missing")}
            run = subprocess.run([sys.executable, inputs.__file__, "--json"], env=env,
                                 capture_output=True, timeout=30)
        self.assertEqual((run.returncode, run.stdout), (2, b""))
        self.assertIn(b"Cannot audit pinned smoke inputs", run.stderr)

    def test_proxy_control(self):
        with tempfile.TemporaryDirectory() as tmp:
            content = Path(tmp)
            inputs.stage_proxy(content)
            dispatch = fixture_dispatch(content)
            reply = inputs.probe(dispatch, "/abbrev")
            self.assertIn("1.0.4", inputs.document(reply.body)["versions"])
            archive = content / ABBREV_ARCHIVE[1:]
            self.assertEqual(inputs.probe(dispatch, ABBREV_ARCHIVE).body, archive.read_bytes())
            with self.assertRaisesRegex(AssertionError, "unexpected smoke request"):
                dispatch(inputs.REGISTRY, "GET", "/abbrev", {"host": "other.invalid"}, b"")
            archive.write_bytes(b"unrelated bytes")
            with self.assertRaisesRegex(AssertionError, "invalid abbrev smoke fixture"):
                fixture_dispatch(content)


if __name__ == "__main__":
    unittest.main()
