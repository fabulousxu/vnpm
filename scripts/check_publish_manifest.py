"""Directory publish uses PackageJson.fix, then prepare without saving."""

import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import snapshot
from reference import REVISION, SOURCE
from test_ports import guard


ORACLE = r"""
const inputs = JSON.parse(require('fs').readFileSync(0, 'utf8'))
const Pkg = require('@npmcli/package-json')
let warnings
process.on('log', (level, key, ...args) => {
  if (level==='warn') {
    if (key!=='package-json') throw new Error('unexpected log source '+key)
    warnings.push(args.join(' '))
  }
})
async function run () {
  const output = []
  for (const text of inputs) {
    warnings = []
    const {root} = JSON.parse(text)
    const changes = []
    try {
      const pkg = await Pkg.fix(root, {changes})
      const {content} = await pkg.prepare()
      output.push(['ok', JSON.stringify(content), warnings, changes])
    } catch (e) {
      output.push(['error',e.message,warnings])
    }
  }
  console.log(JSON.stringify(output))
}
run().catch(err => {console.error(err);process.exitCode=1})
"""


def cases():
    pkg = {"name":"p","version":"1.0.0"}
    yield {},{}
    yield {"name":"p"},{}
    yield {"version":"1.0.0"},{}
    for key, values in {
        "name":["@s/p","P","./p","",False,True,"fs","@x/p"," p ","node_modules","favicon.ico","_p","@no"],
        "version":["","v1.0.0","1.0.0+build","1.0.0-beta.4","01.0.0"," =2.1.0 ","1","broken",None,55],
        "repository":["a/b","github:a/b","gitlab:x/y","bitbucket:x/y","git+https://github.com/x/y.git",
                      {"url":"a/b"},{"type":"git","url":"a/b","directory":"lib"},None],
        "repositories":[["a/b"],[],["x/y","c/d"]],
        "dependencies":[False,42,None,"a@^1 b@2, c@3",["a@1","b >=2","@s/p@1"],
                        {"x":"a/b","w":42,"f":None,"p":"latest"}],
        "optionalDependencies":[None,False,{"x":"y/z","d":42},"x@y/z"],
        "bundleDependencies":[True,False,[],["a","x",None],{},{"a":True},"x",None],
        "bundledDependencies":[True,False,[],["a"],{"a":True},"x",None],
        "overrides":["x",{},{"x":"*"},None],
        "author":["Jo <jo@example.invalid> (https://example.invalid)",{"name":"Jo","mail":"x@y","web":"u"},True],
        "contributors":[[],["A"," B "],[{"name":"x","url":"y"}],[None]],
        "keywords":["foo, bar","a,b",["a","",None,"b"],{},False],
        "bugs":["bugs@host.invalid","https://example.invalid",{"web":"https://example.invalid","email":"a@b.c"}],
        "scripts":[{"build":"node_modules/.bin/test","prebuild":True,"go":"./node_modules/.bin/x a","bad":4},
                   ["node_modules/.bin/x",False],None,True,"x"],
        "bin":["./script.js","bin.js",["bin/cli.js","test"],{"../y":"./cli.js","bad":False,"x":"../m"},
               {"q":""},{},None,42],
        "man":["x.1","../a.7",["./hi.1",False],"",[],42],
        "main":["lib/file.cjs",42,None,""],
        "readme":[None,"# hello\n\nbody\nsecond\n\nThird",{},5],
        "description":[1,{},"",None,"fixed"],
        "funding":["https://example.invalid",{"url":"u"}],
        "private":[True,False],
        "packageExtensions":[{},False],
        "patchedDependencies":[{"x":"patch"}],
    }.items():
        for value in values:
            yield {**pkg,key:value},{}
    for filename in ["README","README.txt","README.md","rEaDmE.mD","Readme.markdown","README.md.doc",
                     "README.other.md","README.mkd","readme","README.rst","README.adoc","README.MARKDOWN"]:
        for data in ["","# Heading\n\nA\nB\n\nFooter","# heading\n"," one \r\n two \r\n\r\n"]:
            yield pkg,{filename:data}
    for extra in [{},{"name":"@s/p","bin":"./bin/cli.js"},{"scripts":{"preinstall":"x"}},
                  {"types":None},{"typings":""},{"main":"./lib/main.js"},{"gypfile":False},
                  {"directories":{"man":"man","bin":"bin"}},{"contributors":[]},{"readme":"fixed"},
                  {"_any":"value","_id":"old","gitHead":"mine","files":["foo",False,None]},
                  {"repository":"x/y","bugs":"broken","author":" Person ","homepage":"here.invalid"},
                  {"bundleDependencies":True,"dependencies":{"a":"1","b":"2"},"optionalDependencies":{"a":"3"}}]:
        yield {**pkg,**extra},{"AUTHORS":" # comment\r\n Ada <a@example.invalid> (https://x.invalid)\nBob\n",
                              "README.md":"# Package\n\nA test.","index.d.ts":"","lib/main.d.ts":"","native.gyp":"",
                              "README":"plain","bin/cli.js":"","bin/sub/run":"","man/y.1":"","man/sub/xy.3":"",
                              "man/x.2":"","man/z.txt":"","man/notes.42":"","man/.hidden.4":""}
    ref = "a"*40
    for git in [{".git/HEAD":ref+"\n"},{".git/HEAD":"ref: refs/heads/main\n",".git/refs/heads/main":ref},
                {".git/HEAD":"ref: refs/heads/dev\n",".git/packed-refs":"# header\n"+ref+" refs/heads/dev\n"},
                {".git/HEAD":"ref: refs/heads/nope"},{".git":"gitdir: elsewhere"}]:
        yield pkg,git


