"""Check version inference, cache transitions and parent constraints in the exported calculator."""
import base64
import hashlib
import json
from itertools import product
from random import Random

from check_data import check_values


ORACLE = """
const Advisory=require('./node_modules/@npmcli/metavuln-calculator/lib/advisory.js')
const semver=require('semver')
console.log(JSON.stringify(inputs.map(raw=>{
  const fixture=JSON.parse(raw)
  let src=fixture.source
  try {
    return fixture.chain.map(c=>{
      let a=new Advisory(c.name,src)
      let cache=c.cached||{}
      if (c.old) {
        const old=new Advisory(c.name,src)
        old.load({},c.old)
        cache=JSON.parse(JSON.stringify(old))
      }
      a.load(cache,c.pack)
      const via=a.type==='advisory'?{...a,id:undefined,versions:undefined,vulnerableVersions:undefined}:a.dependency
      const result=[JSON.stringify([a.name,src.id]),JSON.stringify(a),a.updated,JSON.stringify(via),
        semver.simplifyRange(a.versions.slice(),a.range||'',{loose:true,includePrerelease:true}),
        c.test.map(({v,spec})=>a.testVersion(v,spec)),c.specs.map(s=>a.testSpec(s))]
      src=a
      return result
    })
  } catch(e) {return e.message}
})))
"""

SPECS = ["*","<1","^1.0.0","~1.0.1","2","1.0.0 || 1.0.2","0.1.0-rc","3",">=1.0.0-alpha",
         "file:../local","npm:p@^1","<0.0.0-0"]


def scenarios():
    rng=Random(17595)

    def case(src,*chain):
        sid=src.get("id")
        items=[]
        for entry in chain:
            name,versions,*extra=entry
            key=json.dumps([name,sid],separators=(",",":"),ensure_ascii=False)
            sid=base64.b64encode(hashlib.sha512(key.encode()).digest()).decode()
            items.append({"name":name,"id":sid,"pack":{"name":name,"versions":versions},
                          "test":[{"v":v} for v in versions]+[{"v":"8.7.6","spec":"^1.0.0"},{"v":"6.5.4"}],
                          "specs":SPECS,**(extra[0] if extra else {})})
        return json.dumps({"source":src,"chain":items},ensure_ascii=False)

    base={"id":17,"title":"test 公告","url":"https://example.invalid/advisory/17","severity":"moderate",
          "cwe":["CWE-0"],"cvss":{"score":5.5,"vectorString":None}}
    names=["0.0.0-0","0.1.0-rc","0.1.0","1.0.0-alpha","1.0.0","1.0.1-pre","1.0.1","1.0.2",
           "1.0.3-rc","1.0.4-beta","1.2.0","1.2.1","2.0.0"]
    for r in SPECS+["","<1.2.1 || >=2.0.0","v01.02.01","1.x","4","*",">=1.0.1 <1.1"]:
        src={**base,"vulnerable_versions":r}
        for versions in [[],names,names[:5],names[3:10],names[-3:],["1.0.0+z","1.0.0+a","v1.0.1"],
                         ["01.002.003","2.0.1--","v1.2.3-beta.01"],["1.0.0-a","1.0.0-b","1.0.0-c"]]:
            doc=dict.fromkeys(versions,{})
            yield case(src,("p",doc))
            for old in [doc,dict.fromkeys(names,{}),dict.fromkeys(versions[:3],{})]:
                yield case(src,("p",doc,{"old":{"name":"p","versions":old}}))
    for src in [{},{"id":0},{"id":"test","severity":"low","url":None},{"id":"test","severity":""},base]:
        yield case(src,("@a/test",dict.fromkeys(names,{})))
        yield case(src,("p",{},{"pack":{"name":"q"}}))
        yield case(src,("p",{},{"cached":{"id":"bad"}}))
        yield case(src,("p",{"bad":{}}))
    for kind,bundled,spec in product(["dependencies","optionalDependencies","devDependencies","peerDependencies"],
                                     [False,True],SPECS):
        parent={kind:{"p":spec}}
        if bundled:
            parent["bundleDependencies"]=["p"]
        for versions in [[],names[:6],names]:
            yield case({**base,"vulnerable_versions":"<=1.0.0"},
                       ("p",dict.fromkeys(versions,{})),
                       ("q",{"1.0.0":parent,"1.0.1":{},"1.1.0":parent}),
                       ("r",{"1.0.0":{"dependencies":{"q":"1.0.0"}}}))
    for i in range(320):
        population=[f"1.0.{n}{p}" for n in range(rng.randrange(3,23)) for p in ("-alpha","-beta","")]
        rng.shuffle(population)
        versions=population[:rng.randrange(1,len(population)+1)]
        r=" || ".join(rng.sample(versions,min(len(versions),rng.randrange(1,9))))
        parent={v:{"dependencies":{"p":rng.choice(SPECS)},"peerDependencies":{"p":"*"}}
                for v in versions if rng.randrange(5)}
        yield case({**base,"id":i,"vulnerable_versions":r},("p",dict.fromkeys(versions,{})),("q",parent))


def check_advisory(npm,env,binary):
    check_values(npm,env,binary,"advisory",list(scenarios()),ORACLE,deny_tcp=True)
    stale_metadata(npm,env,binary)


def stale_metadata(npm,env,binary):
    """A same-ID cache record must not hide changed advisory data."""
    import subprocess
    from test_ports import guard
    doc={"name":"p","versions":{"1.0.0":{},"2.0.0":{}}}
    key=base64.b64encode(hashlib.sha512(b'["p",17]').digest()).decode()
    old={"id":17,"title":"old","severity":"low","url":"https://example.invalid/old",
         "cwe":["CWE-1"],"cvss":{"score":2},"vulnerable_versions":"1"}
    cache={"source":17,"name":"p","dependency":"p","title":"old","url":old["url"],"severity":"low",
           "versions":["1.0.0","2.0.0"],"vulnerableVersions":["1.0.0"],"cwe":old["cwe"],
           "cvss":old["cvss"],"range":"1","id":key}
    inputs=[]
    for edit in [{"title":"new"},{"url":"https://example.invalid/new"},{"severity":"critical"},
                 {"severity":"moderate"},{"cwe":["CWE-2"]},{"cvss":{"score":9}}]:
        item={"name":"p","id":key,"pack":doc,"test":[{"v":"1.0.0"},{"v":"2.0.0"}],"specs":SPECS}
        for extra in [{"cached":cache},{}]:
            inputs.append(json.dumps({"source":{**old,**edit},"chain":[{**item,**extra}]}))

    def run(cmd):
        return json.loads(subprocess.check_output(guard([],cmd),cwd=npm,env=env,
                          input=json.dumps(inputs).encode(),timeout=40))

    expected=run(["node","--no-global-search-paths","-e",
                  "const inputs=JSON.parse(require('fs').readFileSync(0,'utf8'))\n"+ORACLE])
    actual=run([binary,"advisory"])
    assert len(inputs)==len(expected)==len(actual)
    for i in range(0,len(inputs),2):
        assert json.loads(expected[i][0][1])==cache and expected[i][0][2] is False
        assert expected[i+1]==actual[i]==actual[i+1] and actual[i][0][2] is True
    print("Advisory refresh: 6 stale cache differences and 6 fresh controls verified.")
