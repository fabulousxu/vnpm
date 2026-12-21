"""Arborist.audit diagnostics for virtual and ideal dependency graphs."""

import ast
from base64 import b64encode
from collections import Counter
from hashlib import sha512
from itertools import product
from pathlib import Path
import tempfile

from check_arborist_advisories import STYLES, ANSI
from check_arborist_diagnostics import stack
from check_arborist_ideal import SIMPLE, INSTALLED, online
from check_arborist_log import LOG, normalizer, Transfer
from check_arborist_quick import posts, P
from check_audit_bulk import trees, project, workspace, ROOT
from check_audit_cli import advisory, pack, route as feed
from check_cli import Case
from check_fetch import normalize_cache
from check_install_registry import lock
from check_quick_audit import serve, Reply, BULK
from mock_registry import Registry
from reference import BIN
from tree_doctor import compare, run


class Review(Transfer):
    def validate(self):
        super().validate()
        t = self.times
        if b"audit" in t:
            total = sum(t.get(k, 0) for k in (b"idealTree", b"auditReport:init", b"auditReport:getReport"))
            if not total <= t[b"audit"] <= t.get(b"bin:audit:script", self.result.wall):
                raise AssertionError(("audit timing", t))
            for name, ns in t.items():
                if name.startswith(b"metavuln:") and ns > t[b"auditReport:init"]:
                    raise AssertionError(("advisory timing", t))


def direct(fix=""):
    for data, flags in (({}, ""), (SIMPLE, ""), (INSTALLED, ""), (lock(), ""), (lock(), "--no-audit"),
                        (lock(), "--no-package-lock"), (SIMPLE, "--no-package-lock"),
                        (INSTALLED, "--no-package-lock"), (lock(), "--no-package-lock --package-lock-only"),
                        (lock(), "--global"), (lock(), "--offline"), (lock(), "--dry-run"),
                        (lock(), "--save"), (lock(), "--save-hidden"), (lock(), "--no-workspaces-enabled"),
                        (lock(), "--omit=dev"), (lock(), "--workspaces=missing")):
        for style in (*STYLES[:3], "--quiet", STYLES[4], STYLES[5]):
            c = Case(f"audit {fix} --ignore-scripts --max-sockets=1 {style} {flags}", files=data)
            yield c, serve(Reply()), None


def reports():
    for flags in ("", "--no-audit", "--save", "--no-package-lock"):
        for reply in (Reply({"p": [advisory()]}), Reply({"p": []}), Reply({"p": [advisory(versions=">9")]}),
                      Reply({"p": [advisory(), advisory(18, "1.0.0")]}), Reply({"error": "invalid"}, 503),
                      Reply(b"bad json")):
            for style in (*STYLES[:3], "--quiet", STYLES[4], STYLES[5]):
                c = Case(f"audit --ignore-scripts --max-sockets=1 {style} {flags}", files=lock())
                yield c, serve(reply), reply


def inventories():
    for data in trees():
        for style in (STYLES[0], STYLES[2], "--quiet", STYLES[7]):
            yield Case(f"audit {style}", files=data), feed({}), None
    for op in ("", "--workspaces=a", "--workspaces=@s/b", "--workspaces=missing",
               "--workspaces=a --workspaces=@s/b", "-w=a --include-workspace-root",
               "--workspaces-enabled=false", "--workspaces=a --no-workspaces-enabled"):
        for style in (STYLES[0], "--loglevel=info", "--quiet", STYLES[6]):
            yield Case(f"audit {style} {op}", files=workspace()), feed({}), None


