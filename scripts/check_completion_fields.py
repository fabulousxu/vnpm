"""lib/commands/view.js completion and no package completion, including cache effects."""

import json

from check_cli import check_cases
from check_completion import candidate
from check_registry_cli import check_registry_cases


def local_field_cases():
    data = {"name":"p", "version":"1.0.0", "list":["a","b"], "custom":{"description":"x","more":1},
            "users":[{"name":"A"},{"name":"B","email":"test@example.invalid"}]}
    for raw in ["{}", json.dumps(data), json.dumps({**data,"optional":None}), "invalid"]:
        for key in [".", "./pkg", "file:./pkg", "./missing"]:
            for fragment in ["", "ver", "list[", "users.", "dist.", "_"]:
                yield candidate(["npm","view",key,fragment],
                                files={"project/package.json":raw, "project/pkg/package.json":raw})


def archive_field_cases():
    from check_archive import package_bytes
    from mock_registry import Reply

    for compressed in [True, False]:
        for pkg in [{"name":"t","version":"1.0.0","files":["a","b"]},
                    {"name":"@scope/p","version":"1.2.3","contributors":[{"name":"A"},{"name":"B"}]},
                    {"name":"p","version":"1.0.0","nullable":None}]:
            files = {"project/p.tgz":package_bytes(pkg, compressed, {})}
            for arg in ["./p.tgz","file:p.tgz","p.tgz"]:
                for fragment in ["","dist","contributors","versions["]:
                    yield candidate(["npm","view",arg,fragment], files=files), Reply()


def malformed_archives():
    from mock_registry import Reply

    for files in [{}, {"project/p.tgz":b""}, {"project/p.tgz":b"bad tar"}]:
        for arg in ["./p.tgz","file:p.tgz","p.tgz"]:
            for frag in ["","name","dist."]:
                yield candidate(["npm","view",arg,frag],files=files), Reply()


def registry_field_cases():
    from check_view import packument
    from mock_registry import Reply

    def reply(url, method, path, headers, body):
        name = path.strip("/").replace("%2f","/").replace("%2F","/")
        if name == "missing":
            return Reply({"error":"missing"},404)
        if name == "empty":
            return Reply({"name":"empty","versions":{},"dist-tags":{}})
        data = packument(name)
        for manifest in data["versions"].values():
            if name != "null":
                del manifest["nullable"]
            manifest["nested"] = [{"arr":[1,0]}, [1,{"v":1}], None, False]
            manifest["empty.obj"] = {"bad":1}
            manifest["features"] = {"":1,"_internal":2,"mode":"fast","深度":1}
        return Reply(data)

    for cmd in ["view","v","info","show"]:
        for spec in ["p", "p@1.2.0", "@scope/p", "p@npm:q", "missing", "empty", "null"]:
            for frag in ["", "d", "versions[", "features.", "nested", "maintainers."]:
                yield candidate(["npm",cmd,spec,frag]), reply


def document_cases():
    from mock_registry import Reply

    def doc(one, two, tags=None):
        return {"name":"x","dist-tags":tags if tags is not None else {"latest":"1.0.0","next":"2.0.0"},
                "versions":{"1.0.0":one,"2.0.0":two}}
    records = [
        doc({"stable":True},{"edge":True}), doc({"stable":1},{"edge":1},{}),
        doc({"version":"1.0.0","_omit":None,"ignore.this":None},{"edge":[None]}),
        doc({"title":"display","nested":{"x":None}},{"rows":[{"name":"n"},None,{}]}),
        doc("a💡",["v",1]), doc(None,{}), doc(0,False),
        {"dist-tags":{"latest":"invalid"},"versions":{"invalid":{"only":True}}},
        {"dist-tags":{"latest":"1.0.0"},"versions":{"invalid":{},"1.0.0":{"valid":1}}},
        {"dist-tags":{"latest":"v1.0.0"},"versions":{"v1.0.0":{"ok":1},"v2.01.0":{}}},
        {"dist-tags":{}, "versions":{"undefined":{"fallback":1}}},
        {"dist-tags":None, "versions":{"null":{"wrong":1}}},
        {"dist-tags":{"latest":None}, "versions":{"null":{"real":1}}},
        {"dist-tags":{"latest":0}, "versions":[{"first":1}]},
        {"dist-tags":{"latest":"0"}, "versions":[{"first":1},{"other":2}]},
        {"dist-tags":{"latest":"0"}, "versions":"a"},
        {"name":"x","versions":{"1.0.0":{}}}, {"versions":None},
    ]
    for record in records:
        for args in [[],["--tag=latest"],["--tag=next"],["--tag=missing"]]:
            for frag in ["","e","st"]:
                yield candidate(["npm",*args,"view","x@2.0.0",frag]), Reply(record)
    for reply in [Reply(doc({"k":1},{}),headers={"npm-notice":"fixture","cache-control":"no-store"}),
                  Reply({"error":"missing"},404,headers={"npm-notice":"missing","cache-control":"no-store"})]:
        yield candidate(["npm","view","x",""]), reply


