"""Direct audit rejection, malformed JSON and non-fatal report diagnostics."""

import ast
from collections import Counter
from pathlib import Path
import tempfile

from check_arborist_advisories import ANSI, PROJECTS, STYLES
from check_arborist_ideal import online
from check_arborist_log import LOG, normalizer
from check_arborist_quick import Audit, posts, P
from check_cli import Case
from check_install_registry import lock
from check_quick_audit import serve, Reply, BULK
from mock_registry import Registry
from reference import BIN
from tree_doctor import run


STANDARD = (Reply({"error": "disabled"}, 503), Reply(b"bad json"),
            Reply({}, headers={"npm-notice": "fixture"}), Reply({"p": []}))
CODES = (Reply({"error": "gone"}, 404), Reply({"message": "Invalid"}, 403),
         Reply(b"no server", 500), Reply(b"", 500), Reply({"error": "Sign in"}, 401),
         Reply({"message": "token"}, 401, {"www-authenticate": "OTP"}),
         Reply({}, 401, {"www-authenticate": "ipaddress"}),
         Reply({"error": "missing"}, 401, {"www-authenticate": "Basic"}),
         Reply({"error": "one-time password required"}, 401), Reply("text", 400),
         Reply(b"", 200), Reply(b'{"x":}'), Reply({}, headers={"npm-notice": "fixture"}),
         Reply([], 500), Reply(123, 500),
         Reply({"error": "invalid", "links": ["alpha", "bravo", "charlie", "delta"]}, 422),
         Reply(b"z" * 51, 400), Reply(b"w" * 53, 500))


def failed(reply):
    return reply.status >= 400 or isinstance(reply.body, bytes)


def stack(npm, reply, color, explicit=False):
    """Require each JS frame, with the exact error constructor site."""
    path = str(npm / "workspaces/arborist/lib/audit-report.js")
    deps = npm / "node_modules"
    prefix = "<pid> " + ("\x1b[35mverbose\x1b[39m" if color else "verbose") + " "

    def name(dep):
        return "\x1b[4m" + dep + "\x1b[24m" if color else dep

    if reply.status >= 400:
        code = {"OTP": "84:17", "ipaddress": "80:17", "Basic": "88:17"}.get(
            reply.headers.get("www-authenticate"),
            "99:15" if "one-time pass" in str(reply.body) else "103:15")
        source = deps / name("npm-registry-fetch") / "lib/check-response.js"
        ticks = "    at process.processTicksAndRejections (node:internal/process/task_queues:104:5)"
        rows = [f"    at {source}:{code}", "\x1b[90m" + ticks + "\x1b[39m" if color else ticks]
        site = "334:19"
    else:
        source = deps / name("minipass-fetch") / "lib/body.js"
        rows = [f"    at Response.json ({source}:79:13)"]
        site = "342:14"
    rows.extend([f"    at async #getReport ({path}:{site})",
                 f"    at async AuditReport.run ({path}:101:19) {{"])
    if explicit:
        caller = npm / "workspaces/arborist/lib/arborist/index.js"
        rows[-1] = rows[-1].removesuffix(" {")
        rows.append(f"    at async Arborist.audit ({caller}:286:24) {{")
    return ("".join("\n" + prefix + row for row in rows) + "\n").encode()


def annotate(npm, c, tag, stream, reply, logfile=False):
    # An already waiting reifier contributes one additional caller from
    # await this.auditReport. Inspect it at its only valid position.
    if failed(reply) and (logfile or "--loglevel=silly" in c.args or "--loglevel=verbose" in c.args):
        block = stack(npm, reply, not logfile and "--colors" in c.args)
        wait = str(npm / "workspaces/arborist/lib/arborist/reify.js:309:24").encode()
        if tag == "js":
            if wait in stream:
                p = b"\x1b[35mverbose\x1b[39m" if not logfile and "--colors" in c.args else b"verbose"
                joined = b"\n<pid> " + p + b"     at async Arborist.reify (" + wait + b") {\n"
                if stream.count(joined) != 1 or (b"reify:save " in stream and
                        stream.index(b"reify:save ") > stream.index(joined)):
                    raise AssertionError(("invalid await frame", stream))
                stream = stream.replace(joined, b" {\n")
            if stream.count(block) != 1:
                raise AssertionError((c.args, block, stream))
            return stream.replace(block, b" {\n")
        if block in stream or wait in stream:
            raise AssertionError(("unexpected JS frames", stream))
    return stream


