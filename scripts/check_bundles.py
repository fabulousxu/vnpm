"""npm-packlist gatherBundles through pacote.tarball and npm diff."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, snapshot
from check_data import check_values
from mock_registry import Reply


def pkg(name, deps=(), **extra):
    p = {"name": name, "version": "1.0.0"}
    if deps:
        p["dependencies"] = dict.fromkeys(deps, "*")
    return {**p, **extra}


def trees():
    pkgs = {
        "": pkg("root", ["a", "b", "@s/c"], optionalDependencies={"opt": "*", "absent": "*"},
                devDependencies={"dev": "*"}, peerDependencies={"peer": "*"}),
        "node_modules/a": pkg("a", ["b", "nested"], peerDependencies={"peer": "*"},
                              optionalDependencies={"x": "*"}),
        "node_modules/a/node_modules/nested": pkg("nested", ["a"]),
        "node_modules/b": pkg("b", ["@s/c"]),
        "node_modules/@s/c": pkg("@s/c", ["b"]),
        **{"node_modules/" + k: pkg(k) for k in ["opt", "x", "other", "peer", "dev"]},
    }
    for val in [True, False, {}, {"a": "*"}, [], ["b"], ["@s/c"], ["opt"], ["absent"],
                ["dev"], ["peer"], ["a", "a", "b"], ["dev", "other", "peer", "missing", "a", "opt"]]:
        for name in ["bundleDependencies", "bundledDependencies"]:
            yield {**pkgs, "": pkgs[""] | {name: val}}, {}
    for props in [{}, {"files": ["lib"]}, {"files": []}, {"main": "main.js", "files": ["data.txt"]},
                  {"patchedDependencies": {"dep@1": "lib/x.patch"}}, {"files": ["lib", "!lib/x.patch"]}]:
        yield {**pkgs, "": pkgs[""] | {"bundleDependencies": ["a"]},
               "node_modules/a": {**pkgs["node_modules/a"], **props}}, {}
    for workspace in [{}, {"workspaces": ["packages/*"]}]:
        for props in [{}, {"files": ["lib"]}]:
            yield {
                "": pkg("root", ["a"], bundleDependencies=["a"], files=["index.js"], **workspace),
                "packages/a": pkg("a", ["b"], **props),
                "node_modules/b": pkg("b"),
            }, {"node_modules/a": "../packages/a"}


def contents(tree, marker):
    out = {}
    for loc, manifest in tree.items():
        for k, v in {
            "package.json": json.dumps(manifest),
            "index.js": "// " + loc + marker, "main.js": "main", "lib/mod.js": "exports.x=3",
            "lib/x.patch": "text", "data.txt": marker, ".npmignore": "data.txt\n", ".gitignore": "lib\n",
            "README.md": "readme", ".npmrc": "test=1\n", "npm-debug.log": "log", "package-lock.json": "{}",
        }.items():
            out["/".join([loc, k]) if loc else k] = v
    return out


def cases():
    for i, (tree, links) in enumerate(trees()):
        paths, aliases = {}, {}
        for folder in ["old", "new"]:
            base = "project/" + folder + "/"
            paths.update({base + k: v for k, v in contents(tree, folder).items()})
            aliases.update({base + k: v for k, v in links.items()})
        flags = ["", "--diff-name-only", "node_modules/a/index.js", "--diff-unified=1"][i % 4]
        args = "diff --ignore-scripts --diff=./old --diff=./new " + flags
        yield Case(args, files=paths, links=aliases), Reply()


def check_bundles(npm, env, binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        root = Path(temp)
        inputs = []
        for i, (tree, links) in enumerate(trees()):
            dest = root / str(i)
            for path, data in contents(tree, "sample").items():
                f = dest / path
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_text(data)
            for name, target in links.items():
                (dest / name).parent.mkdir(parents=True, exist_ok=True)
                (dest / name).symlink_to(target)
            inputs.append(json.dumps({"dir": str(dest), "node": shutil.which("node")}))
        before = snapshot(root)
        check_values(npm, env, binary, "tarWriter", inputs, """
          const pacote = require("pacote")
          const Arborist = require("@npmcli/arborist")
          ;(async () => {
            const out = []
            for (const s of inputs) {
              const dir = JSON.parse(s).dir
              const data = await pacote.tarball("file:" + dir, { Arborist, offline: true,
                cache: process.env.npm_config_cache, _isRoot: true, ignoreScripts: true })
              out.push(data.toString("base64"))
            }
            console.log(JSON.stringify(out))
          })()
        """)
        if before != snapshot(root):
            raise AssertionError("packing modified bundle inputs")
        # An explicitly declared dependency must not bring outside files into our tarball.
        for loc, manifest in [("p", pkg("p", ["q"], bundleDependencies=True)), ("q", pkg("q"))]:
            (root / loc).mkdir()
            (root / loc / "package.json").write_text(json.dumps(manifest))
        (root / "q/sentinel").write_text("outside")
        (root / "p/node_modules").mkdir()
        (root / "p/node_modules/q").symlink_to("../../q")
        before = snapshot(root)
        data = json.dumps([json.dumps({"dir": str(root / "p"), "node": shutil.which("node")})])
        result = subprocess.check_output([binary, "tarWriter"], cwd=npm, env=env, input=data.encode(), timeout=15)
        if json.loads(result) != ["unsafe bundled package path: node_modules/q"] or before != snapshot(root):
            raise AssertionError(result[:128])