def findings():
    for style in ("--loglevel=info", STYLES[1], "--quiet", STYLES[5] + " --colors", STYLES[0]):
        for span in ("1.0.0", "*", "<1.1.0", "2.x", "<0"):
            reply = feed({"p": [advisory(42, span)]})
            for spec in ("1", "1.0.0", "*"):
                nodes = {"": {**ROOT, "dependencies": {"p": spec}}, "node_modules/p": {"version": "1.0.0"}}
                yield Case(f"audit {style}", files=project(nodes)), reply, None
            for op in ("", "--workspaces=a", "--workspaces=@s/b"):
                yield Case(f"audit {style} {op}", files=workspace()), reply, None
        for alias in ("p", "@scope/pkg"):
            data = project({"": {**ROOT, "dependencies": {"renamed": "npm:" + alias + "@1"}},
                            "node_modules/renamed": {"version": "1.0.0", "name": alias}})
            yield Case(f"audit {style}", files=data), feed({alias: [advisory()]}), None


def nested():
    for spec, bundle, outer in product(("^1", "^2", "1.0.0", "*", "file:../p"), (True, False), ("1", "*", "1.0.0")):
        tree = {"": {**ROOT, "dependencies": {"q": outer}}, "node_modules/p": {"version": "1.0.0"},
                "node_modules/q": {"version": "1.0.0", "dependencies": {"p": spec}}}

        def parent(v, spec=spec, bundle=bundle):
            declaration = {"dependencies": {"p": spec}, **({"bundleDependencies": ["p"]} if bundle else {})}
            return declaration if v != "2.0.0" else {}

        for flags in ("--loglevel=info", STYLES[0], STYLES[5] + " --colors"):
            docs = {"q": pack("q", dep=parent)}
            yield Case("audit " + flags, files=project(tree)), feed(packs=docs), None
    for flags in ("--loglevel=info", STYLES[0], STYLES[5] + " --colors", STYLES[2]):
        for cycle in (True, False):
            nodes = {"": {**ROOT, "dependencies": {"r": "1"}}}
            edges = {"r": {"q": "1.0.0"}, "q": {"p": "1.0.0"}, "p": {"r": "1.0.0"} if cycle else {}}
            for name, dependencies in edges.items():
                nodes["node_modules/" + name] = {"version": "1.0.0", "dependencies": dependencies}
            docs = {n: pack(n, dep=lambda v: {"dependencies": edges[n]} if v == "1.0.0" else {}) for n in edges}
            yield Case("audit --max-sockets=1 " + flags, files=project(nodes)), feed(packs=docs), None
        for info in (pack("q", []), Reply({}, 404), pack("q")):
            nodes = {"": {**ROOT, "dependencies": {"q": "1"}}, "node_modules/p": {"version": "1.0.0"},
                     "node_modules/q": {"version": "1.0.0", "dependencies": {"p": "1.0.0"}}}
            yield Case("audit " + flags, files=project(nodes)), feed(packs={"q": info}), None


def failure_frames(npm, code, color):
    arb = npm / "workspaces/arborist"
    lib = arb / "lib/arborist"
    if code == "EAUDITGLOBAL":
        frames = [f"    at Arborist.audit ({lib}/index.js:256:9)",
                  f"    at module.exports ({arb}/bin/audit.js:37:6)",
                  f"    at commands.<computed> [as audit] ({arb}/bin/index.js:78:12)",
                  f"    at Object.<anonymous> ({arb}/bin/index.js:108:24)"]
        for name, pos in (("Module._compile", "1929:14"), ("Object..js", "2060:10"),
                          ("Module.load", "1651:32"), ("Module._load", "1443:12"),
                          ("wrapModuleLoad", "261:19"), ("Module.executeUserEntryPoint [as runMain]", "154:5")):
            source = "modules/run_main" if pos == "154:5" else "modules/cjs/loader"
            frame = f"    at {name} (node:internal/{source}:{pos})"
            frames.append("\x1b[90m" + frame + "\x1b[39m" if color else frame)
        return frames
    if code == "ENOLOCK":
        frames = [f"    at Arborist.loadVirtual ({lib}/load-virtual.js:42:18)"]
    elif code == "EMISSINGTARGET":
        frames = [f"    at #resolveLinks ({lib}/load-virtual.js:179:21)",
                  f"    at #loadFromShrinkwrap ({lib}/load-virtual.js:87:29)",
                  f"    at Arborist.loadVirtual ({lib}/load-virtual.js:55:35)"]
    else:
        raise AssertionError(code)
    return frames + [f"    at async Arborist.audit ({lib}/index.js:273:14)"]