def parts(npm, c, tag, stream, reply, host, logfile=False):
    stream = annotate(npm, c, tag, stream, reply, logfile)
    if not logfile and "--quiet" in c.args:
        if stream:
            raise AssertionError((c.args, stream))
        return [], [], []
    rows = stream.splitlines(keepends=True)
    plain = [ANSI.sub(b"", line) for line in rows]
    silly = logfile or "--loglevel=silly" in c.args
    verbose = silly or "--loglevel=verbose" in c.args
    timed = "--timing" in c.args or ("--loglevel=silly" in c.args and "--no-timing" not in c.args)

    def once(marker, exact=True):
        matches = [i for i, line in enumerate(plain) if
                   (line == b"<pid> " + marker + b"\n" if exact else line.startswith(b"<pid> " + marker))]
        if len(matches) != 1:
            raise AssertionError((tag, c.args, marker, stream))
        return matches[0]

    def timer(label):
        return once(b"info timeEnd " + label + b" <time>s")

    selected = []
    if "npm-notice" in reply.headers:
        selected.append(once(b"notice " + reply.headers["npm-notice"].encode()))
    request = f"http fetch POST {reply.status} http://{host}{BULK} <ms>ms".encode()
    selected.append(once(request))
    if verbose and failed(reply):
        start = once(b"verbose audit error ", False)
        finish = plain.index(b"<pid> verbose }\n", start)
        if any(not line.startswith(b"<pid> verbose ") for line in plain[start:finish]):
            raise AssertionError((c.args, stream))
        selected.extend(range(start, finish + 1))
        if silly:
            selected.append(once(b"silly audit error", False))
    if timed:
        first = b"reify:loadTrees" if "--package-lock-only" in c.args else b"reify:loadBundles"
        if timer(first) >= selected[0]:
            raise AssertionError(("premature error", plain))
        selected.append(timer(b"auditReport:getReport"))
    if silly:
        if once(b"silly audit bulk request { p: [ '1.0.0' ] }") >= selected[0]:
            raise AssertionError(("report before request", plain))
        result = b"null" if failed(reply) else b"{ p: [] }" if reply.body else b"{}"
        selected.append(once(b"silly audit report " + result))
    if timed:
        if not failed(reply):
            selected.append(timer(b"auditReport:init"))
        elif any(b"info timeEnd auditReport:init" in line for line in rows):
            raise AssertionError(("analysis on error", plain))
        selected.append(timer(b"reify:audit"))
        if selected[-1] >= timer(b"reify"):
            raise AssertionError(("late error", plain))
    if selected != sorted(set(selected)):
        raise AssertionError((selected, stream))
    return [r for i, r in enumerate(rows) if i not in selected], [rows[i] for i in selected], selected


def samples():
    for cmd in ("reify", "prune"):
        for flags, data in PROJECTS:
            for reply in STANDARD:
                for style in STYLES:
                    yield Case(f"{cmd} --ignore-scripts --max-sockets=1 {style} {flags}", files=data), reply
        for reply in CODES:
            for style in ("--loglevel=silly", "--loglevel=silly --colors", "--loglevel=verbose --colors",
                          "--quiet --logfile=logs/output.log"):
                yield Case(f"{cmd} --ignore-scripts --max-sockets=1 {style} --package-lock-only", files=lock()), reply


