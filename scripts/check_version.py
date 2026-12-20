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


def change_cases():
    # libnpmversion/test/version.js "not a git dir", "covers lockfile with packages['']"
    # and commands/version.js "no workspaces-update".
    import json
    opts = " --no-git-tag-version --ignore-scripts"
    current = {"name": "@scope/demo", "_id": "@scope/demo@1.2.3", "version": "1.2.3",
               "unknown": {"kept": 10}, "scripts": {"preversion": "exit 83", "postversion": "exit 84"}}
    cases = [Case("version " + op + opts, files=project(current)) for op in [
        "major", "minor", "patch", "pre", "premajor", "preminor", "prepatch", "prerelease",
        "prerelease --preid beta", "pre --preid=rc.2", "prepatch --preid=a..b", "release",
        "1.2.3", "1.2.3 --json", "v1.2.3+build", "1.2.3 --allow-same-version", "v3.1.9+build",
        "=v1.0.0", "01.02.003beta", "0.1.2-rc.1", "2.3.4 --json", "major --tag-version-prefix=",
        "patch --tag-version-prefix=rel-v", "minor --force", "major --no-save", "minor --dry-run",
        "v1", "not-valid", "bad --json", "not-valid -s", "major -s", "patch --prefix=missing",
    ]]
    for raw in ["{}", "null", "[]", "false", "42", '"str"', "[1, 2]", "{", "", "invalid",
                '{"version":42}', '{"version":false}', '{"version":""}', '{"version":"bad"}',
                '{"version":"1.0.0-beta.1+foo"}', '{"version":"v1.0.1+build"}', '{"version":"01.1.0"}',
                '\ufeff{"version":"0.0.9"}', json.dumps(current, indent=3).replace("\n", "\r\n")]:
        for command in ["patch", "2.1.0 --json"]:
            cases.append(Case("version " + command + opts, files={"project/package.json": raw}))
    for suffix in ["", " --json"]:
        args = "version patch" + suffix + opts
        cases.extend([Case(args), Case(args, dirs=("project/package.json",))])
    for lock in ["{", "null", "{}", "[]", '"x"', '{"name":"demo","_id":"x","lockfileVersion":1}',
                 '{"version":"1.2.3","packages":{}}', '{"packages":{"":{"name":"x","_id":"x@1"}}}',
                 '{"packages":{"":null,"node_modules/lib":{"version":"1.0.0"}}}',
                 '{"_id":"x","version":"1.2.3","packages":{"":{"version":"1"},"foo":{"v":"22"}}}',
                 '{\r\n\t"lockfileVersion": 3,\r\n\t"version": "1.2.3"\r\n}\r\n']:
        cases.append(Case("version patch" + opts, files={**project(current),
                          "project/package-lock.json": lock, "project/npm-shrinkwrap.json": lock}))
    ws = workspaces()
    for command in ["--workspaces patch", "-w aa minor", "-w aa -w xx major", "-w unknown patch",
                    "--workspaces 1.1.1 --json", "--workspaces bad --json",
                    "patch --include-workspace-root --workspaces"]:
        cases.append(Case("version " + command + opts + " --no-workspaces-update", files=ws))
    partial = {**ws, "project/pkgs/b/package.json": '{"name":"@scope/b","version":"2.0.0"}'}
    cases.append(Case("version --workspaces 2.0.0 --no-workspaces-update" + opts, files=partial))
    cases.append(Case("version patch --no-workspaces-update" + opts, "project/pkgs/a", files=ws))
    return cases
