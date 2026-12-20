"""Arborist query-selector-all.js :outdated with real loopback registry requests."""

import json

from check_cli import Case
from check_ls import files
from check_outdated import root, route, workspaces
from check_view import packument
from mock_registry import Reply


def cases():
    sample = Reply(packument(versions=("2.0.0", "1.1.0", "1.0.3", "1.0.0", "4.0.0-beta", "0.1.0")))
    for selector in [":outdated", ":outdated()", ":outdated(any)", ":outdated(major)", ":outdated(minor)",
                     ":outdated(patch)", ":outdated(in-range)", ":outdated(out-of-range)", ":outdated(unknown)",
                     ":outdated(in-range):outdated(out-of-range)", ":outdated(major,minor)", ":outdated, #p",
                     "#p:outdated", "#absent:outdated", ":outdated#absent", ":root > :outdated",
                     ":not(:outdated)", ":has(:outdated)", ":outdated:outdated", ":outdated:is(:outdated)",
                     ":outdated(patch), :outdated(minor)", ":outdated(patch), #p", ":is(:outdated)", ":root:outdated"]:
        for current in ["1.0.0", "2.0.0", "5.0.0"]:
            yield Case(["query", selector], files=root(version=current)), sample
    for current in ["1.0.0-beta", "1.1.0-alpha", "1.0.3-rc", "2.0.0-rc", "3.0.0", "invalid"]:
        for kind in ["major", "minor", "patch", "in-range", "out-of-range"]:
            yield Case(["query", f":outdated({kind})"], files=root(version=current)), sample
    for flags in [["--before=2016-01-01"], ["--before=2016-01-01", "--min-release-age-exclude=p"],
                  ["--min-release-age=1"], ["--expect-results=false"], ["--expect-result-count=3"],
                  ["--offline"], ["--offline", "--color=always"], ["--offline", "--silent"]]:
        yield Case(["query", ":outdated"] + flags, files=root()), route
    for pkg in [{}, {"version": "0.8.0", "private": True}, {"version": "1.0.0", "private": False}]:
        yield Case(["query", ":outdated"], files=files({"": {"dependencies": {"p": "*"}},
                   "node_modules/p": {"name": "p", **pkg}})), sample
    for spec in ["1.0.0", "1", "*", "npm:q@2", "invalid range", "old", "<1.1.0", "file:foo"]:
        yield Case(["query", ":outdated(in-range), :outdated(out-of-range)"], files=root(spec)), sample
    nested = {"": {"name": "project", "dependencies": {"p": "1"}},
              "node_modules/p": {"name": "p", "version": "1.0.0", "dependencies": {"p": "^2"}},
              "node_modules/p/node_modules/p": {"name": "p", "version": "2.0.0"}}
    for sel in [":outdated", ":outdated(in-range)", ":outdated(out-of-range)", ":has(:outdated)", "#p:outdated"]:
        yield Case(["query", sel], files=files(nested)), sample
    doc = packument()
    for reply in [Reply({}), Reply({"versions": {}}), Reply({"versions": {"bad": {}, "1.0.0": {}}}),
                  Reply(b"bad"), Reply(doc | {"time": {"2.0.0": "2020-01-01T12:00:00Z"}}),
                  Reply(doc, headers={"npm-notice": "hello", "cache-control": "no-store"}),
                  Reply(doc, headers={"cache-control": "public,max-age=300"})] + [
                      Reply({"error": "no"}, s) for s in [400, 401, 403, 404, 429, 500]]:
        for flags in [[], ["--before=2022-01-01"]]:
            yield Case(["query", ":outdated"] + flags, files=root()), reply

    for sel in ["#p:outdated", "#p:outdated(in-range)", "#p:outdated(out-of-range)", "#aa:outdated"]:
        for flags in [[], ["-w", "aa"], ["--workspaces"], ["-w", "@org/b", "--include-workspace-root"]]:
            c = workspaces(["query", sel, *flags, "--maxsockets=1"])
            c.env["UV_THREADPOOL_SIZE"] = "1"
            yield c, sample
    for sel in [":missing:outdated", ":outdated:missing", ":missing:outdated(in-range)", ":missing:outdated(out-of-range)"]:
        for spec in ["1.0.0", "^1", "not-here"]:
            yield Case(["query", sel], files=root(spec, None)), sample
    for sel in [":outdated", ":outdated(in-range)", ":outdated(out-of-range)", "#p:outdated", ":scope > :outdated"]:
        lock = {"lockfileVersion": 3, "packages": nested}
        yield Case(["query", sel, "--package-lock-only"], files={"project/package-lock.json": json.dumps(lock)}), sample
    for sel in [":semver():outdated", ":outdated:semver()", ":outdated:unknown", "#absent:outdated", ":not(:outdated)"]:
        yield Case(["query", sel, "--offline"], files=root()), sample
