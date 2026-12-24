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


def check_completion_fields(npm, binary, isolated_env):
    check_cases("Local completion fields", list(local_field_cases()), npm, binary, isolated_env)
    archives = [*archive_field_cases(), *malformed_archives()]
    check_registry_cases("completion-archive", archives, npm, binary, isolated_env)
    docs = [*registry_field_cases(), *document_cases()]
    check_registry_cases("completion-fields", docs, npm, binary, isolated_env)
