"""Unit comparisons for verify-signatures.js. Selection and rendering only.

The reporting oracle injects verdicts, public key presence, and elapsed time.
It never counts as verification of a signature or a Sigstore bundle.
"""
from itertools import product
import json
from check_data import check_values


def choices():
    for name,spec,kind in product(["p","@s/p"],["1","^1","*","latest","bad spec","file:../p",
                 "git+https://example.invalid/p.git","https://example.invalid/p.tgz",
                 "npm:q@1","npm:@s/p@1","npm:pkg@npm:other@2","workspace:1"],
                 ["prod","dev","optional","peer","peerOptional"]):
        base={"name":name,"spec":spec,"kind":kind,"version":"1.2.3"}
        for extra in [{},{"missing":True},{"workspace":True},{"version":""},
                      {"optional":True,"omit":["optional"]},{"dev":True,"omit":["peer"]},
                      {"peer":True,"omit":["peer","dev"]},{"dev":True,"omit":["dev"]}]:
            yield json.dumps(base|extra)


def reports():
    def item(name,status,keys):
        row={"name":name,"keys":keys,"resolved":"https://example.invalid/p.tgz","integrity":"sha512-example"}
        if status in ["signature","attestation"]:
            row.update(failure=status,keyid="example")
            if status=="attestation":
                row.update(predicateType="type")
        if status in ["verified","both"]:
            row["signed"]=True
        if status in ["attested","both"]:
            row.update(attested=True,attestations={"url":"https://example.invalid/attest"},
                       bundles=[{"predicateType":"mock","bundle":{"example":True}}])
        if status=="bare":
            return {"name":name,"keys":keys}
        return row
    kinds=["verified","bare","unsigned","attested","both","signature","attestation"]
    for color,details,as_json in product((False,True),repeat=3):
        def case(rows):
            return json.dumps(dict(checks=rows,color=color,details=details,json=as_json))
        for k,keys in product(kinds,[True,False]):
            yield case([item("p",k,keys)])
        for a,b in product(kinds,repeat=2):
            yield case([item("z",a,True),item("a",b,True)])
        for names in [["b","A","@s/c"],["foo","bar","boo"]]:
            for k in kinds:
                yield case([item(n,k,True) for n in names])
        yield case([item(n,k,True) for n,k in zip("zyxwvut",kinds,strict=True)])


def check_signatures(npm,env,binary):
    check_values(npm,env,binary,"signatures",[*choices(),*reports()],r"""
      const tuf = require('@sigstore/tuf')
      const Verify = require('./lib/utils/verify-signatures.js')
      const {Chalk} = require('chalk')
      const opts = {registry:'https://example/', '@s:registry':'https://s.example/'}
      const target = x => {
        const to = {package:{version:x.version},location:'dep',isWorkspace:x.workspace,
                    dev:x.dev,peer:x.peer,optional:x.optional}
        return {name:x.name,spec:x.spec,dev:x.kind==='dev',optional:['optional','peerOptional'].includes(x.kind),
               peer:['peer','peerOptional'].includes(x.kind),error:x.missing?'MISSING':null,to}
      }
      async function run (d) {
        const config = {omit:d.omit || [],json:d.json,'include-attestations':d.details}
        const npm = {config:{get:k=>config[k]},flatOptions:opts,chalk:new Chalk({level:d.color?1:0})}
        if (!d.checks) {
          const test = new Verify(null,new Set(),npm,{})
          const e = target(d)
          const spec = test.getEdgeSpec(e)
          return [spec && test.getSpecRegistry(spec),JSON.stringify(test.getValidPackageInfo(e))]
        }
        const edges = d.checks.map(x => target({name:x.name,spec:'*',version:'1.0.0'}))
        for (const edge of edges) edge.to.location = 'node_modules/'+edge.name
        const test = new Verify({inventory:new Map([['root',{edgesOut:edges}]])},new Set(),npm,{})
        test.setKeys = async ({registry}) => {if (d.checks[0].keys) test.keys.set(registry,[{}])}
        test.verifySignatures = async name => {
          const v = d.checks.find(x=>x.name===name)
          const {integrity,resolved,attestations,bundles:attestationBundles}=v
          if (v.failure) throw Object.assign(new Error('failure'),{integrity,resolved,signature:'sig',
            keyid:v.keyid,predicateType:v.predicateType,
            code:v.failure==='signature'?'EINTEGRITYSIGNATURE':'EATTESTATIONVERIFY'})
          return {integrity,resolved,attestations,attestationBundles,signatures:v.signed?[{}]:[]}
        }
        const lines = []
        const receive = (channel,x='') => lines.push(channel==='standard'?x:JSON.stringify(x,null,2))
        const timer = process.hrtime.bigint
        let first = true
        process.on('output',receive)
        process.hrtime.bigint = () => first ? (first=false,1n) : 7000000001n
        process.exitCode = 0
        try {
          await test.run()
          return [process.exitCode,lines.join('\n')]
        } catch (e) {
          if (!e.message.startsWith('found no dependencies to audit')) throw e
          return [e.message]
        } finally {
          process.off('output',receive)
          process.hrtime.bigint = timer
          process.exitCode = 0
        }
      }
      async function main () {
        const out = []
        tuf.initTUF = async () => ({})
        for (const x of inputs) out.push(await run(JSON.parse(x)))
        console.log(JSON.stringify(out))
      }
      main().catch(e=>{console.error(e);process.exitCode=1})
    """,deny_tcp=True)
