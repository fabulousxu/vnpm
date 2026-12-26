"""The two modes must select the same checks and propagate process failures."""

import ast
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import os
from pathlib import Path
import subprocess
import tempfile
import types
import unittest
from unittest.mock import patch

import differential
import differential_jobs as jobs

ORIGINAL = """
baseline values_and_formats registry_api registry_streams version_api pack_api pack_images git_api
diff_api publish_api config_api graph_api lock_api nodes_api placement_api ideal_api rebuild_api
reify_api exec_api workspace_tap arborist_tap arborist_commands data lock_data archive_data
workspace_data early_cli matrix install ci global_install patches help_and_completion configuration
package_metadata cache_and_doctor git_sources requests registry_queries archive_diff pack publish
accounts audit extensions scripts_and_exec run_and_version
""".split()


class Scheduling(unittest.TestCase):
    def test_full_plan(self):
        module = ast.parse(Path(differential.__file__).read_text())
        main = next(f for f in module.body if isinstance(f, ast.FunctionDef) and f.name == "main")
        groups = [f for f in main.body if isinstance(f, ast.FunctionDef)]
        self.assertEqual([f.name for f in groups], ORIGINAL)
        start = ORIGINAL.index("matrix")
        for i, group in enumerate(groups):
            self.assertEqual([ast.unparse(d) for d in group.decorator_list],
                             ["groups.group" if i < start else "groups.cli"])
            self.assertNotIn(group.name, vars(differential))
            self.assertEqual(group.args.args, [])
        for code in differential.main.__code__.co_consts:
            if isinstance(code, types.CodeType) and code.co_name in ORIGINAL:
                self.assertLessEqual(set(code.co_freevars), {"npm", "env", "local_bin", "base", "worker"})
        calls = [n.func.id for group in groups for n in ast.walk(group) if isinstance(n, ast.Call)
                 and isinstance(n.func, ast.Name) and n.func.id.startswith("check_")]
        self.assertGreaterEqual(len(calls), 609)
        outer = [ast.unparse(n.func) for n in ast.walk(main) if isinstance(n, ast.Call)]
        for call in ("groups.serial", "differential_jobs.parallel", "writer.result",
                     "doctor_tls.result", "git_source.result"):
            self.assertEqual(outer.count(call), 1)

    def test_serial_and_isolated_order(self):
        groups = jobs.Groups()
        seen = []

        @groups.group
        def before():
            seen.append("before")

        @groups.cli
        def after():
            seen.append("after")

        groups.serial()
        self.assertEqual(seen, ["before", "after"])
        seen.clear()
        with patch.object(jobs.shutil, "copy2") as copy:
            groups.isolated("before", Path("app"))
            copy.assert_not_called()
            groups.isolated("after", Path("app"))
            self.assertEqual([a.args[1] for a in copy.call_args_list],
                             [Path("app/bin/vnpm"), Path("app/bin/vnpx")])
        self.assertEqual(seen, ["before", "after"])
        with self.assertRaises(ValueError):
            groups.group(before)
        with self.assertRaises(KeyError):
            groups.isolated("unknown", Path("app"))

    def test_limits(self):
        with redirect_stderr(StringIO()):
            for invalid in ("0", "-1", "two"):
                with patch.object(jobs.sys, "argv", ["differential.py", "--jobs", invalid]):
                    with self.assertRaises(SystemExit) as raised:
                        jobs.jobs_option()
                    self.assertEqual(raised.exception.code, 2)
        with patch.object(jobs.sys, "argv", ["differential.py"]):
            self.assertEqual(jobs.jobs_option(), 1)
        with self.assertRaises(ValueError):
            jobs.run_all({}, 1, Path("."))

    def test_keeps_all_results(self):
        with redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            for workers in (1, 4):
                with patch.object(jobs, "run_group") as run:
                    jobs.run_all(ORIGINAL, workers, Path("."))
                    self.assertCountEqual([c.args[0] for c in run.call_args_list], ORIGINAL)
                with patch.object(jobs, "run_group", side_effect=[ValueError("first"), None, OSError("last")]):
                    with self.assertRaisesRegex(RuntimeError, "2 differential group"):
                        jobs.run_all(ORIGINAL[:3], workers, Path("."))

    def test_nested_workers_share_the_available_cpus(self):
        self.assertEqual(jobs.cpu_sets({3, 7, 8, 14, 20}, 2), [[3, 8, 20], [7, 14]])
        self.assertEqual(jobs.cpu_sets({2, 3}, 8), [[2], [3]])
        with self.assertRaises(ValueError):
            jobs.cpu_sets(set(), 4)
        before = os.sched_getaffinity(0)
        observed = []

        def read_affinity(name, directory):
            observed.append(sorted(os.sched_getaffinity(0)))

        with patch.object(jobs, "run_group", read_affinity), redirect_stdout(StringIO()):
            jobs.run_all(ORIGINAL, 4, Path("."))
        self.assertEqual(os.sched_getaffinity(0), before)
        self.assertEqual(len(observed), len(ORIGINAL))
        for cpus in observed:
            self.assertIn(cpus, jobs.cpu_sets(before, 4))

    def test_exit_and_completion_both_required(self):
        def fake(argv, *, cwd, stdout, stderr):
            self.assertEqual(argv[:2], ["bash", jobs.ROOT / "scripts/loopback.sh"])
            self.assertEqual(argv[-1], "baseline")
            self.assertEqual(cwd, jobs.ROOT)
            self.assertEqual(stderr, subprocess.STDOUT)
            stdout.write(body)
            return subprocess.CompletedProcess(argv, status)

        marker = b"Completed group baseline\n"
        for status, body in [(0, marker), (1, marker), (-15, marker), (0, b""), (0, marker + b"error"),
                             (0, b"Completed group different\n")]:
            with tempfile.TemporaryDirectory() as tmp, patch.object(subprocess, "run", fake), redirect_stdout(StringIO()):
                directory = Path(tmp)
                if status == 0 and body == marker:
                    jobs.run_group("baseline", directory)
                else:
                    with self.assertRaises(RuntimeError):
                        jobs.run_group("baseline", directory)
                self.assertEqual((directory / "baseline.log").read_bytes(), body)


if __name__ == "__main__":
    unittest.main()
