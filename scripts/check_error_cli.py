"""Observable error-message.js branches from local package and registry fixtures."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case
from check_install_cli import dry, files, pair
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import REVISION, SOURCE, reference_command
from test_ports import guard


def local_cases(conflict):
    # An error from package-json has no path attribute. It must not select
    # errorMessage's special case for an explicitly supplied root path.
    for command in ("pkg get", "pkg set field=value", "run", "ls"):
        for flags in ("", " --json", " --color=always"):
            yield Case(command + flags, files={"project/package.json": conflict}), "EJSONPARSE"
    paths = {"project/package.json": '{"name":"root","workspaces":["packages/*"]}',
             "project/packages/a/package.json": conflict}
    yield Case("pkg get --json -w a", files=paths), "EJSONPARSE"
    # er.path is present but er.file is absent.
    yield Case("pkg get --json"), "ENOENT"
    yield Case("pkg get --color=always"), "ENOENT"
    # test/lib/utils/error-message.js "bad platform".
    for requirements in [
        {"os": "!yours", "cpu": "x420"},
        {"os": ["!yours", "mine"], "cpu": ["x867", "x5309"]},
        {"os": ["!yours", "mine"], "libc": []},
    ]:
        data = files({"": {"name": "lodash", "version": "1.0.0", **requirements}})
        for flags in ("", " --color=always"):
            yield dry("i" + flags, data), "EBADPLATFORM"


def check_local(npm, binary, isolated_env):
    conflict = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE, "cat-file", "blob",
         f"{REVISION}:test/fixtures/merge-conflict.json"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=20)
    if not all(marker in conflict for marker in [b"<<<<<<<", b"=======", b">>>>>>>"]):
        raise AssertionError("expected merge conflict in the pinned fixture")
    for count, (case, code) in enumerate(local_cases(conflict), 1):
        a, b = pair(npm, binary, isolated_env, case, f"error-{count}")
        compare_results(f"local diagnostic {count}", a, b)
        status, out, err, _ = a
        if status != (254 if code == "ENOENT" else 1) or code.encode() not in err:
            raise AssertionError(f"missing {code} in case {count}")
        if "--json" not in case.args:
            continue
        error = json.loads(out)["error"]
        if error["code"] != code:
            raise AssertionError(f"wrong JSON code for {count}")
        if code == "EBADPLATFORM":
            required = json.loads(case.files["project/package.json"])
            detail = error["detail"]
            if "cpu" in required:
                cpu = required["cpu"]
                expected = cpu if isinstance(cpu, str) else ",".join(cpu)
                if f"Valid cpu:  {expected}\nActual cpu: " not in detail or "Valid os:   !yours" not in detail:
                    raise AssertionError("platform detail lost padding, CPU or OS")
            elif ("cpu" in detail or "libc" in detail or '"cpu"' in error["summary"] or
                  '"libc"' in error["summary"] or not detail.startswith("Valid os:  !yours,mine\nActual os: ")):
                raise AssertionError("expected OS only, without empty libc or missing cpu")
        elif code == "ENOENT" and ("Check if" in error["detail"] or "package.json" not in error["summary"]
                                   or "path " not in err.decode()):
            raise AssertionError("ENOENT must show the path without an er.file suggestion")
        elif code == "EJSONPARSE" and "Failed to parse JSON data." not in error["detail"]:
            raise AssertionError("unexpected conflict hint without an explicit er.path")
    return count


def registry_cases():
    for auth in ['Bearer realm=do, charset="UTF-8", challenge="yourself"',
                 'Basic realm=by, charset="UTF-8", challenge="your friends"',
                 'PickACardAnyCard realm=friday, charset="UTF-8"', 'WashYourHands, charset="UTF-8"']:
        yield ["ping"], Reply({}, 401, {"www-authenticate": auth}), "/-/ping"
    # The reserved name has no escaped registry name. npm sends the
    # literal /undefined route but still diagnoses the original pkgid.
    long = "x" * 215
    for name, path in [(long, "/" + long), ("node_modules", "/undefined")]:
        yield ["view", name], Reply({"error": "not found"}, 404), path


def check_registry(npm, binary, isolated_env):
    count = 0
    for args, reply, path in registry_cases():
        for flags in ([], ["--json"], ["--color=always"]):
            case = Case([*args, *flags])
            with Registry(lambda *_: reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
                root = Path(tmp) / "fixture"
                ports = [server.server.server_port]
                a = run_cli(server, root, case, guard(ports, reference_command(npm, args)), isolated_env)
                shutil.rmtree(root)
                b = run_cli(server, root, case, guard(ports, [binary]), isolated_env)
                count += 1
                compare_results(f"registry diagnostic {count}", a.result(), b.result())
                if (a.code != 1 or len(a.requests) != 1 or a.requests[0][:2] != ("GET", path)
                        or f"E{reply.status}".encode() not in a.stderr):
                    raise AssertionError(f"wrong status or request in case {count}")
                if "--json" in flags:
                    error = json.loads(a.stdout)["error"]
                    if reply.status == 404:
                        reason = ("node_modules is not a valid package name" if args[1] == "node_modules"
                                  else "name can no longer contain more than 214 characters")
                        if "\n 1. " + reason + "\n" not in error["detail"]:
                            raise AssertionError("missing package-name diagnostic")
                    else:
                        auth = reply.headers["www-authenticate"]
                        if not auth.startswith(("Basic ", "Bearer ")) and error["summary"] != (
                                "Unable to authenticate, need: " + auth):
                            raise AssertionError("incomplete multi-parameter challenge")
    return count


def check_error_cli(npm, binary, isolated_env):
    local = check_local(npm, binary, isolated_env)
    registry = check_registry(npm, binary, isolated_env)
    print(f"Error messages: {local} local and {registry} loopback pairs match, including files and requests.")
