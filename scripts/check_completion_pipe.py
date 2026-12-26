"""test/lib/commands/completion.js script dumps with real pipe readers.

Exercise both observable boundaries. JS write callbacks and error events
are internal to npm, so their precise order remains covered by its TAP tests.
"""

import os
from pathlib import Path
import select
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from reference import reference_command


def _dump(command, cwd, env, mode, size):
    # Launch directly, as check_cli.compare does. Popen restores the default
    # SIGPIPE disposition before exec, rather than inheriting Python's SIG_IGN.
    options = dict(cwd=cwd, env=env, stdin=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if mode == "normal":
        proc = subprocess.run(command, stdout=subprocess.PIPE, **options, timeout=40)
        return proc.returncode, proc.stdout, proc.stderr

    read_fd, write_fd = os.pipe()
    with os.fdopen(read_fd, "rb", buffering=0) as reader, os.fdopen(write_fd, "wb") as writer:
        if mode == "closed":
            reader.close()  # No reader exists when the process first writes.
        with subprocess.Popen(command, stdout=writer, **options) as proc:
            writer.close()
            data = bytearray()
            try:
                if mode == "read-then-close":
                    ready = select.poll()
                    ready.register(reader, select.POLLIN)
                    while len(data) < size:
                        if not ready.poll(40_000):
                            raise TimeoutError(("completion pipe", command, mode))
                        chunk = reader.read(size + 1)
                        if not chunk:
                            break
                        data.extend(chunk)
                    reader.close()  # Close on receipt, without waiting for EOF.
                _, err = proc.communicate(timeout=40)
            except BaseException:
                proc.kill()
                raise
            return proc.returncode, bytes(data), err


def check_completion_pipe(npm, binary, isolated_env):
    script = (npm / "lib/utils/completion.sh").read_bytes()
    if script.startswith(b"#!"):
        script = script.split(b"\n", 1)[1]
    if not script:
        raise AssertionError("empty completion script")
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        for mode in ["normal", "closed", "read-then-close"]:
            results = []
            for prefix in (reference_command(npm, ["completion"]), [binary]):
                root.mkdir()
                cwd, env = fixture(Case("completion"), root, isolated_env)
                before = snapshot(root)
                observed = _dump([*prefix, "completion"], cwd, env, mode, len(script))
                after = snapshot(root)
                if before != after:
                    raise AssertionError(("completion changed files", mode, prefix, before, after))
                results.append((observed, after))
                shutil.rmtree(root)
            expected = (0, b"" if mode == "closed" else script, b"")
            if results[0] != results[1] or results[0][0] != expected:
                raise AssertionError(("completion pipe", mode, expected, results))
    print("Completion script: normal, already closed and read-then-close pipes match.")