def private(npm, root):
    token = "npm_" + "4" * 36
    marker = "VNPM-FIXTURE-HIDDEN"
    fields = {"Set-Cookie": marker, "authorization": "Bearer " + marker, "proxy-authorization": marker,
              "npm-otp": marker, "X-Custom-Field": marker, "x-fetch-attempts": "34567"}
    bodies = (Reply({"error": "disabled"}, 503, fields),
              Reply({"error": "denied", "deeper": [{"password": marker, "authToken": marker}]}, 401),
              Reply({"access_token": marker, "payload": {"_auth": marker}}, 403),
              Reply({"error": token, "message": [token]}, 404),
              Reply(token.encode(), 500),
              Reply(b"\x1b[31mRED\nfake log", 400),
              Reply({"error": "x\nfake log\x1b[31mRED"}, 500))
    count = 0
    for cmd in ("prune", "reify"):
        for reply in bodies:
            for flags in ("--loglevel=silly", "--loglevel=verbose --colors", "--quiet"):
                with Registry(serve(reply)) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
                    c = Case(f"{cmd} --package-lock-only --ignore-scripts --logfile=logs/output.log "
                             f"--fetch-retries=0 --registry={server.url} {flags}", files={
                                 k: v.replace("{URL}", server.url) if isinstance(v, str) else v
                                 for k, v in lock().items()})
                    r = run(c, Path(td) / "case", [BIN / "vnpm-arborist"], [server.server.server_port])
                    d = root / str(count)
                    r.archive(d)
                    (d / "http").write_text(repr(server.requests))
                    if r.status or len(server.requests) != 1 or posts(server.requests) != [P]:
                        raise AssertionError((c.args, r.err, server.requests, d))
                    log = r.files[LOG][2]
                    sensitive = [s.encode() for s in (marker, token, "\x1b[31mRED", "\nfake log")]
                    sensitive.append(b" ".join(b"%02x" % ch for ch in token.encode()))
                    attempts = [line.split(b"x-fetch-attempts", 1)[1] for line in log.splitlines()
                                if b"x-fetch-attempts" in line]
                    if (any(text in r.err + r.out + log for text in sensitive) or
                            attempts != [b"': [ '1' ]"] or
                            b"verbose audit error HttpErrorGeneral" not in log or b"silly audit report null" not in log):
                        raise AssertionError((c.args, r.err, log, d))
                    count += 1
    return count


def check_diagnostics(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="report-errors-", dir=dest))
    cases = list(samples())
    counts = Counter()
    pairs = [(c, serve(r)) for c, r in cases]
    for i, c, issues, a, b in online(npm, root, pairs, normalizer(npm, Audit)):
        dest = root / f"registry-{i}"
        reply = cases[i][1]
        if a[0] or b[0] or a[:2] != b[:2] or any(k not in ("stderr", LOG) for k, _, _ in issues):
            raise AssertionError((i, c.args, issues, dest))
        reqs = ast.literal_eval((dest / "js/http").read_text())
        if posts(reqs) != [P]:
            raise AssertionError((i, reqs, dest))
        host, = [h["host"] for method, _, h, _ in reqs if method == "POST"]
        streams = [("stderr", a[2], b[2])]
        if LOG in a[3]:
            if a[3][LOG][:2] != b[3][LOG][:2]:
                raise AssertionError((i, "log mode", dest))
            streams.append((LOG, a[3][LOG][2], b[3][LOG][2]))
        differences = {}
        for key, x, y in streams:
            first = parts(npm, c, "js", x, reply, host, key == LOG)
            last = parts(npm, c, "lean", y, reply, host, key == LOG)
            if first[:2] != last[:2]:
                raise AssertionError((i, c.args, key, first, last, dest))
            if first[-1] != last[-1]:
                differences[key] = (first[-1], last[-1])
        if differences:
            (dest / "interleaving").write_text(repr(differences))
        counts["different interleaving" if differences else "Node frames" if issues else "direct"] += 1
    if sum(counts.values()) != len(cases):
        raise AssertionError(counts)
    checks = private(npm, root / "privacy")
    print(f"Arborist report errors: {dict(counts)} and {checks} privacy controls at {root}.")
