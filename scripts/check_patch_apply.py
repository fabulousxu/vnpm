"""Diff v8 parse and strict application used by workspaces/arborist/lib/patch.js."""

from itertools import product
import json
import subprocess

from check_data import check_values


def texts():
    samples = ["", "\n","a","b\n","a\nb\n","a\nb","a\r\nb\r\nc\r\n", "a\r\nb\nc\n",
               "a \n b\n\tc\n","\n\n", "你好\n世界\n", "-a\n+b\n foo\n"]
    for before,after in product(samples,samples):
        yield before,after
    for i in range(1,18):
        before = "".join(str(j)+"\n" for j in range(3*i))
        after = before.replace("0\n","new\n").replace("2\n","").replace("4\n","4\nanother\n")
        yield before,after


def inputs(npm,env):
    examples = [dict(before=a,after=b,context=c) for (a,b),c in product(texts(),[0,1,3,6])]
    raw = subprocess.check_output(["node","--no-global-search-paths","-e",r"""
    const {createTwoFilesPatch}=require('diff')
    const requests=JSON.parse(require('fs').readFileSync(0,'utf8'))
    console.log(JSON.stringify(requests.map(({before,after,context}) =>
      createTwoFilesPatch('a/p','b/p',before,after,'','',{context}))))
    """],cwd=npm,env=env,input=json.dumps(examples).encode(),timeout=40)
    for d,patch in zip(examples,json.loads(raw),strict=True):
        before = d["before"]
        for source in [before,"offset\n"+before,before.replace("a","mismatch"), before+"extra\n"]:
            yield json.dumps(dict(source=source,patch=patch),ensure_ascii=False)
    for start in [1,2,3,4,5,8,17]:
        for source in ["a\nb\na\nb\na\n","z\na\nb\n","a\nb\n\n","a\nx\n"]:
            patch = f"--- a/p\n+++ b/p\n@@ -{start},2 +{start},2 @@\n-a\n+c\n b\n"
            yield json.dumps(dict(source=source,patch=patch))


def check_patch_apply(npm,env,binary):
    check_values(npm,env,binary,"patchApply",list(inputs(npm,env)),r"""
    const {parsePatch,applyPatch}=require('diff')
    console.log(JSON.stringify(inputs.map(input=>{
      const {source,patch}=JSON.parse(input)
      return applyPatch(source,parsePatch(patch)[0],{fuzzFactor:0})
    })))
    """)
