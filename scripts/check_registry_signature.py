"""Compare real verification with pacote.RegistryFetcher on isolated signed metadata."""
import base64
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

from check_data import check_values
from test_ports import guard


def sri(data,algorithm="sha512"):
    raw=hashlib.new(algorithm,data).digest()
    return algorithm+"-"+base64.b64encode(raw).decode()


def issue(npm,env,messages):
    # Only public test material leaves the isolated process.
    script=r"""
      const crypto=require('node:crypto')
      const messages=JSON.parse(require('node:fs').readFileSync(0,'utf8'))
      const result=['one','two'].map(keyid=>{
        const {privateKey,publicKey}=crypto.generateKeyPairSync('ec',{namedCurve:'prime256v1'})
        const key=publicKey.export({type:'spki',format:'der'}).toString('base64')
        const signatures=messages.map(m=>({keyid,sig:crypto.sign('sha256',Buffer.from(m),privateKey).toString('base64')}))
        return [{keyid,key,expires:null},signatures]
      })
      console.log(JSON.stringify(result))
    """
    return json.loads(subprocess.check_output(guard([],["node","--no-global-search-paths","-e",script]),
        input=json.dumps(messages).encode(),cwd=npm,env=env,timeout=10))


def tuf_key(k):
    return {"keyId":k["keyid"],"publicKey":{"rawBytes":k["key"],"validFor":{"end":k["expires"]}}}


def samples(npm,env):
    node=shutil.which("node")
    if not node or not Path(node).is_file():
        raise FileNotFoundError("Node is required for registry verification")
    digests=[sri(b"example"),sri(b"other"),sri(b"example","sha1")]
    names=["p","@scope/test","sample-package"]
    messages=[f"{name}@1.0.0:{v}" for name in names for v in digests]
    (a,a_sig),(b,b_sig)=issue(npm,env,messages)
    for idx,name in enumerate(names):
        sig,other,sha1=a_sig[idx*3:idx*3+3]
        second=b_sig[idx*3]
        id=name+"@1.0.0"
        tar="https://example.invalid/p.tgz"
        timestamp="2020-04-02T12:00:00.123Z"
        for tuf in [False,True]:
            def case(keys=(a,b),signatures=(sig,),published=timestamp,change=None,extra=None):
                dist={"integrity":digests[0],"tarball":tar,"signatures":signatures}
                if change is not None:
                    dist.update(change)
                manifest={"name":name,"version":"1.0.0","dist":dist,**(extra or {})}
                doc={"name":name,"versions":{"1.0.0":manifest}}
                if published is not None:
                    doc["time"]={"1.0.0":published}
                ring={"keys":list(map(tuf_key,keys)) if tuf else keys}
                return json.dumps(dict(ring=ring,tuf=tuf,doc=doc,node=node,name=name,version="1.0.0"))
            for signatures in [[],[sig],[sig,second],[second,sig],[sig,sig],[other],[sig,other],[other,sig],
                               [sig,other,second],[dict(sig,keyid="two")],[dict(sig,sig="bogus")],
                               [dict(sig,keyid="unknown")],[dict(sig,sig="")]]:
                yield case(signatures=signatures)
            yield case(keys=[])
            yield case(keys=[b])
            yield case(keys=[a],signatures=[other,second])
            yield case(keys=[a],signatures=[second,other])
            yield case(signatures=[sha1],change={"integrity":None,"shasum":hashlib.sha1(b"example").hexdigest()})
            yield case(change={"integrity":digests[1]})
            yield case(change={"tarball":"https://mirror.invalid/p.tgz"})
            for expires in [timestamp,"2020-04-02T12:00:00.122Z","2020-04-02T12:00:00.124Z",
                            "2020-04-02T08:00:00.123-04:00","2015-01-01T00:00:00Z",
                            "2015-01-01T00:00:00.001Z","bad"]:
                for published in [timestamp,None]:
                    yield case(keys=[dict(a,expires=expires)],published=published)
            for extra in [{"name":"other"},{"version":"2.0.0"},{"_id":id},{"_id":id+"x"},
                          {"name":"other","_id":id},{"version":"2.0.0","_id":id}]:
                yield case(extra=extra)


def check_registry_signature(npm,env,binary):
    check_values(npm,env,binary,"registrySignature",list(samples(npm,env)),r"""
      const {RegistryFetcher}=require('pacote')
      const test=async raw=>{
        const {ring,tuf,doc,name,version}=JSON.parse(raw)
        const keys=ring.keys.map(item=>{
          const k=tuf?{keyid:item.keyId,key:item.publicKey.rawBytes,expires:item.publicKey.validFor.end}:item
          return {...k,pemkey:'-----BEGIN PUBLIC KEY-----\n'+k.key+'\n-----END PUBLIC KEY-----'}
        })
        const fetcher=new RegistryFetcher(name+'@'+version,{
          registry:'https://example.invalid/',verifySignatures:true,verifyAttestations:true,
          '//example.invalid/:_keys':keys
        })
        fetcher.packument=async()=>doc
        try {
          const m=await fetcher.manifest()
          return [!!m._signatures?.length,m._integrity,m._resolved]
        } catch(e) {
          if (e.code==='EINTEGRITYSIGNATURE') return [e.code,e.message,e.keyid,e.signature]
          if (!['EMANIFESTMISMATCH','EMISSINGSIGNATUREKEY','EEXPIREDSIGNATUREKEY'].includes(e.code)) throw e
          return [e.code,e.message]
        }
      }
      Promise.all(inputs.map(test)).then(v=>console.log(JSON.stringify(v)))
    """,deny_tcp=True)
