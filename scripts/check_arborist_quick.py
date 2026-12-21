"""Direct Arborist quick audit policies and inventory boundaries."""

import ast
from dataclasses import replace
import gzip
import json
from pathlib import Path
import tempfile

from check_arborist_ideal import INSTALLED, LOCAL, SIMPLE, online
from check_arborist_integrity import js_stack
from check_arborist_log import LOG, normalizer
from check_arborist_reify import collect, case
from check_arborist_timing import Phases, projects
from check_cli import Case
from check_install_registry import lock
from check_quick_audit import BULK, serve, workspace
from mock_registry import Registry, Reply
from reference import BIN
from tree_doctor import compare, run


class Audit(Phases):
    def validate(self):
        super().validate()
        t = self.times
        if b"reify:audit" in t:
            parts = t.get(b"auditReport:getReport", 0) + t.get(b"auditReport:init", 0)
            if not parts <= t[b"reify:audit"] <= t.get(b"reify", self.result.wall):
                raise AssertionError(("audit duration", t))


def observed(npm):
    norm = normalizer(npm, Audit)

    def offline_directory(raw, timed):
        rows = raw.splitlines(keepends=True)
        heap = [line for line in rows if b" packumentCache heap:" in line]
        last = b"info timeEnd reify:audit <time>s" if timed else b"silly audit report null"
        boundary = [i for i, line in enumerate(rows) if line == b"<pid> " + last + b"\n"]
        if len(heap) != 1 or len(boundary) != 1:
            raise AssertionError(raw)
        rows.insert(boundary[0] + 1, heap[0])
        return b"".join(rows)

    def convert(c, label, result):
        status, out, err, files = norm(c, label, result)
        if label == "js" and status == 1 and b"ENOTCACHED" in err:
            err = js_stack(npm, err, "--colors" in c.args)
        if label == "lean" and "--install-links" in c.args:
            if "--loglevel=silly" in c.args:
                err = offline_directory(err, True)
            if LOG in files:
                k, m, data = files[LOG]
                files[LOG] = k, m, offline_directory(data, False)
        return status, out, err, files

    return convert


def offline():
    for cmd in ("reify", "prune"):
        for data, op in projects():
            for style in ("--loglevel=info --timing", "--loglevel=silly", "--quiet --logfile=logs/output.log"):
                yield Case(f"{cmd} --offline --ignore-scripts {style} {op}", files={**data, **LOCAL},
                           env={"UV_THREADPOOL_SIZE": "1"})


def duplicate():
    for cmd in ("reify", "prune"):
        for data, op in projects():
            # case() already supplies the first --no-audit.
            yield case(cmd, {**data, **LOCAL}, f"--loglevel=info --timing {op} --no-audit --no-bin-links")


def policies():
    for cmd in ("reify", "prune"):
        for flags in ("", "--package-lock-only", "--no-audit", "--offline", "--dry-run", "--omit=dev",
                      "--omit=optional", "--install-strategy=linked", "--audit", "--audit=true --audit=true"):
            for kind in ("dependencies", "devDependencies", "optionalDependencies"):
                c = Case(f"{cmd} --ignore-scripts --quiet {flags}", files=lock(kind=kind))
                active = flags not in ("--no-audit", "--offline", "--dry-run")
                send = active and (flags, kind) not in {("--omit=dev", "devDependencies"),
                                                      ("--omit=optional", "optionalDependencies")}
                missing = flags == "--offline" and kind != "optionalDependencies"
                yield c, Reply(), send, int(missing)
        for flags in ("", "--package-lock-only", "--add=p", "--add=p --package-lock-only",
                      "--install-strategy=linked"):
            for reply in (Reply({"error":"disabled"}, 503), Reply(b"bad json"), Reply({}, headers={"npm-notice":"fixture"})):
                yield Case(f"{cmd} --ignore-scripts --quiet --max-sockets=1 {flags}", files=lock()), reply, True, 0
        for flags in ("", "--audit=false", "--audit=true", "--no-audit", "--audit=abc", "--audit=null",
                      "--audit=0", "--audit="):
            c = Case(f"{cmd} --ignore-scripts --quiet {flags}", files=INSTALLED)
            yield c, Reply(), flags not in ("--no-audit", "--audit=false"), 0
        for scope in ("", "-w=a", "--workspaces=@s/b", "-w=a -w=@s/b", "-w=@s/b --include-workspace-root",
                      "--workspaces-enabled=false"):
            c = Case(f"{cmd} --ignore-scripts --quiet --package-lock-only {scope}", files=workspace())
            yield c, Reply(), True, 0


def posts(reqs):
    result = []
    for method, path, headers, data in reqs:
        if method == "POST":
            if not path.endswith(BULK) or headers["content-encoding"] != "gzip":
                raise AssertionError(reqs)
            result.append(json.loads(gzip.decompress(data)))
    return result


def compare_flags(npm, root, norm):
    negative = list(duplicate())
    control = [replace(c, args=c.args.replace(" --no-audit --no-bin-links", " --no-bin-links")) for c in negative]
    tests = collect(npm, root, negative + control, normalize=norm)
    for i, c, issues, a, b in tests:
        if a[0] or b[0]:
            raise AssertionError((c.args, a[:3], b[:3]))
        if i < len(negative):
            js_only = b"<pid> info timeEnd reify:audit <time>s\n"
            if a[2].count(js_only) != 1 or js_only in b[2]:
                raise AssertionError((a[2], b[2]))
            issues = compare((a[0], a[1], a[2].replace(js_only, b""), a[3]), b)
        if issues:
            raise AssertionError((c.args, issues, root))
    return len(tests)

