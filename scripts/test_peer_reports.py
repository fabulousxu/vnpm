"""The differential driver must propagate timeouts and retain the failing fixture."""
import ast
from contextlib import redirect_stderr
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from check_peer_reports import install, observe
from reference import check_temp_root


class PeerTimeout(unittest.TestCase):
    def test_preserves_failure(self):
        for side in ("npm", "vnpm"):
            with self.subTest(side=side), tempfile.TemporaryDirectory(dir=check_temp_root()) as tmp:
                root = Path(tmp)
                raw = root / "report"
                case = install("install --no-fund", {"project/package.json": "{}",
                                                       "project/dep.tgz": b"fixture\0"})
                failure = subprocess.TimeoutExpired(["fixture"], 60, output=b"partial\x80", stderr=b"note\n")

                def simulate(cmd, *, cwd, env, capture_output, timeout):
                    self.assertTrue(capture_output)
                    self.assertEqual(timeout, 60)
                    if side == "vnpm" and "node" in cmd:
                        return subprocess.CompletedProcess(cmd, 0, b"", b"")
                    (cwd / "output").write_bytes(b"unfinished")
                    raise failure

                message = io.StringIO()
                with patch("check_peer_reports.subprocess.run", side_effect=simulate) as child, \
                        redirect_stderr(message), self.assertRaises(subprocess.TimeoutExpired) as caught:
                    observe(root / "npm", root / "vnpm", case, raw)
                self.assertIs(caught.exception, failure)
                self.assertEqual(child.call_count, 1 if side == "npm" else 2)
                log = raw / side
                self.assertIn(str(log), message.getvalue())
                self.assertEqual(json.loads((log / "args").read_text()), case.args.split())
                self.assertEqual((log / "timeout").read_text(), "60\n")
                self.assertFalse((log / "exit").exists())
                self.assertEqual((log / "stdout").read_bytes(), b"partial\x80")
                self.assertEqual((log / "stderr").read_bytes(), b"note\n")
                before = ast.literal_eval((log / "before").read_text())
                after = ast.literal_eval((log / "after").read_text())
                self.assertEqual(before["project/dep.tgz"][2], b"fixture\0")
                self.assertEqual(after.pop("project/output")[2], b"unfinished")
                self.assertEqual(before, after)


if __name__ == "__main__":
    unittest.main()