def remote_field_cases(npm, binary, isolated_env):
    # Pacote FileFetcher.packument gets the integrity field from a cache
    # event. A no-store HTTP response does not supply a public digest.
    from check_registry_cli import pair
    from check_tarball import package_route
    from mock_registry import Registry, Reply, compare_results

    count = 0
    for stored in (True, False):
        route = package_route(store=stored)
        with Registry(route) as server:
            url = server.url + "p.tgz"
            for flags in [[], ["--allow-remote=none"], ["--allow-remote=all"], ["--allow-remote=root"],
                          ["--allow-remote=all", "--offline"], ["--allow-remote=all", "--tag=next"]]:
                for fragment in ["", "dist.", "funding", "versions["]:
                    case = candidate(["npm", *flags, "view", url, fragment])
                    a, b = pair("completion-archive", (f"remote-{count}", (case, route)),
                                npm, binary, isolated_env, shared_registry=server)
                    compare_results(f"remote completion {stored} {flags} {fragment}", a, b)
                    allowed = any(x in flags for x in ("--allow-remote=all", "--allow-remote=root"))
                    fetch = allowed and "--offline" not in flags
                    if len(a[4]) != int(fetch) or bool(a[1]) != (fetch and stored):
                        raise AssertionError((case, stored, a[:3], a[4]))
                    count += 1
    for reply in (Reply(b"invalid archive"), Reply({"error": "missing"}, 404)):
        with Registry(lambda *_: reply) as server:
            case = candidate(["npm", "info", "--allow-remote=all", server.url + "p.tgz", ""])
            a, b = pair("completion-archive", (f"remote-{count}", (case, reply)),
                        npm, binary, isolated_env, shared_registry=server)
            compare_results(f"remote completion {reply.status}", a, b)
            if a[0] or a[1] or len(a[4]) != 1 or (reply.status == 200) != (b"TAR_BAD_ARCHIVE" in a[2]):
                raise AssertionError((case, a[:3], a[4]))
            count += 1
    print(f"Remote completion: {count} HTTP, field, warning and cache comparisons match.")


def git_field_cases(npm, binary, isolated_env):
    from concurrent.futures import ThreadPoolExecutor
    from pathlib import Path
    import shlex
    import tempfile

    from check_cli import snapshot
    from check_git_remote import execute, plan, sessions, source_service
    from check_git_source import source
    from check_git_ssh import transport

    def run(protocol):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            base = Path(td)
            repo = base / "source"
            commits = source(repo, isolated_env(base))
            before = snapshot(repo)
            with source_service(base, protocol) as (server, cert, url):
                def compare(i, args, ref, frag, fetch):
                    case = candidate(["npm", *args, "view", url + ref, frag])
                    key = f"completion-{protocol}-{i}"

                    def call(lean):
                        extra, files = dict(case.env), {}
                        if protocol == "ssh":
                            extra.update(transport(server, lean))
                            files["home/.ssh/known_hosts"] = server.known_hosts()
                        return execute(npm, binary, isolated_env, server, cert, protocol, base / "work",
                                       key, shlex.join(case.args), lean, extra, files)

                    (a, left), (b, right) = call(False), call(True)
                    if protocol == "ssh":
                        expected = ["git-upload-pack '/source'"] * (2 if fetch else 0)
                        actual = left
                    elif protocol != "file":
                        expected = plan(protocol, ["source"]) if fetch else []
                        actual = sessions(protocol, left)
                    else:
                        expected = actual = []
                    if actual != expected or a[0] or a[1] or ("cache/_cacache" in a[3]) != fetch:
                        raise AssertionError((key, a[:3], actual, expected))
                    if "--offline" in args and protocol != "file":
                        # npm still clones. vnpm must not open a connection
                        # or create a cache when the user selects offline.
                        if right or b != denied:
                            raise AssertionError((key, b[:3], right))
                    elif a != b or left != right:
                        changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                        raise AssertionError((key, a[:3], b[:3], changed[:10], len(left), len(right)))
                    if ref.endswith("::bad:flag") and b"ignoring unknown key" not in a[2]:
                        raise AssertionError((key, "missing Git option notice"))
                    return b

                denied = compare("default", [], "#main", "", False)
                compare("none", ["--allow-git=none"], "#main", "name", False)
                compare("root", ["--allow-git=root"], "#HEAD::path:sub", "", True)
                compare("offline", ["--allow-git=all", "--offline"], "#v1.0.0", "dist", True)
                refs = ["", "#main", "#latest", "#HEAD~1", "#v1.0.0", "#semver:^1", "#path:sub",
                        "#" + commits[-1], "#" + commits[-1][:9], "#absent", "#main::path:nosub", "#main::bad:flag"]
                for i, ref in enumerate(refs):
                    compare(i, ["--ignore-scripts", "--allow-git=all"], ref, "bin", True)
                if protocol == "ssh" and server.results != [(0, b"")] * len(server.requests):
                    raise AssertionError(server.results)
                if snapshot(repo) != before:
                    raise AssertionError((protocol, "completion changed the source"))
                return len(refs) + 4

    with ThreadPoolExecutor(5) as pool:
        counts = list(pool.map(run, ["file", "git", "http", "https", "ssh"]))
    if counts != [16] * 5:
        raise AssertionError(counts)
    print("Git completion: 76 exact pairs and 4 offline differences verified.")


def check_completion_fields(npm, binary, isolated_env):
    check_cases("Local completion fields", list(local_field_cases()), npm, binary, isolated_env)
    archives = [*archive_field_cases(), *malformed_archives()]
    check_registry_cases("completion-archive", archives, npm, binary, isolated_env)
    docs = [*registry_field_cases(), *document_cases()]
    check_registry_cases("completion-fields", docs, npm, binary, isolated_env)
    remote_field_cases(npm, binary, isolated_env)
    git_field_cases(npm, binary, isolated_env)
