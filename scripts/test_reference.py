"""Temporary directory boundaries. Never invoke npm or modify an existing project."""

import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import reference
import upstream


class TemporaryRoot(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="vnpm-root-", dir=reference.check_temp_root())
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.root = self.base / "tmp"
        self.root.mkdir()

    def test_real_directory_and_nested_projects(self):
        project = self.root / "fixture"
        project.mkdir()
        (project / "package.json").write_text("{}")
        (project / "node_modules").mkdir()
        (project / ".npmrc").write_text("offline=true\n")
        (project / ".git").write_text("gitdir: elsewhere\n")
        self.assertEqual(reference.check_temp_root(self.root), self.root)

    def test_project_markers_on_root_and_ancestors(self):
        for location in (self.root, self.base):
            for name in ("package.json", "node_modules", ".npmrc", ".git"):
                with self.subTest(location=location, name=name):
                    marker = location / name
                    if name == "node_modules":
                        marker.mkdir()
                    else:
                        marker.touch()
                    with self.assertRaisesRegex(ValueError, "Project marker") as caught:
                        reference.check_temp_root(self.root)
                    self.assertIn(str(marker), str(caught.exception))
                    if marker.is_dir():
                        marker.rmdir()
                    else:
                        marker.unlink()

    def test_only_empty_real_git_directory_is_a_placeholder(self):
        git = self.base / ".git"
        git.mkdir()
        self.assertEqual(reference.check_temp_root(self.root), self.root)
        with self.assertRaisesRegex(ValueError, "Project marker"):
            reference.check_temp_root(git)
        (git / ".hidden").touch()
        with self.assertRaisesRegex(ValueError, "Project marker"):
            reference.check_temp_root(self.root)

    def test_linked_markers_including_dangling_and_empty_git(self):
        empty = self.base / "empty"
        empty.mkdir()
        for name in ("package.json", "node_modules", ".npmrc", ".git"):
            for target in (empty, self.base / "missing"):
                with self.subTest(name=name, target=target):
                    marker = self.base / name
                    marker.symlink_to(target)
                    with self.assertRaisesRegex(ValueError, "Project marker"):
                        reference.check_temp_root(self.root)
                    self.assertTrue(marker.is_symlink())
                    marker.unlink()

    def test_linked_root_or_component(self):
        alias = self.base / "alias"
        alias.symlink_to(self.root)
        (self.root / "child").mkdir()
        for path in (alias, alias / "child"):
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, "link"):
                reference.check_temp_root(path)

    def test_invalid_roots(self):
        regular = self.base / "regular"
        regular.touch()
        for value in ("", "relative", self.root / "..", self.base / "missing", regular):
            with self.subTest(value=value), self.assertRaises(ValueError):
                reference.check_temp_root(value)

    def test_requested_environment_priority_and_cached_fallback(self):
        for key in ("TMPDIR", "TEMP", "TMP"):
            with self.subTest(key=key), patch.dict(os.environ, {key: str(self.root)}, clear=True):
                with patch.object(tempfile, "tempdir", None):
                    self.assertEqual(reference.check_temp_root(), self.root)
                with patch.object(tempfile, "tempdir", str(self.base)):
                    with self.assertRaisesRegex(ValueError, "fallback"):
                        reference.check_temp_root()
        env = {"TMPDIR": str(self.base / "missing"), "TEMP": str(self.root)}
        with patch.dict(os.environ, env, clear=True), patch.object(tempfile, "gettempdir") as select:
            with self.assertRaisesRegex(ValueError, "Cannot inspect"):
                reference.check_temp_root()
            select.assert_not_called()

    def test_implicit_temp_directory_is_also_checked(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(tempfile, "tempdir", str(self.root)):
            self.assertEqual(reference.check_temp_root(), self.root)
            (self.base / "package.json").touch()
            with self.assertRaisesRegex(ValueError, "Project marker"):
                reference.check_temp_root()

    def test_export_stops_before_archive_in_project_tmpdir(self):
        manifest = self.base / "package.json"
        manifest.write_text('{"name":"unchanged"}\n')
        build = self.base / ".lake" / "build"
        build.mkdir(parents=True)
        with patch.dict(os.environ, {"TMPDIR": str(build)}), \
                patch.object(reference.subprocess, "check_output") as archive:
            with self.assertRaisesRegex(ValueError, "Project marker"):
                reference.export_reference(build / "npm")
            archive.assert_not_called()
        self.assertEqual(manifest.read_text(), '{"name":"unchanged"}\n')
        self.assertEqual(list(build.iterdir()), [])

    def test_source_tree_rejected_through_linked_ancestor(self):
        source = self.base / "upstream"
        source.mkdir()
        alias = self.base / "alias"
        alias.symlink_to(source)
        with patch.object(reference, "SOURCE", source), \
                patch.object(reference.subprocess, "check_output") as archive:
            for dest in (source, source / "npm", alias, alias / "missing" / "npm"):
                with self.subTest(dest=dest), self.assertRaisesRegex(ValueError, "npm source tree"):
                    reference.export_reference(dest)
            archive.assert_not_called()
        self.assertEqual(list(source.iterdir()), [])

    def test_full_copy_checks_the_explicit_parent_before_creating_files(self):
        project = self.base / "package.json"
        project.write_text('{"private":true}\n')
        with patch.object(upstream.shutil, "copytree") as copy:
            with self.assertRaisesRegex(ValueError, "Project marker"):
                upstream.full_reference(self.root)
            copy.assert_not_called()
        self.assertEqual(list(self.root.iterdir()), [])
        self.assertEqual(project.read_text(), '{"private":true}\n')


if __name__ == "__main__":
    unittest.main()
