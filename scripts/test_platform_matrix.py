"""Exercise the CI inventory on pinned data and deliberately altered copies."""

from collections import Counter
from pathlib import Path
import tempfile
import unittest

import check_platform_matrix as ci


class Inventory(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = ci.sources()
        cls.shims = ci.git("show", ci.REVISION + ":test/bin/windows-shims.js")

    def reject(self, file, before, after):
        package, body = self.files[file]
        self.assertIn(before, body)
        changed = package, body.replace(before, after, 1)
        with self.assertRaises(ValueError):
            ci.inventory({**self.files, file: changed})

    def test_all_workflows(self):
        jobs = ci.inventory(self.files)
        self.assertEqual(len(self.files), 18)
        self.assertEqual(len(jobs), 43)
        self.assertEqual(Counter(t["os"] for j in jobs for t in j["targets"]),
                         {"ubuntu-latest": 137, "macos-latest": 103, "windows-latest": 104})
        self.assertEqual(Counter(t["os"] for j in jobs for t in j["excluded"]), {"macos-15-intel": 103})
        tests = {j["package"]: j for j in jobs if j["job"] == "test"}
        self.assertEqual(len(tests), 17)
        self.assertEqual(len(tests["npm"]["targets"]), 18)
        self.assertEqual(sum(len(j["targets"]) for name, j in tests.items() if name != "npm"), 273)
        self.assertEqual([t["node"] for t in tests["@npmcli/docs"]["targets"]], ["26.x"] * 3)
        self.assertIn(ci.render(jobs), ci.DOC.read_text())

    def test_duplicate_or_missing_job(self):
        self.reject("ci.yml", "  test:\n", "  test:\n  test:\n")
        self.reject("ci-npmcli-docs.yml", "  compare-docs:\n", "")

    def test_matrix_shape(self):
        for replacement in ("", "          - 22.x\n" * 2, "          - 23.x\n", "        include:\n"):
            with self.subTest(replacement=replacement):
                self.reject("ci.yml", "          - 22.x\n", replacement)
        self.reject("ci-npmcli-docs.yml", "          - 26.x\n", "          - 24.x\n")
        self.reject("ci-release.yml", "      fail-fast: false", "      fail-fast: true")

    def test_platform_identity(self):
        self.reject("ci.yml", "os: macos-15-intel,", "os: macos-latest,")
        self.reject("ci.yml", "            node-version: 22.x", "            node-version: 24.x")
        self.reject("ci.yml", "            shell: cmd", "            shell: bash")
        self.reject("ci.yml", "${{ matrix.platform.os }}", "ubuntu-latest")
        self.reject("ci.yml", "${{ matrix.platform.shell }}", "bash")
        self.reject("ci.yml", "node-version: ${{ matrix.node-version }}", "node-version: 26.x")

    def test_invocation(self):
        self.reject("ci-npmcli-config.yml", "--workspace @npmcli/config", "--workspace @npmcli/arborist")
        self.reject("ci.yml", "run: node . test --ignore-scripts", "run: node . test")
        self.reject("ci.yml", "      - name: Test\n", "      - name: Test\n        if: false\n")
        self.reject("ci.yml", "      - name: Test\n", "      - name: Test\n        continue-on-error: true\n")
        self.reject("ci-release.yml", " --include-workspace-root", "")

    def test_windows_shims(self):
        self.reject("ci.yml", "WINDOWS_SHIMS_TEST: true", "WINDOWS_SHIMS_TEST: false")
        self.reject("ci.yml", "uses: Vampire/setup-wsl@", "uses: unknown/setup-wsl@")
        self.reject("ci.yml", "uses: cygwin/cygwin-install-action@", "uses: unknown/install@")
        self.reject("ci.yml", ci.SHIMS, "node . test --ignore-scripts")
        report = ci.windows_shims(self.shims)
        self.assertEqual(len(report["shells"]), 7)
        self.assertEqual(report["cases_per_shell"], 8)
        for key in ("    'user git':", "fullPath: true", "t.fail(skip.reason)"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                ci.windows_shims(self.shims.replace(key, "removed", 1))

    def test_elf_input(self):
        # Synthetic file headers only. Never execute a test file or change the host identity.
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp) / "header"
            header = bytearray(64)
            header[:7] = b"\x7fELF\x02\x01\x01"
            header[16] = 3
            header[18] = 62
            file.write_bytes(header)
            ci.check_elf(file, 62)
            with self.assertRaises(ValueError):
                ci.check_elf(file, 183)
            for broken in (header[:32], bytes(64), header[:4] + b"\x01" + header[5:]):
                file.write_bytes(broken)
                with self.assertRaises(ValueError):
                    ci.check_elf(file, 62)


if __name__ == "__main__":
    unittest.main()
