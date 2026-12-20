"""Controlled classic init cases, test/lib/commands/init.js and init-package-json."""

import json

from check_cli import Case


def init_cases():
    # 'classic npm init -y', 'init-private', defaults and explicit false.
    cases = [Case(cmd) for cmd in [
        "init -y", "init --yes", "init --force", "init -y --json", "init -y --silent",
        "init -y -g", "init -y --prefix other", "init -y --scope=tools", "init -y --scope=@a",
        "init -y --init-private", "init --yes --no-init-private", "init -y --init-private=false",
        "init -y --init-author-name='A B' --init-author-email=a@example.test",
        "init -y --init-author-email=a@example.test --init-author-url=https://example.test",
        "init -y --init-author-name=Test --init-author-url=https://a.test --init-license=MIT",
        "init -y --init-type=module --init-version=0.0.1 --init-license=ISC",
        "init -y --init-version=notaversion", "init -y --init-type=custom",
        "init -y --init-version=v1.2.3+build", "init -y --init-module=missing",
        "init -y --ignore-scripts", "create -y", "innit -y", "init --yes --dry-run"]]
    cases += [Case("init -y", cwd="parent/" + name) for name in [
        "node-Some-Lib.js", "node-An   App-js", "Bad@Name", ".hidden", "_test", "fs",
        "node_modules", "UPPER", "a.b", "favicon.ico", "中文", "node-"]]
    cases += [Case("init -y", files={"project/.npmrc": rc}) for rc in [
        "init-private=true\ninit-license=MIT\n", "init-private=false\n", "init-version=2.3.4\n",
        "init.author.name=Old\ninit-author-name=New\ninit.author.email=old@example.test\n",
        "init.license=ISC\ninit-license=MIT\n", "scope=cli\ninit-type=module\n"]]
    cases.append(Case("init", env={"npm_config_yes": "true", "npm_config_init_private": "true"}))
    for pkg in [
        {}, {"name": "a", "version": "1.2.3", "custom": 42}, {"name": "@foo/pkg", "private": False},
        {"name": "node-Big   App.js", "main": "lib/foo.js", "extra": ["one", None]},
        {"name": "invalid/name"}, {"name": 42}, {"name": "foo", "version": "bad", "x": 1},
        {"version": "01.02.03", "name": "UPPER", "license": "Apache-2.0", "type": "module"},
        {"version": "v1.2.3+build", "_id": "old", "scripts": {}}, {"private": True, "name": "app"},
        {"private": None, "description": "exists", "main": "main.js", "keywords": ["a", "b"]},
        {"keywords": "one, two, three", "files": ["a", False, "b"], "man": "foo.1"},
        {"scripts": {"invalid": 42, "test": "node_modules/.bin/mocha", "lint": "eslint"}},
        {"description": 5, "modules": {"x": "y"}, "keywords": ["x", 2, "", "y"]},
        {"author": {"name": "Test", "mail": "a@x.test", "web": "https://example.test"}},
        {"author": "A <a@example.test> (https://a.test)", "contributors": ["A", "B <b@test.org>"]},
        {"license": "ISC", "author": "", "funding": "https://a.test"},
        {"author": {"email": "a@test.org"}, "readme": "# Title\n\nDesc\n\nMore", "gitHead": "old"},
        {"_from": "a", "bin": {"a": "./bin/cli.js"}, "overrides": {"a": "2"}},
        {"devDependencies": {"dep": "1"}, "dependencies": {"a": "2", "b": "3"},
         "optionalDependencies": {"b": "3"}, "bundledDependencies": ["q", "a"]},
        {"dependencies": {}, "bundleDependencies": True}, {"overrides": []}, {"main": 1},
        {"homepage": "example.test", "bugs": "a@b.test"}, {"bugs": {"web": "https://a.test"}},
        {"repository": "user/repo"}, {"repository": "gitlab:org/project"},
        {"repository": "git://github.com/org/proj.git#main"}, {"repository": "sourcehut:~name/pkg"},
        {"repository": "https://bitbucket.org/org/project"}, {"repository": "gist:abcd"},
        {"repository": {"type": "git", "url": "https://example.test/org/project"}},
        [], [1, 2], None, "str", False, 17]:
        cases.append(Case("init -y", files={"project/package.json": json.dumps(pkg)}))
    for arg in ["--init-private", "--no-init-private", "--scope=@new", "--init-license=MIT"]:
        for flag in ["true", "false"]:
            pkg = '{"name":"@old/name","license":"ISC","private":' + flag + '}'
            cases.append(Case("init -y " + arg, files={"project/package.json": pkg}))
    for raw in ["", "{", "{\n bad}", '{"name":".bad"}', '{"main":5}', '{"name":42}']:
        for cmd in ["init -y", "init -y --json"]:
            cases.append(Case(cmd, files={"project/package.json": raw}))
    for files in [
        {"package.json": '{\r\n\t"custom":42\r\n}\r\n'}, {"package.json": '\ufeff{"x":1}'},
        {"project.js": "", "a.js": "", "bin/run.js": "", "index.d.ts": ""},
        {"main.js": "", "a.js": "", "project.js": "", "index.js": "", "index.d.ts": ""},
        {"server.js": "", "main.js": "", "main.d.ts": ""}, {"binding.gyp": "", "a.js": ""},
        {"src/foo.d.ts": "", "package.json": '{"main":"src/foo.js"}'},
        {"README.md": "# Header\n\nA short description\ncontinued.\n\nText"},
        {"readme.md": "# Title\nDesc\n", "README": "plain"}, {"README.txt": "Ignored"},
        {"bin/a.js": "", "bin/b.js": "", "example/t": "", "examples/t": "", "tests/t": "",
         "doc/q": "", "man/index": "", "lib/a.js": "", "node_modules/tap/index.js": ""},
        {"node_modules/expresso/index.js": "", "node_modules/mocha/x": "", "node_modules/tap/y": ""},
        {"package.json": '{"name":"cli","directories":{"bin":"tool"}}',
         "tool/one": "", "tool/two": "", "tool/.hidden": ""},
        {".git/config": '[remote "origin"]\n  url = git@github.com:org/repo.git\n'},
        {".git/config": '[remote "origin"]\r\n  fetch = +refs/*\r\n  url = https://github.com/x/y\r\n'},
        {"package.json": '{"scripts":{"preinstall":"echo do-not-run"}}', "test.gyp": ""}]:
        cases.append(Case("init -y", files={"project/" + k: v for k, v in files.items()}))
    for obj in [
        {"keywords": "a,b,c, d e,  f"}, {"keywords": ",foo, bar"}, {"keywords": "one,, two"},
        {"bin": ["bin/a", "bin/b"]}, {"main": "app.mjs", "typings": "old.d.ts"},
        {"scripts": {"test": "tap"}, "gypfile": False}, {"repository": "org/repo#release/next"},
        {"author": "X (https://x.test) <x@x.test>"}, {"author": " <foo@example.test>"},
        {"homepage": "https://x.test", "bugs": "bad"}, {"description": "", "keywords": "one"},
        {"license": "", "author": "", "private": False}, {"name": "node-node-js"},
        {"name": "Node-foo-js"}, {"name": "@OLD/Upper", "type": "module"}]:
        cases.append(Case("init -y", files={"project/package.json": json.dumps(obj)}))
    for env in [{"npm_config_init_version": "2.0.1"}, {"npm_config_scope": "org"},
                {"npm_config_init_author_name": "Test", "npm_config_init_license": "MIT"}]:
        cases.append(Case("init -y", env=env))
    cases += [
        Case("init -y", files={"project/package.json": "{ }"}, executable=("project/package.json",)),
        Case("init -y", files={"project/orig.json": "{}"}, links={"project/package.json": "orig.json"}),
        Case("init -y", cwd="project/sub", files={"project/package.json": '{"name":"parent"}'}),
        Case("init -y", cwd="project/pkg", files={"project/pkg/package.json": '{}',
                                               "project/pkg/lib/index.js": '', "project/pkg/README": '# hi'})]
    return cases


