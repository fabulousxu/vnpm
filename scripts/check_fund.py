"""Funding CLI and the local URL viewer boundary, always in an isolated PATH."""

import json
import shutil

from check_cli import Case
from check_ls import files


def viewer_case(cmd, data, code=0, env=None, links=None):
    program = '#!/bin/sh\nprintf "open:%s\\n" "$@" >> "$HOME/opened"\nexit ' + str(code) + '\n'
    return Case(cmd, files={**data, "bin/xdg-open": program, "bin/custom": program},
                executable=("bin/xdg-open", "bin/custom"),
                links={**(links or {}), "bin/node": shutil.which("node"), "bin/sh": "/bin/sh"},
                env={"PATH": "{BASE}/bin", "BROWSER": "{BASE}/bin/xdg-open", **(env or {})})


def funded_packages():
    return {
        "": dict(name="demo", version="1.0.0", funding="https://root.test/support",
                 dependencies={"a": "1", "b": "1", "c": "*", "unfunded": "*", "missing": "*"}),
        "node_modules/a": dict(name="a", version="1.0.2", funding=[
            "https://x.test/a b", {"type": "xy", "url": "https://host.test/abc"}],
            dependencies={"d": "*", "b": "2", "c": "*"}),
        "node_modules/b": dict(name="b", version="1.0.0", funding="https://x.test/a b"),
        "node_modules/c": dict(name="c", version="2.1.0", funding=["bad", "https://host.test/abc"]),
        "node_modules/d": dict(name="d", version="3.0.1", funding="https://root.test/support"),
        "node_modules/a/node_modules/b": dict(name="b", version="2.0.0",
                                             funding={"type": "team", "url": "https://x.test/中文?x=1&y=2"}),
        "node_modules/unfunded": dict(name="unfunded", version="1.0.0", dependencies={"leaf": "*"}),
        "node_modules/leaf": dict(name="leaf", version="1.2.3", funding="https://x.test/leaf",
                                  dependencies={"a": "*", "leaf": "*"}),
        "node_modules/extra": dict(name="extra", version="0.0.1", funding="https://x.test/omit"),
    }


def funding_cases():
    cases = []
    pkgs = funded_packages()
    data = files(pkgs)
    for flags in ["", "--json", "--unicode", "--no-unicode", "--color=always", "--which=-1",
                  "--which=0 --json", "--which=7", "--which=abc", "--global", "--global --json",
                  "--package-lock-only", "--omit=dev"]:
        cases.append(viewer_case("fund " + flags, data))
    for spec in [".", "a", "a --which=4", "a --which=2", "b", "b@1", "c", "./node_modules/b",
                 "node_modules/b", "d", "extra", "missing", "./not-found", "unfunded",
                 "a --which=1.3", "b --which=0", "a b", "file:node_modules/a", "bad name"]:
        for flag in ["--no-browser", "--json --no-browser"]:
            cases.append(viewer_case(f"fund {spec} {flag}", data))
    for arg in [".", "b", "./node_modules/b"]:
        for code in [0, 127, 3]:
            cases.append(viewer_case(f"fund {arg} --json", data, code=code))
        for flags in ["--no-browser --offline", "--no-browser --json", "--browser=false", "--browser"]:
            cases.append(viewer_case(f"fund {arg} {flags}", data))
    for funding in [None, [], "", "not a url", "https://one.test", "git://one.test/a",
                    ["https://one.test", "bad"], ["https://one.test", "https://two.test"],
                    {"url": "https://host.test/x", "type": "site", "extra": 1}, False, 1]:
        pkg = files({"": dict(funding=funding, dependencies={"a": "*"}),
                     "node_modules/a": dict(name="a", funding=funding)})
        for flags in ["", "--json", ". --no-browser"]:
            cases.append(viewer_case("fund " + flags, pkg))
    for flags in ["", "--json", "-w wk", "-w wk --json", "--workspaces", "--no-workspaces",
                  "--include-workspace-root -w wk", "-w missing --json"]:
        entries = {**pkgs, "": {**pkgs[""], "workspaces": ["lib/*"]},
                   "lib/wk": dict(name="wk", version="1.0.0", funding="https://host.test/workspace",
                                  dependencies={"b": "*", "leaf": "*"})}
        cases.append(viewer_case("fund " + flags, files(entries), links={"project/node_modules/wk": "../lib/wk"}))
    for spec, flags in [("https://host.test/x.tgz", ""), ("owner/repo", "--allow-git=root"),
                        ("./absent", "--allow-directory=none"), ("file:file.tgz", "--allow-file=root")]:
        for mode in ["", "--json"]:
            cases.append(viewer_case(f"fund {spec} {flags} {mode} --no-browser", data))
    return cases


def check_sources(npm, env, binary):
    from check_data import check_values
    single = [None, "", False, 1, "https://", "http://example.test", "HTTP://HOST.test/path",
              "file:/tmp/demo", "http:not-empty", "ftp://host.test", "git://host.test/repo",
              "https://bad host", "https://host.test:70000", "https://host.test/ä x",
              {"url": "https://sponsor.test", "type": "org"}, {"url": None}, {}, []]
    inputs = list(map(json.dumps, single + [[a, b] for a in single for b in single]))
    check_values(npm, env, binary, "funding", inputs, """
      const {normalizeFunding, isValidFunding} = require('libnpmfund')
      console.log(JSON.stringify(inputs.map(text => {
        const value = JSON.parse(text)
        return [JSON.stringify(normalizeFunding(value) ?? null), isValidFunding(value)]
      })))
    """)
