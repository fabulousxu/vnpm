"""Compare the complete in-memory Shrinkwrap.load data, error and format."""

import json
from pathlib import Path
import tempfile

from check_cli import snapshot
from check_data import check_values
from lock_fixtures import export_locks


ORACLE = """
const Shrinkwrap = require('@npmcli/arborist/lib/shrinkwrap')
async function inspect (text) {
  const { path, version, hidden } = JSON.parse(text)
  try {
    const s = await Shrinkwrap.load({ path, lockfileVersion: version, hiddenLockfile: hidden })
    const err = s.loadingError
    return JSON.stringify([s.filename, s.type, !!s.yarnLock, s.loadedFromDisk, s.ancientLockfile,
      s.indent, s.newline, s.originalLockfileVersion, s.lockfileVersion,
      s.packageExtensionsHash, s.npmExtensionHash, err && [err.code, err.message], s.data])
  } catch (e) { return JSON.stringify([e.code, e.message]) }
}
async function all () {
  const result = []
  for (const input of inputs) result.push(await inspect(input))
  console.log(JSON.stringify(result))
}
all()
"""


def options(path, version=None, hidden=False):
    return json.dumps(dict(path=str(path), version=version, hidden=hidden))


def conflicts():
    for ours, theirs, base in [
        ('"x":1,', '"x":2,', ''), ('"a":1,', '"b":2,', ''),
        ('"dep":{"a":"1"},', '"dep":{"b":"2"},', '"dep":{},'),
        ('"v":"new",', '"v":"remote",', '"v":"old",'),
        ('"v":"old",', '"v":"remote",', '"v":"old",'),
        ('"constructor":"bad",', '"constructor":"ok",', ''),
        ('"obj":{"a":1},', '"obj":{"a":2,"b":2},', '"obj":{"a":1},'),
        ('"items":["a","b"],', '"items":["a","x"],', '"items":["a"],'),
        ('"items":["a"],', '"items":["a","b","c"],', '"items":["a","b"],'),
        ('"items":["c","d"],', '"items":["b","c","d"],', '"items":["b","c","d"],'),
        ('"invalid":,', '"x":2,', '')]:
        yield '\n'.join(['{', '<<<<<<< HEAD', ours, '||||||| base', base, '=======', theirs,
                         '>>>>>>> branch', '"lockfileVersion":3', '}'])


def lock_cases(root):
    # test/shrinkwrap.js 'setting lockfileVersion from the file contents',
    # 'failure to parse json gets empty lockfile', 'ignore npm-shrinkwrap.json ...'.
    cases = []
    raw_inputs = [None, "", "{", "not json", "{}", "{ }", "[]", "null", "true", "false",
                  '{"requires":true}', '\ufeff{\r\n\t"lockfileVersion":2\r\n}\r\n',
                  '{"packages":{"":{"packageExtensionsHash":"abc","npmExtensionHash":"def"}}}',
                  '{"packages":{"node_modules/a":{"version":"1.0.0"}},"other":[1,true,null]}',
                  '{"packages":null,"dependencies":false}', *conflicts()]
    for version in [None, False, 0, 1, 2, 3, 4, 5, 999, "1", "2", "4", "5", "future"]:
        for requires in [True, False]:
            raw_inputs.append(json.dumps({"name": "app", "version": "1.0.0", "lockfileVersion": version,
                                          "requires": requires, "packages": {"": {}}, "dependencies": {}}))
    for i, text in enumerate(raw_inputs):
        case = root / str(i)
        case.mkdir()
        if text is not None:
            (case / "package-lock.json").write_text(text)
        (case / "npm-shrinkwrap.json").write_text('{"lockfileVersion":99}')
        for requested in [None, "1", "2", "3", "4"]:
            cases.append(options(case, requested))
    for i, yarn in enumerate(["", "not a yarn.lock", '"foo@^1":\n  version "1.0.0"\n']):
        case = root / f"yarn-{i}"
        case.mkdir()
        (case / "yarn.lock").write_text(yarn)
        cases.append(options(case))
    case = root / "not-file"
    (case / "package-lock.json").mkdir(parents=True)
    cases.append(options(case))
    return cases


def check_lock(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="locks-", dir=npm.parent) as temp:
        root = Path(temp)
        cases = lock_cases(root)
        fixtures = export_locks(root)
        modern = []
        legacy = []
        for file in sorted(fixtures.rglob("package-lock.json")):
            try:
                data = json.loads(file.read_text())
            except json.JSONDecodeError:
                data = {}
            target = legacy if data.get("dependencies") is not None and "packages" not in data else modern
            target.append(options(file.parent))
        if len(modern) != 60 or len(legacy) != 34:
            raise SystemExit("unexpected Arborist fixture inventory")
        before = snapshot(root)
        check_values(npm, env, binary, "lock", cases + modern, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("a lockfile read changed the input tree")