def workspace_init_cases():
    # test/lib/commands/init.js 'workspaces' and 'workspace init rejects invalid strict policy'.
    cases = []
    def ws(flags, root="{}", extra=None, cwd="project"):
        files = {"project/package.json": root} if root is not None else {}
        files.update({"project/" + name: data for name, data in (extra or {}).items()})
        cases.append(Case("init -y --no-workspaces-update " + flags, cwd=cwd, files=files))

    for flags in ["-w a", "-w packages/a -w packages/b", "-w a --init-private",
                  "-w a --no-init-private", "-w a --json", "-w a --include-workspace-root",
                  "-w .", "-w a -w a", "-w 'dir with spaces' --scope=org", "--workspaces",
                  "--workspaces --include-workspace-root", "-w a --strict-allow-scripts --allow-scripts=x"]:
        ws(flags)
    for root in [None, "{", '{"name":"root","workspaces":[]}', '{"name":"root","workspaces":false}',
                 '{"name":"root","workspaces":["packages/*"]}', '{"workspaces":{"packages":["pkgs/*"]}}',
                 '{"workspaces":42}', '{"workspaces":[false]}',
                 '{"name":"r","dependencies":{"z":"1","a":"2"},"tag":false}',
                 '{\r\n\t"name":"root"\r\n}\r\n']:
        ws("-w packages/a", root)
        ws("-w packages/a --json --include-workspace-root", root)
    for child in ['{"name":"already","version":"2.3.4"}', "{", '{"name":".bad"}']:
        ws("-w packages/a", '{"name":"parent","workspaces":["packages/*"]}',
           {"packages/a/package.json": child})
        ws("-w a -w b", "{}", {"b/package.json": child})
    ws("-w packages/a", '{"name":"r","workspaces":["packages/*","!packages/a"]}')
    ws("-w packages/a", '{"workspaces":{"packages":["packages/*"]}}')
    ws("-w packages/a", '{"name":"r","workspaces":["packages/*"]}',
       {"packages/b/package.json": '{"name":"a"}'})
    ws("", '{"name":"r","workspaces":["packages/*"]}', {"packages/a/package.json": '{"name":"a"}'},
       cwd="project/packages/a")
    for extra in ["", " --include-workspace-root", " --json", " --json --include-workspace-root"]:
        root = '{"name":"root","version":"1.0.0"}'
        cmd = "init -y -w packages/a --strict-allow-scripts" + extra
        cases.append(Case(cmd + " --allow-scripts=native", files={"project/package.json": root}))
        cases.append(Case(cmd, files={"project/package.json": root},
                          env={"npm_config_allow_scripts": "a,b"}))
    return cases
