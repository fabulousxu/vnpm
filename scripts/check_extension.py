"""Arborist load-actual defaults, override priority and extension discovery."""

from check_cli import Case


def cases():
    root = {"project/package.json": '{"name":"r","version":"1.0.0"}'}
    esm = {"project/.npm-extension.mjs": ""}
    cjs = {"project/.npm-extension.cjs": ""}
    both = root | esm | cjs
    result = []
    for cmd in ["ls", "ll", "ls --json", "explain pkg", "query '*'", "sbom --sbom-format=spdx",
                "fund", "outdated"]:
        for fs in [root | esm, root | cjs, both]:
            result.append(Case(cmd, files=fs))
    for flags in [
            "--silent", "--ignore-scripts", "--ignore-extension", "--no-ignore-extension",
            "--ignore-extension --ignore-scripts", "--ignore-scripts --no-ignore-extension",
            "--no-ignore-extension --ignore-scripts", "--extension-file=../outside.mjs",
            "--extension-file=../../missing.cjs", "--extension-file=plugin.js", "--extension-file=.",
            "--extension-file=custom.cjs", "--extension-file=custom.CJS",
            "--extension-file=./.npm-extension.cjs", "--extension-file=.npm-extension.mjs",
            "--ignore-extension --extension-file=../unknown.js", "--package-lock-only",
    ]:
        for extra in ["", " --json"]:
            result.append(Case("ls " + flags + extra, files=both))
    for settings in ["ignore-scripts=true", "ignore-extension=true", "ignore-scripts=true\nignore-extension=false",
                     "ignore-extension=false\nignore-scripts=true", "extension-file=./missing.cjs"]:
        for flags in ["", " --no-ignore-extension", " --ignore-scripts"]:
            result.append(Case("ls" + flags, files=both | {"project/.npmrc": settings + "\n"}))
    # Use only a controlled, inert CommonJS module to check the opt-out.
    inert = {"project/.npm-extension.cjs": "throw new Error('must not load')"}
    for flags in ["--ignore-extension", "--ignore-scripts", "--ignore-extension --no-ignore-scripts"]:
        result.append(Case("ls " + flags, files=root | inert))
    return result
