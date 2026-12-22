"""Controlled local lifecycle events only. No dependency installation or network."""

import json
from check_data import check_values
from check_cli import Case
from check_pkg import project, workspaces


def version_hooks():
    # libnpmversion/test/version.js. Test the observable states at all three events.
    events = ["preversion", "version", "postversion"]
    record = ('printf "%s %s %s %s\\n" "$npm_lifecycle_event" "$npm_package_version" '
              '"$npm_old_version" "$npm_new_version" >> trace; cat package.json >> trace; '
              'cat package-lock.json >> trace; echo event:$npm_lifecycle_event; echo stderr >&2')
    package = {"name": "@team/demo", "version": "1.0.0", "config": {"x": [False, "abc", 3]},
               "engines": {"node": ">=18"}, "bin": {"test": "test.js"}, "_id": "demo@1.0.0"}

    def make(scripts, args="", operation="patch", env=None, rc=None):
        files = {**project({**package, "scripts": scripts}),
                 "project/package-lock.json": '{"version":"1.0.0","packages":{"":{}}}'}
        if rc:
            files["project/.npmrc"] = rc
        return Case("version --no-git-tag-version " + operation + " " + args,
                    files=files, env=env or {})

    all_hooks = dict.fromkeys(events, record)
    cases = [make(all_hooks, flag) for flag in [
        "", "--json", "--silent", "--loglevel=warn", "--loglevel=error", "--ignore-scripts",
        "--heading=demo", "--color=always", "--force", "--script-shell=/bin/bash", "--dry-run",
    ]]
    cases += [make(all_hooks, operation=operation) for operation in [
        "1.0.0", "bad", "1.0.0 --allow-same-version", "premajor --preid=rc", "2.4.1+build"]]
    for event in events:
        for flag in ["", "--json", "--silent", "--color=always", "--ignore-scripts"]:
            cases.append(make({**all_hooks, event: record + "; exit 12"}, flag))
        for value in [False, 1, "", "  ", {}, ["x"], "echo a\necho b", "exit 77"]:
            cases.append(make({event: value}, "--json"))
        cases.append(make({event: "echo test"}, "--script-shell=missing-vnpm-shell --json"))
    keys = [
        "HOME", "NODE", "COLOR", "EDITOR", "INIT_CWD", "NODE_OPTIONS", "NODE_ENV", "PATH",
        "npm_config_node_gyp", "npm_config_user_agent", "npm_config_npm_version",
        "npm_config_prefix", "npm_config_local_prefix", "npm_config_global_prefix",
        "npm_config_scope", "npm_config_fund", "npm_config_include", "npm_config_omit",
        "npm_config_audit", "npm_config_json", "npm_config_git_tag_version", "npm_config_preid",
        "npm_command", "npm_lifecycle_event", "npm_lifecycle_script", "npm_node_execpath",
        "npm_package_json", "npm_package_name", "npm_package_version", "npm_package_engines_node",
        "npm_package_bin_test", "npm_package_config_x_0", "npm_package_config_x_1",
        "npm_package_config_x_2", "npm_package_scripts_version", "npm_package__id",
    ]
    inspect = 'test -x "$npm_execpath" || exit 8; printf "%s\\n" ' + " ".join(
        '"${' + key + '-<absent>}"' for key in keys)
    for flag in ["", "--json --no-audit --no-fund", "--node-options=--no-warnings", "--scope=foo",
                 "--omit=dev --include=prod", "--omit=peer --omit=optional", "--no-progress",
                 "--user-agent=check/{NODE-version}/{arch}/{ci}", "--editor=code",
                 "--user-agent={{nOdE-VeRsion}/{arch}{ArcH}/{{ci}}",
                 "--user-agent={npm-version}:{workspaces}:{ci}:{platform}:{missing}",
                 "--user-agent=中文/{{ci}/{unfinished", "--user-agent={CI}{cI}{C}I",
                 "--color=always", "--preid=abc", "--node-gyp=alternate"]:
        cases.append(make({"version": inspect}, flag))
    cases.append(make({"version": inspect}, env={"NODE_ENV": "production", "EDITOR": "vi"}))
    cases.append(make({"version": inspect}, rc="audit=false\nscope=project\n"))
    ws = workspaces()
    ws["project/pkgs/a/package.json"] = json.dumps({**package, "name": "aa", "scripts": {"version": inspect}})
    for args in ["--workspaces", "-w aa", "--workspaces --json"]:
        cases.append(Case("version minor --no-workspaces-update --no-git-tag-version " + args, files=ws))
    return cases


def check_script_data(npm, env, binary):
    from itertools import product
    alphabet = "a' $&`\\\t\n"
    args = [chr(code) for code in range(1, 128)] + ["", "中文", "a'b", "x;y"]
    for length in range(2, 5):
        args.extend("".join(pair) for pair in product(alphabet, repeat=length))
    check_values(npm, env, binary, "shellQuote", args, """
      const {sh} = require('@npmcli/promise-spawn/lib/escape.js')
      console.log(JSON.stringify(inputs.map(s => sh(s))))
    """)
    packages = [
        {}, {"name": "demo", "version": "1.2.3", "scripts": {"test": "x"}},
        {"name": "@scope/foo", "config": {"name": "mine", "x": [1, 2, False, None]}},
        {"config": {"a": {"b": 2}, "a_b": True}, "bin": {"@scope/a": "./bin.js"}},
        {"config": {"a": ["各", [{"n": "2"}], "x"]}, "engines": {"node": "^22"}},
        {"name": "", "version": None, "bin": "foo", "unknown": "ignored"},
        {"bin": [False, None, 5], "other": 123}, {"engines": False, "config": ["string"]},
    ]
    cases = []
    for pkg, path, dirs, bins in product(
            packages, [{}, {"PATH": "/abc:/abc:/def"}, {"Path": "/bin:/usr/bin", "PATH": "/bin:/abc"},
                       {"PATH": "", "Path": "."}], ["/", "/a", "/a/b/c"], [[], ["/extra", "/tmp/local"]]):
        cases.append(json.dumps({"pkg": pkg, "root": str(npm), "dir": dirs, "bins": bins,
                                 "env": {**path, "keep": "me", "npm_package_name": "old"}}))
    check_values(npm, env, binary, "scriptEnv", cases, """
      const packageEnvs = require('@npmcli/run-script/lib/package-envs.js')
      const setPATH = require('@npmcli/run-script/lib/set-path.js')
      const path = require('node:path')
      const gyp = require.resolve('node-gyp/bin/node-gyp.js')
      console.log(JSON.stringify(inputs.map(row => {
        const {pkg,dir,bins,env} = JSON.parse(row)
        return setPATH(dir,bins,{...env,...packageEnvs(pkg),npm_package_json:path.resolve(dir, 'package.json'),
          npm_lifecycle_event:'test', npm_lifecycle_script:'echo hi',npm_config_node_gyp:gyp})
      })))
    """)
