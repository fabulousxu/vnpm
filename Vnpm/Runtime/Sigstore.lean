import Vnpm.Registry.Provenance
import Vnpm.Config.Input

namespace Vnpm.Runtime.Sigstore

open Config Registry.Provenance

/-- The application installation and Node executable are trusted. No
    project resolution, global search paths, inherited options, registry
    credentials, secret argv or arbitrary library settings. -/
private def adapter := r#"
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const root = process.cwd()
const library = id => require(path.join(root,'node_modules',id))
const hash = crypto.createHash('sha256')
const visit = rel => {
  for (const name of fs.readdirSync(rel || '.').sort()) {
    const file = path.join(rel,name)
    const info = fs.lstatSync(file)
    if (info.isDirectory()) visit(file)
    else if (info.isFile()) {
      hash.update(file).update('\0').update(crypto.createHash('sha256').update(fs.readFileSync(file)).digest())
    } else throw new Error('non-regular entry')
  }
}
// The configured user cache can hold previously trusted TUF roots.
// Never traverse a link or use a multiply linked regular file there.
const validateCache = cache => {
  if (!path.isAbsolute(cache) || path.resolve(cache) !== cache) throw new Error('invalid TUF directory')
  for (let dir=cache;dir!=='/';dir=path.dirname(dir)) {
    const stat = fs.lstatSync(dir,{throwIfNoEntry:false})
    if (stat && !stat.isDirectory()) throw new Error('unsafe TUF directory')
  }
  const queue = [cache]
  while (queue.length) {
    const dir = queue.pop()
    if (!fs.existsSync(dir)) continue
    for (const child of fs.readdirSync(dir)) {
      const name = path.join(dir,child)
      const st = fs.lstatSync(name)
      if (st.isDirectory()) queue.push(name)
      else if (!st.isFile() || st.nlink !== 1) throw new Error('unsafe TUF entry')
    }
  }
}
const failure = e => ({
  code:/^[A-Z][A-Z_0-9]{0,63}$/.test(e?.code) ? e.code : '',
  message:e.message || 'Verification failed',
  cause:e.cause?.message || ''
})
async function tuf(input) {
  const client = await library('@sigstore/tuf').initTUF({
    cachePath:input.cache, retry:input.retry, timeout:input.timeout
  })
  const values = []
  for (const target of input.targets) {
    try {
      const text = await client.getTarget(target)
      values.push({target,status:'verified',text})
    } catch (error) {
      if (error.code !== 'TUF_FIND_TARGET_ERROR') throw error
      values.push({target,status:'unlisted'})
    }
  }
  return {ok:true,values}
}
async function run () {
  visit('')
  if (hash.digest('hex') !== '29df3f33fae94d8c2796533b07792497effb782f90820db5a33f123089660b9b')
    return {error:'EPROVIDER'}
  const input = JSON.parse(fs.readFileSync(0,'utf8'))
  if (input.op === 'tuf' || input.op === 'verify-audit') {
    try { validateCache(input.cache) } catch { return {ok:true,failure:{code:'ETUFCACHE',message:'Unsafe TUF cache'}} }
    try {
      if (input.op === 'tuf') return await tuf(input)
      const options = {tufCachePath:input.cache,tufForceCache:true}
      // Force-cache alone may refresh missing or expired metadata. The
      // pinned TUF fetcher uses global fetch for every remote request.
      let missed = false
      if (input.offline) {
        options.retry = 0
        globalThis.fetch = async () => { missed = true; throw new Error('Offline TUF cache miss') }
      }
      if (input.key) options.keySelector = () => '-----BEGIN PUBLIC KEY-----\n'+input.key+'\n-----END PUBLIC KEY-----'
      try { await library('sigstore').verify(input.bundle,options) }
      catch (e) { if (!missed) throw e }
      if (missed) return {ok:true,failure:{code:'ENOTCACHED',message:'Offline TUF cache miss'}}
      return {ok:true,verified:true}
    } catch (e) {
      return {ok:true,failure:failure(e)}
    }
  }
  if (input.op === 'check-seed') {
    // Offline interoperability probe only. The publisher never treats
    // a seed check as a substitute for the library's TUF update policy.
    const { TrustedRoot } = library('@sigstore/protobuf-specs')
    const { Verifier, toSignedEntity, toTrustMaterial } = library('@sigstore/verify')
    const { bundleFromJSON } = library('@sigstore/bundle')
    const seed = library('@sigstore/tuf/seeds.json')['https://tuf-repo-cdn.sigstore.dev']
    const root = TrustedRoot.fromJSON(JSON.parse(Buffer.from(seed.targets['trusted_root.json'],'base64')))
    const verifier = new Verifier(toTrustMaterial(root))
    verifier.verify(toSignedEntity(bundleFromJSON(input.bundle)))
    return {ok:true}
  }
  const sigstore = library('sigstore')
  if (input.op === 'verify') {
    await sigstore.verify(input.bundle)
    return {ok:true}
  }
  if (input.op === 'attest') {
    const bundle = await sigstore.attest(Buffer.from(input.payload),input.type,{identityToken:input.token})
    return {ok:true,bundle}
  }
  return {error:'EOPERATION'}
}
run().catch(err => ({error:/^[A-Z][A-Z_0-9]{0,63}$/.test(err?.code) ? err.code : 'ESIGSTORE'}))
  .then(result => process.stdout.write(JSON.stringify(result)))