def failure(npm, raw, code, color, logfile=False):
    level = "\x1b[35merror\x1b[39m" if color else "error"
    for prefix in [f"<pid> {level} "] + ([] if logfile else [""]):
        frames = failure_frames(npm, code, color and bool(prefix))
        block = ("".join("\n" + prefix + f for f in frames) + " {\n").encode()
        if raw.count(block) != 1:
            raise AssertionError((code, block, raw))
        raw = raw.replace(block, b" {\n")
    return raw


def two_advisories(data):
    """The calculator starts two calculations sharing one document.
    Compare all spans and require causal order on both branches."""
    rows = data.splitlines(keepends=True)
    plain = [ANSI.sub(b"", row) for row in rows]
    indices = []

    def once(name):
        line = b"<pid> info timeEnd " + name + b" <time>s\n"
        if plain.count(line) != 1:
            raise AssertionError((name, plain))
        return plain.index(line)

    packument = once(b"metavuln:packument:p")
    begin = once(b"auditReport:getReport")
    end = once(b"auditReport:init")
    for n in (b"17", b"18"):
        key = b64encode(sha512(b'["p",' + n + b"]").digest())
        read = once(b"metavuln:cache:get:security-advisory:p:" + key)
        load = once(b"metavuln:load:security-advisory:p:" + n)
        write = once(b"metavuln:cache:put:security-advisory:p:" + key)
        total = once(b"metavuln:calculate:security-advisory:p:" + n)
        if not begin < read < load < write < total < end or not begin < packument < load:
            raise AssertionError(("incorrect summary order", plain))
        indices.extend([read, load, write, total])
    return [r for i, r in enumerate(rows) if i not in indices], [rows[i] for i in indices], indices


def compare_errors(npm, c, a, b, code):
    if a[:2] != (1, b"") or b[:2] != (1, b""):
        raise AssertionError((c.args, code, a[:3], b[:3]))
    err = failure(npm, a[2], code, "--colors" in c.args)
    if err.count(code.encode()) != 2:
        raise AssertionError((code, err))
    files = a[3].copy()
    if LOG in files:
        k, mode, raw = files[LOG]
        files[LOG] = k, mode, failure(npm, raw, code, False, True)
    issues = compare((a[0], a[1], err, files), b)
    if issues:
        raise AssertionError((c.args, issues))


def check_sample(npm, c, issues, a, b, reply, dest):
    js, lean = [ast.literal_eval((dest / name / "http").read_text()) for name in ("js", "lean")]
    if js != lean or any(r[0] not in ("GET", "POST") for r in js):
        raise AssertionError((c.args, js, lean))
    if ("--no-audit" in c.args and posts(js)) or ("--offline" in c.args and js):
        raise AssertionError((c.args, js))
    if a[0] or b[0]:
        if js:
            raise AssertionError((c.args, js))
        code = "EAUDITGLOBAL" if "--global" in c.args else (
            "EMISSINGTARGET" if b"EMISSINGTARGET" in a[2] else "ENOLOCK")
        compare_errors(npm, c, a, b, code)
        return code
    if a[1] != b"done in <time>s\n" or any(k != "stderr" for k, _, _ in issues):
        raise AssertionError((c.args, issues, a[1], b[1], dest))
    if reply and "--no-audit" not in c.args:
        if posts(js) != [P]:
            raise AssertionError((c.args, js))
        if (reply.status == 503 or isinstance(reply.body, bytes)) and (
                "--loglevel=silly" in c.args or "--loglevel=verbose" in c.args):
            block = stack(npm, reply, "--colors" in c.args, explicit=True)
            if a[2].count(block) != 1 or a[2].replace(block, b" {\n") != b[2]:
                raise AssertionError((c.args, block, a[2], b[2], dest))
            return "rejection"
        if (isinstance(reply.body, dict) and len(reply.body.get("p", [])) == 2 and
                "--loglevel=silly" in c.args and "--no-timing" not in c.args):
            left, right = two_advisories(a[2]), two_advisories(b[2])
            if left[:2] != right[:2] or (left[2] != right[2]) != bool(issues):
                raise AssertionError((c.args, left, right, dest))
            (dest / "interleaving").write_text(repr((left[2], right[2])))
            return "two calculations"
    if issues:
        raise AssertionError((c.args, issues, dest))
    return "direct"


