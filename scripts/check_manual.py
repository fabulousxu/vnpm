"""Match the generated manuals to the pinned test/lib/docs.js snapshots."""

import json
import re
import subprocess

from reference import REVISION, SOURCE


def snapshots():
    # These are private data strings in a fixed Git object. Never require the
    # CommonJS file, run snapshot code, write it back or trim trailing blanks.
    raw = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "show",
        f"{REVISION}:tap-snapshots/test/lib/docs.js.test.cjs",
    ]).decode()
    assignments = re.findall(
        r"^exports\[`test/lib/docs.js TAP ([^`\n]+)`\] = `\n(.*?)\n`$", raw, re.M | re.S)
    if len(assignments) != 80 or len(assignments) != raw.count("exports["):
        raise AssertionError("unexpected docs snapshot inventory")
    result = {}
    for key, text in assignments:
        if key in result or re.search(r"\\(?![`\\])", re.sub(r"\\\\", "", text)):
            raise AssertionError(f"unrecognised snapshot syntax in {key}")
        result[key] = re.sub(r"\\([`\\])", r"\1", text)
    return result


def tap_array(values):
    return "\n".join(["Array [", *(f"  {json.dumps(x)}," for x in values), "]"])


def compare(key, actual, expected):
    if actual != expected:
        pos = next((i for i, (a, b) in enumerate(zip(actual, expected)) if a != b),
                   min(len(actual), len(expected)))
        raise AssertionError((key, "at", pos, "actual", actual[max(0, pos - 30):pos + 110],
                              "expected", expected[max(0, pos - 30):pos + 110]))


def check_manual_snapshots(npm, env):
    from build_manual import generate, sources
    from manual_data import check_manual_data
    from reference import BIN

    check_manual_data(npm, env)
    expected = snapshots()
    project = npm.parent / "project"
    catalog = json.loads(subprocess.check_output(
        [BIN / "resolveProbe"], cwd=project, env=env, timeout=30))
    commands = catalog["commands"]
    aliases = catalog["aliases"]
    pages = sources()
    rendered = generate(pages)
    names = sorted(p.removeprefix("commands/").removesuffix(".md").removeprefix("npm-")
                   for p in pages if p.startswith("commands/"))
    docs = [n for n in names if n not in ("npm", "npx")]
    files = sorted(p.name if p.is_dir() else p.stem for p in (npm / "lib/commands").iterdir()
                   if p.is_dir() or (p.is_file() and p.suffix == ".js"))
    if files != commands or docs != commands or len(names) != 70:
        raise AssertionError(("manual inventory", files, docs, commands))

    def match(key, value):
        compare(key, value, expected.pop(key))

    match("command list > commands 1", tap_array(commands))
    alias_rows = [f'  {json.dumps(k)}: {json.dumps(aliases[k])},' for k in sorted(aliases)]
    match("command list > aliases 1", "\n".join(["Object {", *alias_rows, "}"]))
    # The JS function identity belongs to the reference. check_names separately
    # compares the real Lean resolver on all names, aliases and prefixes.
    interface = subprocess.check_output([
        "node", "--no-global-search-paths", "-e", r"""
const { deref } = require('./lib/utils/cmd-list.js')
const args = deref.toString().split('=>')[0].trim()
process.stdout.write(deref.constructor.name + ' ' + deref.name + args)
"""], cwd=npm, env=env, timeout=30)
    match("command list > deref 1", interface.decode())

    inputs = [{}, ["{USERCONFIG}", "{BASEDIR}", "{VERSION}", []], *names]
    payload = json.dumps([json.dumps(req) for req in inputs]).encode()
    detail, basic, *topics = json.loads(subprocess.check_output(
        [BIN / "dataProbe", "manual"], input=payload, cwd=project, env=env, timeout=60))
    match("basic usage > must match snapshot 1", basic)
    match("shorthands > docs 1", detail["shorthands"])
    match("config > all keys 1", tap_array(detail["all"]))
    match("config > keys that are flattened 1", tap_array(detail["flat"]))
    match("config > keys that are not flattened 1", tap_array(detail["other"]))
    match("config > all definitions 1", detail["config"])
    config = rendered["using-npm/config.md"]
    for key in ("config", "shorthands"):
        if detail[key].encode() not in config:
            raise AssertionError(("missing manual section", key))
    for name, (help_text, synopsis, description) in zip(names, topics, strict=True):
        path = "commands/" + ("" if name in ("npm", "npx") else "npm-") + name + ".md"
        for field in (synopsis, description):
            if field and field.encode() not in rendered[path]:
                raise AssertionError(("incomplete manual", path))
        params = "\n".join(s for s in description.split("\n") if s.startswith("#### ")) or "NO PARAMS"
        match(f"usage {name} > must match snapshot 1",
              "\n\n".join(filter(None, [help_text, synopsis, params])))
    if list(expected) != ["flat options > full flat options object 1"]:
        raise AssertionError(("unclaimed manual snapshots", list(expected)))
    print("Manuals: 87 pages, 68 commands, 70 usage snapshots and 9 catalogue/config snapshots. "
          "Flat options are verified separately.")


if __name__ == "__main__":
    from pathlib import Path
    import tempfile
    from reference import export_reference, isolated_env

    with tempfile.TemporaryDirectory(prefix="vnpm-manual-snapshots-") as directory:
        base = Path(directory)
        export_reference(base / "npm")
        check_manual_snapshots(base / "npm", isolated_env(base))