P = {"p": ["1.0.0"]}
MAIN = {"main": ["1.0.0"]}
SHARE = {"share": ["2.0.0"]}
Q = {"q": ["3.0.0"]}
A = {"p": ["1.0.1"], "sub": ["1.0.0"], **SHARE}
B = {"p": ["2.0.0"], **Q}
AB = {**A, "p": ["1.0.1", "2.0.0"], **Q}
SCOPES = {"": MAIN | AB, "-w=a": A, "--workspaces=@s/b": B, "-w=a -w=@s/b": AB,
          "-w=@s/b --include-workspace-root": MAIN | B | SHARE, "--workspaces-enabled=false": MAIN | AB}


def expected(c, active):
    if not active:
        return []
    if "workspaces" in c.files["project/package.json"]:
        return [SCOPES[c.args.split("--package-lock-only")[1].strip()]]
    return [P]


def validate(npm, root, norm):
    tests = list(policies())
    jobs = [(c, serve(reply)) for c, reply, send, code in tests]
    for i, c, issues, a, b in online(npm, root, jobs, norm):
        _, reply, active, code = tests[i]
        if issues or a[0] != code or b[0] != code:
            raise AssertionError((i, c.args, issues, a[0], b[0], code, root))
        for label in ("js", "lean"):
            requests = ast.literal_eval((root / f"registry-{i}" / label / "http").read_text())
            payload = posts(requests)
            if payload != expected(c, active) or ("--offline" in c.args and requests):
                raise AssertionError((i, label, c.args, requests, expected(c, active)))
    return len(tests)


def protect(npm, root):
    n = 0
    with Registry(serve(Reply())) as origin, Registry(lambda *_: Reply()) as audit, \
            tempfile.TemporaryDirectory(dir=npm.parent) as td:
        ports = [origin.server.server_port, audit.server.server_port]
        path = Path(td)/"fixture"
        for cmd in ("reify", "prune"):
            for opts, outcome in [("", "same"), ("--no-audit", "none"), ("--dry-run", "none"),
                                  ("--package-lock-only", "same"), ("--offline", "none"),
                                  ("--audit --audit", "same"), ("--audit --no-audit", "veto"),
                                  ("--no-audit --audit", "veto"), ("--no-audit --no-audit", "veto")]:
                for location in ("", "sub/"):
                    args = (f"{cmd} --ignore-scripts --quiet --registry={origin.url} "
                            f"--audit-registry={audit.url}{location} --fetch-retries=0 {opts}")
                    outputs = []
                    for label, cli in (("js", ["node", "--no-global-search-paths", npm/"workspaces/arborist/bin/index.js"]),
                                       ("lean", [BIN/"vnpm-arborist"])):
                        start = len(audit.requests)
                        result = run(Case(args, files=INSTALLED), path, cli, ports)
                        dest = root/str(n)/label
                        result.archive(dest)
                        requests = audit.requests[start:]
                        (dest / "http").write_text(repr(requests))
                        want = outcome == "same" or (label == "js" and outcome == "veto")
                        if origin.requests or len(requests) != int(want) or posts(requests) != ([P] if want else []):
                            raise AssertionError((args, label, origin.requests, requests, want))
                        if want and requests[0][1] != "/" + location + BULK.lstrip("/"):
                            raise AssertionError((args, requests))
                        if result.status:
                            raise AssertionError((args, result.err))
                        outputs.append((Audit(result).normalize(), requests))
                    if outputs[0][0] != outputs[1][0] or (outcome != "veto" and outputs[0][1] != outputs[1][1]):
                        raise AssertionError((args, outputs))
                    n += 1
            # No credentials are usable. Do not pass these inputs to an
            # upstream process, even with Landlock and loopback fixtures.
            for target in ("?secret=HIDDEN", "#HIDDEN", "HIDDEN@host.invalid/", None):
                before = len(audit.requests)
                value = (audit.url + target if target and not target.startswith("HIDDEN")
                         else "http://" + target if target else "HIDDEN")
                args = (f"{cmd} --loglevel=silly --registry={origin.url} --audit-registry={value}"
                        " --password=HIDDEN --otp=HIDDEN --token=HIDDEN --auth-token=HIDDEN"
                        " --logfile=logs/output.log --ignore-scripts")
                result = run(Case(args, files=INSTALLED), path, [BIN/"vnpm-arborist"], ports)
                result.archive(root / str(n) / "lean")
                content = result.files[LOG][2]
                if origin.requests or len(audit.requests) != before or result.status != 1 or result.out:
                    raise AssertionError((args, result.status, origin.requests, audit.requests[before:]))
                for data in (result.err, content):
                    if b"HIDDEN" in data or b"EUNSAFEURL" not in data or b"***" not in data:
                        raise AssertionError((args, data))
                if "project/package-lock.json" in result.files:
                    raise AssertionError((args, result.files))
                n += 1
    return n


def check_quick(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="quick-", dir=dest))
    norm = observed(npm)
    flags = compare_flags(npm, root / "duplicate", norm)
    local = list(offline())
    for i, c, issues, a, b in collect(npm, root / "offline", local, normalize=norm):
        if issues or a[0] or b[0]:
            raise AssertionError((i, c.args, issues, a[0], b[0], root))
    requests = validate(npm, root / "policy", norm)
    checks = protect(npm, root / "destinations")
    print(f"Arborist quick audits: {len(local)} offline, {flags} duplicate flags/controls, {requests} "
          f"HTTP policies, {checks} destination and privacy checks. Raw results at {root}.")