def malformed_frames(npm, kind):
    calc = npm / "node_modules/@npmcli/metavuln-calculator/lib"
    src = npm / "workspaces/arborist/lib"
    cases = {
        "iterable": [],
        "null": [f"Calculator.calculate ({calc}/index.js:40:51)"],
        "scalar": [f"new Advisory ({calc}/advisory.js:26:19)", f"[calculate] ({calc}/index.js:53:22)",
                   f"Calculator.calculate ({calc}/index.js:45:31)"],
    }
    init = "119:30" if kind == "iterable" else "120:39"
    return cases[kind] + [f"#init ({src}/audit-report.js:{init})", f"AuditReport.run ({src}/audit-report.js:104:23)",
                          f"async Arborist.audit ({src}/arborist/index.js:286:24)"]


def malformed(npm, root):
    bodies = {"iterable": ({"p": None}, {"p": 1}, {"p": {}}, [1]), "null": ({"p": [None]},),
              "scalar": ({"error": "not ready"}, {"p": [True]}, {"p": [42]}, {"p": ["word"]}, {"p": "abc"},
                         {"p": [False]}, {"p": [-1.5]}),
              "ok": (None, [], {"p": [{}]}, {"p": [{"id": 1}]}, {"p": ""}, {"p": [[]]}),
              "foreign": ({"unknown": [advisory()]},)}
    cases, kinds = [], []
    for kind, values in bodies.items():
        for obj in values:
            for level in ("--loglevel=silly", "--loglevel=verbose", "--quiet"):
                result = feed(obj) if obj is not None else serve(Reply(None))
                cases.append((Case(f"audit {level}", files=project()), result))
                kinds.append(kind)
    for i, c, issues, a, b in online(npm, root, cases, normalizer(npm, Review)):
        tag = kinds[i]
        dest = root / f"registry-{i}"
        js, lean = [ast.literal_eval((dest / name / "http").read_text()) for name in ("js", "lean")]
        if posts(js) != [P] or js[:1] != lean[:1]:
            raise AssertionError((i, js, lean))
        if tag == "foreign":
            if (a[:2] != (0, b"done in <time>s\n") or b[:2] != (1, b"") or b"EAUDIT" not in b[2] or
                    [r[:2] for r in js] != [("POST", BULK), ("GET", "/unknown")] or js[:1] != lean or
                    any("_cacache/" in k for k in b[3]) or not any("_cacache/" in k for k in a[3])):
                raise AssertionError((i, js, lean, a[:3], b[:3]))
        elif tag == "ok":
            if issues or a[:2] != (0, b"done in <time>s\n"):
                raise AssertionError((c.args, i, issues, a[:3], dest))
        else:
            if (js != lean or len(lean) != 1 or a[:2] != (1, b"") or a[3] != b[3] or
                    a[2].count(b"TypeError: ") != 2):
                raise AssertionError((tag, c.args, issues, js, lean))
            err = a[2]
            for prefix in (b"<pid> error ", b""):
                block = b"".join(b"\n" + prefix + b"    at " + f.encode() for f in malformed_frames(npm, tag))
                if err.count(block) != 1:
                    raise AssertionError((i, block, err))
                err = err.replace(block, b"")
            if compare((a[0], a[1], err, a[3]), b):
                raise AssertionError((c.args, tag, i, err, b[:3], dest))
    return len(cases)


