"""Use the exact docsFixtures object from the pinned help-search tests."""

from contextlib import ExitStack
import json
import subprocess

from check_cli import Case, check_cases
from offline_pair import pair


def install_fixtures(npm, env):
    script = r"""
      const fs = require('node:fs')
      const vm = require('node:vm')
      const source = fs.readFileSync('test/lib/commands/help-search.js','utf8')
      const start = source.indexOf('const docsFixtures =')
      const end = source.indexOf('const execHelpSearch =', start)
      if (start < 0 || end < 0) throw new Error('missing help-search test fixtures')
      console.log(JSON.stringify(vm.runInNewContext(source.slice(start, end) + '\ndocsFixtures')))
    """
    fixtures = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e", script], cwd=npm, env=env, timeout=30
    ))
    content = npm / "docs/content"
    for section, docs in fixtures.items():
        path = content / section
        path.mkdir(parents=True)
        for name, text in docs.items():
            (path / name).write_text(text)
    if len(list(content.glob("*/*.md"))) != 9:
        raise SystemExit("missing help-search fixtures")


def check_search(npm, env, binary, isolated_env):
    # test/lib/commands/help.js runs without docs. Check the fallback before
    # installing the search corpus, where the same terms do have matches.
    for topic in ["run script", "asdfasdf"]:
        a, b = pair(npm, binary, isolated_env, Case("help " + topic), "help-empty")
        if a != b or a[0] or f"No matches in help for: {topic}".encode() not in a[1]:
            raise AssertionError(("help fallback", topic, a, b))
    print("Help fallback: 2 CLI cases match without docs.")
    install_fixtures(npm, env)
    # Equal-ranked documents (npm-exec and npm-extra-useless) are inserted
    # by read completion order. Control scheduling, never reorder the output.
    cases = [Case(args, env={"UV_THREADPOOL_SIZE": "1"}) for args in [
        "help-search exec", "help-search run script", "help-search --long exec",
        "help-search --long --color=always help-search", "help-search", "help-search --json",
        "help-search asdfasdf", "help-search exec --json", "help-search EXEC",
        "help-search run run", "help-search script run -l", "help-search -l 'a thing'",
        "help-search --color=always -l run", "help-search --silent exec", "help-search --workspaces",
        "help exec", "help 7 exec", "help nonexistent", "help run script", "help 1 run script -l",
    ]]
    # Also exercise normal worker concurrency on queries with distinct ranks.
    cases.extend(Case(args) for args in [
        "help-search 'another line'", "help-search -l 'multiple lines' 'of exec'",
        "help-search 'scripted run' 'a thing'", "help-search --json references",
    ])
    check_cases("Help search (upstream fixtures)", cases, npm, binary, isolated_env)


def check_built_search(npm, binary, isolated_env):
    # npm inserts documents when their async reads complete. A single libuv worker
    # keeps tie order reproducible for this corpus, without changing either program's output.
    cases = [Case(args, env={"UV_THREADPOOL_SIZE": "1"}) for args in [
        "help-search npm-extension", "help-search trustedPublisher", "help-search ERESOLVE",
        "help-search --long 'strict-peer-deps' 'legacy-peer-deps'", "help-search --json --long OIDC",
        "help-search read-only-token", "help-search --long --color=always tarball-integrity",
        "help-search 'no matching document 0123456789'", "help dependency-selectors global-style",
    ]]
    check_cases("Help search (generated docs)", cases, npm, binary, isolated_env)


def check_manual(npm, binary, isolated_env, generated=False):
    import shutil
    if not generated:
        # test/lib/commands/help.js mockHelp() and "presence of strange man pages".
        sections = {5: ["npmrc", "install", "package-json", "config"],
                    1: ["npm-whoami", "npm-install", "npm-uninstall", "npm-unpublish"],
                    7: ["disputes", "config"]}
        for section, pages in sections.items():
            folder = npm / f"man/man{section}"
            folder.mkdir(parents=True)
            for page in pages:
                (folder / f"{page}.{section}").write_text(f'.TH "{page.upper()}" "{section}"')
        (npm / "man/man1/config.1strange").write_text("odd suffix")
    stub = "#!/bin/sh\nprintf '%s\\n' \"$@\" > viewer-args\nexit \"$VIEWER_EXIT\"\n"

    def viewer(args, exit_code=0, missing=False, programs=("man", "emacsclient", "xdg-open")):
        files = {} if missing else {f"bin/{name}": stub for name in programs}
        return Case(args, env={"PATH": "{BASE}/bin", "VIEWER_EXIT": str(exit_code)},
                    files=files, executable=tuple(files),
                    links={"bin/node": shutil.which("node"), "bin/sh": "/bin/sh"})

    cases = [viewer(args) for args in [
        "help whoami", "help package.json", "help un*", "help '?(un)publish' --viewer woman",
        "help i", "help install", "help 5 install", "help 7 config", "help config",
        "help 1 install --viewer=browser --no-browser", "help 5 install --viewer=browser --no-browser",
        "help 7 config --json --viewer=browser --no-browser", "help npmrc --viewer browser",
        "help 'un[in]*'", "help whoami --viewer=woman",
    ]]
    cases += [viewer("help whoami", 42), viewer("help whoami --json", 3),
              viewer("help whoami", missing=True), viewer("help package.json --json", missing=True),
              viewer("help whoami --viewer=browser", 127)]
    check_cases("Help viewers" + (" (generated docs)" if generated else ""),
                cases, npm, binary, isolated_env)
    if not generated:
        # Keep the original man page set intact for the subsequent completion tests.
        with ExitStack() as cleanup:
            section = npm / "man/man6"
            section.mkdir()
            cleanup.callback(section.rmdir)
            for page in ["man6/npm-install.6", "man7/npm-install.7", "man6/config.6ssl"]:
                path = npm / "man" / page
                with path.open("x") as output:
                    cleanup.callback(path.unlink)
                    output.write(f'.TH "{path.stem.upper()}" "{path.parent.name[3:]}"')
            for topic, selected in [("install", "man1/npm-install.1"), ("config", "man5/config.5")]:
                case = viewer("help " + topic, programs=("man",))
                a, b = pair(npm, binary, isolated_env, case, "help-man-" + topic)
                expected = (str(npm / "man" / selected) + "\n").encode()
                if a != b or a[0] or a[3]["project/viewer-args"][2] != expected:
                    raise AssertionError(("help page priority", topic, a, b))
        print("Help page priority: 2 CLI cases match the expected man arguments.")