"#

def unavailable := "Sigstore 5.0.0 runtime missing or invalid. Run python3 scripts/sigstore_runtime.py."

def path (app : String) := System.FilePath.mk app / "lib" / "vnpm-sigstore"

def result (raw : ByteArray) : Except String Json := do
  let some text := String.fromUTF8? raw | throw unavailable
  let .ok reply := Json.parse text | throw unavailable
  if reply.get "ok" == .bool true then return reply
  let code := reply.text "error"
  if code.isEmpty || code == "EPROVIDER" then throw unavailable
  throw ("Sigstore failed (" ++ code ++ ")")

private def invoke (ctx : Context) (request : Json) : IO (Except String Json) := do
  let root := path ctx.appRoot
  let .ok stat ← root.symlinkMetadata.toBaseIO | return .error unavailable
  if stat.type != .dir then return .error unavailable
  let .ok output ← (IO.Process.binOutput {
    cmd := ctx.nodeExe, cwd := some root, inheritEnv := false
    args := #["--no-global-search-paths","--input-type=commonjs","-e",adapter]
    env := #[("HOME",some ctx.home),("NODE_DISABLE_COMPILE_CACHE",some "1")]
  } (some request.render.toUTF8)).toBaseIO | return .error unavailable
  if output.exitCode != 0 then return .error unavailable
  return result output.stdout

/-- TUF refresh and target verification always use the library's fixed
    Sigstore mirror. The cache root is selected outside the project. -/
def targets (ctx : Context) (cache : String) (names : List String) (retry : Json) (timeout : Nat) :=
  invoke ctx (.obj [("op",.str "tuf"),("cache",.str cache),("targets",.arr (names.map Json.str)),
    ("retry",retry),("timeout",.num timeout)])

def verifyAudit (ctx : Context) (cache : String) (bundle : Json) (key : Option String)
    (offline := false) :=
  invoke ctx (.obj [("op",.str "verify-audit"),("offline",.bool offline),("cache",.str cache),("bundle",bundle),
    ("key",(key.map Json.str).getD .null)])

def verify (ctx : Context) (bundle : Json) : IO (Except String Unit) := do
  return (← invoke ctx (.obj [("op",.str "verify"),("bundle",bundle)])).map (fun _ => ())

def signingInput (payload token : String) : Json :=
  .obj [("op",.str "attest"),("payload",.str payload),("type",.str payloadType),("token",.str token)]

def signed (payload : String) (answer : Json) : Except String Json := do
  let bundle := answer.get "bundle"
  let envelope := bundle.get "dsseEnvelope"
  unless envelope.text "payloadType" == payloadType &&
      envelope.text "payload" == Binary.base64 payload.toUTF8 do
    throw "Unexpected signed provenance payload"
  return bundle

def attest (ctx : Context) (payload token : String) : IO (Except String Json) := do
  return (← invoke ctx (signingInput payload token)).bind (signed payload)

/-- Diagnostics against only the trust material in the pinned distribution.
    Never used as an authorizing operation by publish or stage publish. -/
def checkSeed (ctx : Context) (bundle : Json) : IO (Except String Unit) := do
  return (← invoke ctx (.obj [("op",.str "check-seed"),("bundle",bundle)])).map (fun _ => ())

end Vnpm.Runtime.Sigstore