def destinations(npm, root):
    count = 0
    js = ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]
    with Registry(feed()) as origin, Registry(lambda *_: Reply({"p": [advisory()]})) as reports, \
            tempfile.TemporaryDirectory(dir=npm.parent) as td:
        ports = [origin.server.server_port, reports.server.server_port]
        for path in ("", "sub/"):
            for opt in ("", "--no-audit", "--dry-run", "--offline", "--no-audit --no-audit",
                        "--no-audit --audit", "--audit --no-audit", "--audit --audit"):
                c = Case(f"audit --quiet --registry={origin.url} --audit-registry={reports.url}{path} "
                         f"--fetch-retries=0 {opt}", files=project())
                outputs = []
                mixed = "--no-audit" in opt and " " in opt
                for tag, cli in (("js", js), ("lean", [BIN / "vnpm-arborist"])):
                    start, begin = len(origin.requests), len(reports.requests)
                    raw = run(c, Path(td) / "case", cli, ports)
                    dest = root / str(count) / tag
                    raw.archive(dest)
                    get, post = origin.requests[start:], reports.requests[begin:]
                    (dest / "http").write_text(repr((get, post)))
                    expected = opt not in ("--no-audit", "--offline") and (tag == "js" or not mixed)
                    if ([r[:2] for r in get] != ([("GET", "/p")] if expected else []) or
                            [r[:2] for r in post] != ([("POST", "/" + path + BULK.lstrip("/"))] if expected else []) or
                            posts(post) != ([P] if expected else [])):
                        raise AssertionError((c.args, tag, get, post))
                    rc, out, err, files = Review(raw).normalize()
                    if (rc, out, err) != (0, b"done in <time>s\n", b""):
                        raise AssertionError((c.args, tag, rc, out, err))
                    files = normalize_cache(files, dest / "index", raw.start // 10**6, raw.end // 10**6, audit=True)
                    if any("_cacache/" in k for k in files) != expected:
                        raise AssertionError((c.args, files))
                    outputs.append((files, get, post))
                if not mixed and outputs[0] != outputs[1]:
                    raise AssertionError((c.args, outputs))
                count += 1
        for mixed in ({"p": [advisory()], "other": [advisory(16)]},
                      {"other": [advisory(16)], "p": [advisory()]},
                      {"bad\nname": [advisory(16)]}, {"password": [{"token": "FIXTURE-NOT-SHOWN"}]}):
            with Registry(feed(mixed)) as server:
                c = Case(f"audit --loglevel=silly --registry={server.url} --fetch-retries=0", files=project())
                result = run(c, Path(td) / "case", [BIN / "vnpm-arborist"], [server.server.server_port])
                result.archive(root / str(count) / "lean")
                if (result.status != 1 or result.out or b"EAUDIT" not in result.err or len(server.requests) != 1 or
                        posts(server.requests) != [P] or b"FIXTURE-NOT-SHOWN" in result.err or
                        any("_cacache/" in k for k in result.files)):
                    raise AssertionError((c.args, mixed, result.err, server.requests))
                count += 1
    return count


def check_audit(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="audit-read-", dir=parent))
    samples = [*direct(), *reports(), *inventories(), *findings(), *nested()]
    pairs = [(c, route) for c, route, _ in samples]
    counts = Counter()
    for i, c, issues, a, b in online(npm, root, pairs, normalizer(npm, Review)):
        outcome = check_sample(npm, c, issues, a, b, samples[i][2], root / f"registry-{i}")
        counts[outcome] += 1
    if counts != {"direct": 546, "ENOLOCK": 22, "EAUDITGLOBAL": 6, "EMISSINGTARGET": 4,
                  "two calculations": 6, "rejection": 24} or sum(counts.values()) != len(samples):
        raise AssertionError(counts)
    errors = malformed(npm, root / "errors")
    targets = destinations(npm, root / "targets")
    print(f"Standalone Arborist audit: {dict(counts)}, {errors} abnormal bodies and {targets} policy probes at {root}.")