def write(root,pkg,files):
    root.mkdir()
    (root/"package.json").write_text(json.dumps(pkg))
    for name,text in files.items():
        file = root/name
        file.parent.mkdir(parents=True,exist_ok=True)
        file.write_text(text)


def pair(npm,env,binary,roots):
    builtins = json.loads(subprocess.check_output(["node","--print","JSON.stringify(require('module').builtinModules)"],
                                                 cwd=npm,env=env))
    source = json.dumps([json.dumps({"root":str(root),"builtins":builtins}) for root in roots]).encode()
    results = []
    base = roots[0].parent
    initial = snapshot(base)
    for cmd in (["node","--no-global-search-paths","-e",ORACLE],[binary,"publishManifest"]):
        r = subprocess.run(guard([],cmd),input=source,cwd=npm,env=env,capture_output=True,timeout=40,check=True)
        if r.stderr or snapshot(base) != initial:
            raise AssertionError((cmd[-1],r.stderr,"unexpected source changes or warnings"))
        data = json.loads(r.stdout)
        if len(data)!=len(roots):
            raise AssertionError((len(data),len(roots)))
        results.append(data)
    return results


def compare(npm,env,binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        inputs = list(cases())
        roots = [Path(tmp)/str(i) for i in range(len(inputs))]
        for root,(pkg,files) in zip(roots,inputs,strict=True):
            write(root,pkg,files)
        return inputs,*pair(npm,env,binary,roots)


def restricted(npm,env,binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        base = Path(tmp)
        (base/"other").write_text("private-fixture")
        roots = []
        git = ".git/HEAD"
        for link,extras in [("README.md",{}),("AUTHORS",{}),(git,{}),
                            (".git/refs/heads/main",{git:"ref: refs/heads/main\n"}),
                            (None,{git:"ref: ../../other\n"}),
                            (None,{git:"ref: refs/../../../other\n"})]:
            root = base/str(len(roots))
            write(root,{"name":"p","version":"1.0.0"},extras)
            if link:
                (root/link).parent.mkdir(parents=True,exist_ok=True)
                (root/link).symlink_to(base/"other")
            roots.append(root)
        return pair(npm,env,binary,roots)


def tap_value(value, indent=""):
    # The manifest snapshot uses TAP's sorted object keys and keeps array order.
    if isinstance(value,str):
        return json.dumps(value,ensure_ascii=False)
    child = indent+"  "
    if isinstance(value,dict):
        opening,closing = "Object {","}"
        lines = [json.dumps(k)+": "+tap_value(value[k],child) for k in sorted(value)]
    elif isinstance(value,list):
        opening,closing = "Array [","]"
        lines = [tap_value(item,child) for item in value]
    else:
        raise AssertionError(("unexpected manifest value",value))
    return "\n".join([opening,*(child+line+"," for line in lines),indent+closing])


def npm_manifest(npm,env,binary):
    # publish.js "manifest": read the pinned package's own metadata, without
    # executing its scripts. Compare full documents before the snapshot checks.
    def pinned(path):
        return subprocess.check_output(
            ["git","--no-optional-locks","--no-replace-objects","-C",SOURCE,
             "cat-file","blob",f"{REVISION}:{path}"],
            env={"GIT_NO_LAZY_FETCH":"1","GIT_ALLOW_PROTOCOL":""})

    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp)/"pkg"
        root.mkdir()
        for path in ("package.json","AUTHORS","README.md","index.js","bin/npm-cli.js","bin/npx-cli.js"):
            target = root/path
            target.parent.mkdir(exist_ok=True,parents=True)
            target.write_bytes(pinned(path))
        version = json.loads((root/"package.json").read_bytes())["version"]
        [expected],[actual] = pair(npm,env,binary,[root])
    if actual!=expected or actual[0]!="ok" or actual[2:]!=[[],[]]:
        raise AssertionError(("npm manifest",expected,actual))
    doc = json.loads(actual[1])
    for key in ("contributors","bundleDependencies","dependencies","devDependencies","templateOSS",
                "scripts","tap","readme","engines","workspaces"):
        if not doc.pop(key):
            raise AssertionError(("empty npm manifest field",key))
    doc.pop("gitHead",None)
    if "man" in doc:
        doc["man"].sort()
    raw = pinned("tap-snapshots/test/lib/commands/publish.js.test.cjs").decode()
    key = "exports[`test/lib/commands/publish.js TAP manifest > manifest 1`] = `\n"
    if raw.count(key)!=1:
        raise AssertionError("missing or duplicate npm manifest snapshot")
    snapshot,delimiter,_ = raw.split(key)[1].partition("\n`\n")
    if not delimiter or snapshot.count("{VERSION}")!=2 or tap_value(doc)!=snapshot.replace("{VERSION}",version):
        raise AssertionError(("npm manifest snapshot",tap_value(doc),snapshot))
    print("Publish manifest: npm's complete document, ten required fields and original snapshot match.")


def check_publish_manifest(npm,env,binary):
    npm_manifest(npm,env,binary)
    inputs,expected,actual = compare(npm,env,binary)
    for i,(x,y) in enumerate(zip(expected,actual,strict=True)):
        if x!=y:
            raise AssertionError(("publish manifest",i,inputs[i],x,y))
    a,b = restricted(npm,env,binary)
    baseline = {"name":"p","version":"1.0.0","readme":"ERROR: No README data found!","_id":"p@1.0.0"}
    for i,(x,y) in enumerate(zip(a,b,strict=True)):
        old = dict(baseline)
        if i==0:
            old.update(readme="private-fixture",readmeFilename="README.md",description="private-fixture")
        elif i==1:
            old["contributors"] = [{"name":"private-fixture"}]
        else:
            old["gitHead"] = "private-fixture"
        if (x[0]!="ok" or x[2:]!=[[],[]] or json.loads(x[1])!=old or
                y!=["ok",json.dumps(baseline,separators=(",",":")),[],[]]):
            raise AssertionError(("metadata path escape",i,x,y))
    print(f"Publish manifests: {len(inputs)} prepared documents, corrections, warnings and source snapshots match.")
    print(f"Publish metadata: {len(a)} external link and Git reference differences verified independently.")
