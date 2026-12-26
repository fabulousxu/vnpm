"""Compare Shrinkwrap.save bytes, modes and warnings on independent fixture trees."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import snapshot
from check_data import json_equal
from lock_fixtures import export_locks


ORACLE = """
const inputs = JSON.parse(require('fs').readFileSync(0, 'utf8'))
const Shrinkwrap = require('@npmcli/arborist/lib/shrinkwrap')
let log = []
process.on('log', (level, topic, msg) => {
  if (level === 'warn' && topic === 'shrinkwrap') log.push(msg)
})
async function all () {
  const results = []
  for (const input of inputs) {
    const {path, version, hidden, format} = JSON.parse(input)
    log = []
    try {
      const s = await Shrinkwrap.load({ path, lockfileVersion: version, hiddenLockfile: hidden })
      await s.save({ format })
      results.push(log)
    } catch (e) { results.push(JSON.stringify([e.code || null, e.message])) }
  }
  console.log(JSON.stringify(results))
}
all()
"""


def save_case_groups(folder):
    # test/shrinkwrap.js 'write the shrinkwrap back to disk' and 'save ... custom format'.
    cases = []
    def add(raw, version=None, fmt=True, hidden=False):
        root = folder / f"save-{len(cases)}"
        root.mkdir()
        filename = root / ("node_modules/.package-lock.json" if hidden else "package-lock.json")
        filename.parent.mkdir(exist_ok=True)
        if raw is not None:
            filename.write_text(raw)
            filename.chmod(0o640)
        (root / "npm-shrinkwrap.json").write_text('{"untouched":true}')
        cases.append(json.dumps(dict(path=str(root), version=version, format=fmt, hidden=hidden)))

    data = {"z": [2, 0, {"x": 1, "version": "1.3.4"}], "requires": False,
            "name": "root", "version": "1", "dependencies": {"old": {"version": "0.1.2"}},
            "packages": {"node_modules/b": {"version": "2.0.0", "resolved": "file:x"},
                         "": {"private": True, "name": "app", "dependencies": {"b": "2"}},
                         "node_modules/a": {"dev": True}}, "lockfileVersion": 2}
    for text in [None, "", "{}", "{", json.dumps(data),
                 json.dumps(data, indent="\t").replace("\n", "\r\n") + "\r\n",
                 json.dumps(data, indent=3)]:
        for fmt in [True, False, 4, "\t", 12]:
            add(text, fmt=fmt)
    for flag in ["patched", "packageExtensionsApplied", "npmExtensionApplied",
                 "packageExtensionsHash", "npmExtensionHash"]:
        for version in ["1", "2", "3", "4"]:
            add(json.dumps({**data, "packages": {"": {flag: "test"}}}), version)
        add(json.dumps({"packages": {"": {flag: "test"}}, "lockfileVersion": 4}), "1", hidden=True)
    for version in [1, 2, 3, 4, 5]:
        for requested in [None, "1", "2", "3", "4"]:
            add(json.dumps({**data, "lockfileVersion": version}), requested)
    keys = list(" _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$") + [
        "3", "001", "2", "11", "Aa", "aA", "aa", "AA", "a_b", "a-b", "a/B", "a/b", "a.b",
        "ZED", "a~", "@a/z", "@a/b", "name", "version", "test", "a", "0", "x1", "x10", "x2"]
    add(json.dumps({"packages": {k: {"version": str(i)} for i, k in enumerate(keys)}}))
    add(json.dumps({"packages": {"": {"packageExtensionsHash": "x"}, "dep": {"patched": True}}}))
    standard = len(cases)
    if standard != 87:
        raise AssertionError(("incomplete generated lock save cases", standard))
    # json-stringify-nice orders scalar/array properties first, then
    # objects. Preferred names and numeric indices apply at every depth.
    for group in (["z", "é", "a", "e\u0301", "E", "Ø", "x"],
                  ["z", "中", "😀", "ß", "ss", "m", "ẞ", "ø"],
                  ["@s/Z", "@s/a", "@s/Ä", "@s/a\u0308", "@s/ä", "@s/_", "@s/-"],
                  ["x", "Ｘ", "K", "K", "k", "가", "가", "가A"],
                  ["2", "10", "0", "01", "name", "version", "🚲", "dependencies", "A", "a"],
                  ["x", "x\u0001", "\n", "a", "A", "a-", "a_", "e\u0301", "é"]):
        for ordered in (group, list(reversed(group))):
            fields = {name: str(i) for i, name in enumerate(ordered)}
            mixed = {name: value if i % 2 else {"id": value} for i, (name, value) in enumerate(fields.items())}
            nested = {"fields": fields, "objects": [{"items": mixed}, fields], "version": "1.2.3"}
            lock = {"name": "ordered", "version": "1.2.3", "lockfileVersion": 3, "custom": nested,
                    "packages": {"": {"peerDependencies": fields}, **{
                        "dirs/" + key: {"name": "p" + str(i), "version": "1.0.0"} for i, key in enumerate(ordered)}}}
            for fmt in (True, False, "\t"):
                add(json.dumps(lock, ensure_ascii=False, indent=2).replace("\n", "\r\n") + "\r\n", fmt=fmt)
                add(json.dumps(lock), fmt=fmt, hidden=True)
    # Six key sets, both insertion orders, three formats, visible and hidden.
    ordered = cases[standard:]
    if len(ordered) != 6 * 2 * 3 * 2:
        raise AssertionError(("incomplete ordered lock save cases", len(ordered)))
    return cases[:standard], ordered


def save_cases(folder):
    standard, ordered = save_case_groups(folder)
    return standard + ordered


def check_save(npm, env, binary):
    results = []
    with tempfile.TemporaryDirectory(prefix="save-lock-", dir=npm.parent) as tmp:
        folder = Path(tmp) / "files"
        for command in (["node", "--no-global-search-paths", "-e", ORACLE], [binary, "lockSave"]):
            folder.mkdir()
            inputs = save_cases(folder)
            fixtures = export_locks(folder)
            for file in sorted(fixtures.rglob("package-lock.json")):
                inputs.append(json.dumps(dict(path=str(file.parent))))
            source = json.dumps(inputs).encode()
            output = subprocess.check_output(command, cwd=npm, env=env, input=source, timeout=45)
            results.append((json.loads(output), snapshot(folder)))
            shutil.rmtree(folder)
    (expected, old), (actual, new) = results
    failures = []
    for case, want, got in zip(inputs, expected, actual, strict=True):
        if not json_equal(want, got):
            failures.append(f"{case}: npm={want!r} vnpm={got!r}")
    for path in sorted(old.keys() | new.keys()):
        want, got = old.get(path), new.get(path)
        if want != got:
            failures.append(f"{path}: npm={want!r} vnpm={got!r}")
    if failures:
        raise SystemExit("\n".join(failures))
    print(f"Lockfile save: {len(inputs)} cases match (warnings, bytes, permissions, links).")
