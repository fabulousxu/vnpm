"""npm test/lib/commands/version.js and workspaces/libnpmversion/test."""

from check_cli import Case
from check_pkg import project, workspaces


def list_cases():
    # no args, failure reading package.json, --json option, too many args.
    pkg = project({"name": "test-version-no-args", "version": "3.2.1"})
    cases = [Case(args, files=pkg) for args in [
        "version", "--versions", "version --json", "version --color=always", "version --parseable",
        "--versions --json", "version --global", "version -s", "version --unknown", "version --usage",
        "version --usage --versions", "version --versions --no-versions", "--versions install foo",
        "version a b", "version a b --json", "version a b --workspaces", "version -w missing",
        "version --workspaces --global", "version --prefix=./missing", "version --force --json",
    ]]
    for suffix in ["", " --json"]:
        args = "version" + suffix
        cases.extend([Case(args), Case(args, dirs=("project/package.json",)),
                      Case(args, "project/nested", files=pkg)])
        for raw in ["{", "", "null", '"str"', "[]", "\ufeff" + pkg["project/package.json"]]:
            cases.append(Case(args, files={"project/package.json": raw}))
        for name, version in [("npm", "0.0.1"), ("node", 42), ("__proto__", "x"),
                              ("@scope/lib", "1.0.0"), ("23", 1), ("", "1"), (None, "1"),
                              ("foo", ""), ("foo", False), ("foo", {"a": [2]}), ([1, 2], [1, 2])]:
            cases.append(Case(args, files=project({"name": name, "version": version})))
        # all / single workspace and workspace with missing name or version
        ws = workspaces()
        ws["project/pkgs/c/package.json"] = '{"version":"4.0.0"}'
        ws["project/other/x/package.json"] = '{"name":"xx","version":"2.3.4"}'
        for options in ["--workspaces", "-w aa", "-w xx -w aa", "-w @scope/b",
                        "--workspaces --include-workspace-root", "--workspace=pkgs", "-w none"]:
            cases.append(Case(args + " " + options, files=ws))
        cases.append(Case(args, "project/pkgs/a", files=ws))
    return cases
