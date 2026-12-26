"""Byte checks for the optional large-install snapshot and its offline dispatcher."""

import copy
import json
from pathlib import Path
import tempfile
import unittest

import check_smoke_inputs as inputs
from check_archive import package_bytes, tar_bytes
from resolve_smoke_snapshot import metadata_dispatch
from smoke_registry import fixture_dispatch
import smoke_snapshot as snap


class SnapshotTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        (self.root / "full").mkdir()
        self.name = "@sample/tool"
        self.pkg = {"name": self.name, "version": "1.2.3", "scripts": {"postinstall": "never run"}}
        self.route = "/@sample/tool/-/tool-1.2.3.tgz"
        self.url = inputs.REGISTRY + self.route
        self.path = snap.metadata_path(self.name)
        self.archive = package_bytes(self.pkg)
        self.ref = {"resolved": self.url, "version": self.pkg["version"], "integrity": inputs.integrity(self.archive)}
        self.project = {"dependencies": {self.name: "1.2.3"}, "devDependencies": {}}
        self.packages = {"": self.project, "node_modules/" + self.name: self.ref}
        entry = self.pkg | {"dist": {"integrity": self.ref["integrity"], "tarball": self.url}}
        self.doc = {"name": self.name, "versions": {"1.2.3": entry}}
        self.contents = json.dumps(self.doc).encode()
        snap.blob(self.root, self.route).write_bytes(self.archive)
        snap.blob(self.root, self.path).write_bytes(self.contents)
        self.index = snap.encode_index(self.root)

    def load(self):
        return snap.Snapshot(self.root, self.index, self.packages)

    def test_complete(self):
        data = self.load()
        self.assertEqual(data.identity, snap.digest(self.index))
        self.assertEqual(data.hooks, {self.route: {"postinstall": "never run"}})
        self.assertEqual(data.reply(self.route).body, self.archive)
        self.assertEqual(data.reply("/@sample%2Ftool").body, self.contents)
        self.assertEqual(data.unlisted(self.project, self.packages), [])
        self.assertEqual(data.missing, set())

    def test_duplicate_members(self):
        self.assertEqual(snap.inspect_tar(package_bytes(self.pkg, extra={
            "package/./lib.js": "x", "package/lib.js": "x"}), self.name, "1.2.3"), {"postinstall": "never run"})
        for extra in ({"package/./lib.js": "x", "package/lib.js": "y"}, {"package/../outside": "no"}):
            with self.assertRaises(ValueError):
                snap.inspect_tar(package_bytes(self.pkg, extra=extra), self.name, "1.2.3")
        with self.assertRaises(ValueError):
            snap.inspect_tar(tar_bytes({"package/package.json": json.dumps(self.pkg)},
                                       links={"package/link": "target"}), self.name, "1.2.3")
        with self.assertRaises(ValueError):
            snap.inspect_tar(self.archive, self.name, "1.2.4")

    def test_archive_digest(self):
        snap.blob(self.root, self.route).write_bytes(self.archive + b" ")
        with self.assertRaisesRegex(ValueError, "digest differs"):
            self.load()

    def test_recheck_after_start(self):
        for route in [self.route, self.path]:
            path = snap.blob(self.root, route)
            data = self.load()
            prior = path.read_bytes()
            path.write_bytes(prior + b" ")
            with self.assertRaisesRegex(ValueError, "snapshot changed"):
                data.reply(route)
            path.write_bytes(prior)

    def test_path_validation(self):
        for name in ("../tool", "a/b", "@test/../file", "file?x", "a%2fb"):
            with self.assertRaises(ValueError):
                snap.metadata_path(name)
        meta = snap.blob(self.root, self.path)
        original = self.root / "other"
        meta.rename(original)
        meta.symlink_to(original)
        with self.assertRaisesRegex(ValueError, "unlinked"):
            self.load()

    def test_incomplete_or_conflicting_index(self):
        index = json.loads(self.index)
        for change in ({"revision": "other"}, {"metadata": {}}, {"additional": [
                [self.name, "1.2.3", self.ref["integrity"]]]}):
            with self.assertRaises(ValueError):
                snap.Snapshot(self.root, json.dumps(index | change).encode(), self.packages)
        with self.assertRaises(FileNotFoundError):
            snap.Snapshot(self.root / "absent", self.index, self.packages)

    def test_supplement(self):
        pkg = self.pkg | {"version": "1.3.0"}
        contents = package_bytes(pkg)
        url = self.url.replace("1.2.3", "1.3.0")
        dist = {"tarball": url, "integrity": inputs.integrity(contents)}
        self.doc["versions"]["1.3.0"] = pkg | {"dist": dist}
        snap.blob(self.root, self.path).write_text(json.dumps(self.doc))
        snap.blob(self.root, self.route.replace("1.2.3", "1.3.0")).write_bytes(contents)
        index = json.loads(snap.encode_index(self.root))
        index["additional"] = [[self.name, "1.3.0", dist["integrity"]]]
        self.index = json.dumps(index).encode()
        self.assertEqual(self.load().summary()["archives"], 2)
        index["additional"][0][2] = self.ref["integrity"]
        with self.assertRaisesRegex(ValueError, "does not match metadata"):
            snap.Snapshot(self.root, json.dumps(index).encode(), self.packages)

    def test_tag_remains_unlisted(self):
        project = copy.deepcopy(self.project)
        project["dependencies"][self.name] = "1.2."
        data = self.load()
        self.assertEqual(data.unlisted(project, self.packages | {"": project}),
                         [{"name": self.name, "spec": "1.2.", "type": "tag"}])
        self.assertEqual(data.reply(self.path).body, self.contents)
        self.assertFalse(data.missing)

    def test_import_plan(self):
        plan = snap.file_plan(self.index, self.packages)
        self.assertEqual(plan, {
            snap.blob(Path(), self.path).as_posix(): {
                "url": inputs.REGISTRY + self.path, "sha256": snap.digest(self.contents)},
            snap.blob(Path(), self.route).as_posix(): {
                "url": self.url, "integrity": self.ref["integrity"]}})
        index = json.loads(self.index)
        index["additional"] = [[self.name, "1.2.3", self.ref["integrity"]]]
        with self.assertRaisesRegex(ValueError, "duplicate snapshot path"):
            snap.file_plan(json.dumps(index), self.packages)
        index["metadata"][self.name] = "other"
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            snap.file_plan(json.dumps(index), self.packages)

    def test_pinned_plan(self):
        index = snap.regular(snap.PINNED_INDEX)
        self.assertEqual(snap.digest(index), "d54e9475ec20513fb76bbaa36bc79b451f644d3340c040a3ad2d0aa408592712")
        plan = snap.file_plan(index, snap.baseline()[1])
        self.assertEqual(len(plan), 1118 + 1653)
        self.assertEqual(sum("integrity" in v for v in plan.values()), 1653)
        self.assertEqual(sum("sha256" in v and k.startswith("full/") for k, v in plan.items()), 1118)
        self.assertEqual(len({v["url"] for v in plan.values()}), len(plan))

    def test_script_review(self):
        hooks = {f"/esbuild/-/esbuild-{v}.tgz": {"postinstall": "node install.js"}
                 for v in ("0.19.2", "0.14.54")}
        snap.check_hooks(hooks)
        for changed in ({}, hooks | {"other": {"install": "command"}},
                        hooks | {next(iter(hooks)): {"postinstall": "changed"}}):
            with self.assertRaisesRegex(ValueError, "since review"):
                snap.check_hooks(changed)

    def test_resolver(self):
        missing = set()
        dispatch = metadata_dispatch(self.root, json.loads(self.index)["metadata"], missing)
        self.assertEqual(inputs.probe(dispatch, self.path).body, self.contents)
        self.assertEqual(inputs.probe(dispatch, "/@sample%2Ftool").body, self.contents)
        self.assertEqual(inputs.probe(dispatch, "/missing").status, 404)
        self.assertEqual(missing, {"missing"})
        for path in (self.route, "/a?x", "/@sample/tool", "/@sample%252ftool", "//other", "/%61"):
            with self.assertRaises(ValueError):
                inputs.probe(dispatch, path)
        with self.assertRaises(ValueError):
            dispatch("", "GET", self.path, {"authorization": "value"}, b"")
        snap.blob(self.root, self.path).write_bytes(self.contents + b" ")
        with self.assertRaisesRegex(ValueError, "snapshot changed"):
            inputs.probe(dispatch, self.path)

    def test_registry_dispatch(self):
        content = self.root / "fixtures"
        inputs.stage_proxy(content)
        data = self.load()
        dispatch = fixture_dispatch(content, data)
        self.assertEqual(inputs.probe(dispatch, self.route).body, self.archive)
        self.assertEqual(inputs.probe(dispatch, self.path).body, self.contents)
        self.assertEqual(inputs.probe(dispatch, "/abbrev").status, 200)
        self.assertEqual(inputs.probe(dispatch, inputs.ABBREV_ARCHIVE).body,
                         (content / inputs.ABBREV_ARCHIVE[1:]).read_bytes())
        self.assertFalse(data.missing)
        for path in ("/unknown", self.path + "?query", self.route + "/.."):
            self.assertEqual(inputs.probe(dispatch, path).status, 404)
            self.assertIn(path, data.missing)
        for method, extra, body in (("POST", {}, b""), ("GET", {"host": "other"}, b""),
                                    ("GET", {"authorization": "none"}, b""),
                                    ("GET", {"npm-otp": "none"}, b""), ("GET", {}, b"value")):
            with self.assertRaises(AssertionError):
                dispatch(inputs.REGISTRY, method, self.path, {"host": "registry.npmjs.org"} | extra, body)


if __name__ == "__main__":
    unittest.main()
