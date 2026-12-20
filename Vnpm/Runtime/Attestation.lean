import Vnpm.Registry.Attestation
import Vnpm.Runtime.Oidc
import Vnpm.Runtime.Sigstore
import Vnpm.Archive.PackPlan
import Vnpm.CLI.PackageError

namespace Vnpm.Runtime.Attestation

open Config CLI RegistryAPI Registry Registry.Attestation

def visibility (cl : HttpClient.Client) (base : String) (p : Package.Spec.Request) : Run Bool := do
  let path := "/-/package/" ++ p.escapedName?.getD "undefined" ++ "/visibility"
  let ep : Endpoint := {base,path}
  let out ← cl.fetch ep.request
  if let .ok res := out then
    if res.status == 404 then
      log (RegistryError.notice cl.cfg (← cl.forDisplay res))
      return false
  let res ← response cl ep.request out
  let doc ← take (HttpClient.jsonBody cl.cfg res)
  if doc == .null then throw (commandError cl.cfg "" "Cannot read properties of null (reading 'public')")
  return Package.Update.truthy (doc.get "public")

def automatic (loaded : Loaded) (cl : HttpClient.Client) (p : Package.Spec.Request)
    (grant : Option Oidc.Grant) : Run HttpClient.Client := do
  let defaulted := (loaded.config.find "provenance").any (·.1 == .defaults)
  if !candidate loaded.ctx.env defaulted (cl.cfg.string "provenance-file") grant then return cl
  -- A failed optional probe does not affect the explicit setting.
  let visible ← try visibility cl (HttpClient.registry cl.cfg) p catch _ => pure false
  if !visible then return cl
  return {cl with cfg := Vnpm.Archive.PackPlan.setFlag cl.cfg "provenance" (.flag true)}

def identity (loaded : Loaded) (cl : HttpClient.Client) : IO (Option String) := do
  let env := loaded.ctx.env
  let token := (env.lookup "SIGSTORE_ID_TOKEN").getD ""
  if Oidc.usable token then return some token
  if !CI.github env then return none
  let some url := (env.lookup "ACTIONS_ID_TOKEN_REQUEST_URL").bind Address.parse | return none
  let some secret := env.lookup "ACTIONS_ID_TOKEN_REQUEST_TOKEN" | return none
  let some req := actions url secret | return none
  let trusted := loaded.config.set .project {}
  let transport := {cl with cfg := trusted,proxy := Proxy.settings trusted env}
  return Oidc.response "value" (← HttpClient.attempt transport req none)

def generate (loaded : Loaded) (cl : HttpClient.Client) (opts : Publish.Options)
    (r : Publish.Release) (s : Provenance.Subject) : Run Json := do
  let cfg := cl.cfg
  let env := loaded.ctx.env
  take ((prerequisites env).mapError (commandError cfg "EUSAGE"))
  if opts.access != .str "public" then
    unless ← visibility cl opts.registry r.spec.request do
      throw (commandError cfg "EUSAGE" privatePackage)
  let some payload := Provenance.build env s |
    throw (commandError cfg "EUSAGE" "Unsupported provenance provider")
  let some token ← identity loaded cl |
    throw (commandError cfg "ESIGSTORE" "Could not obtain an identity for Sigstore")
  let bundle ← value cfg (← Sigstore.attest loaded.ctx payload.render token)
  value cfg (Provenance.inspect s bundle)
  let notice := ScriptLog.line cfg "notice" cl.command
  log (notice ("Signed provenance statement with source and build information from " ++ Provenance.provider env))
  if let some first := ((bundle.get "verificationMaterial").get "tlogEntries").items.head? then
    log (notice ("Provenance statement published to transparency log: https://search.sigstore.dev/?logIndex=" ++
      Inspect.asString (first.get "logIndex")))
  return bundle

def readBundle (loaded : Loaded) (file : String) : Run Json := do
  let cfg := loaded.config
  let path := Path.absolute loaded.ctx.cwd file
  let source := System.FilePath.mk path
  let lead := "Invalid provenance provided: "
  let blocked := commandError cfg "EPROVENANCE" "Expected a regular provenance file without symbolic links"
  -- A manifest or project setting must not select an unrelated local file.
  let explicit := (cfg.find "provenance-file").any fun (level,v) =>
    level != .project && v == .text file
  if !explicit && !path.startsWith ((loaded.ctx.cwd.dropSuffix "/").toString ++ "/") then throw blocked
  let info ← match ← source.symlinkMetadata.toBaseIO with
    | .ok info => pure info
    | .error (.noFileOrDirectory ..) => throw (PackageError.missingAt cfg path "open" lead)
    | .error _ => throw blocked
  if info.type == .dir then throw (PackageError.directory cfg false (some lead))
  if info.type != .file then throw blocked
  let .ok real ← (IO.FS.realPath source).toBaseIO | throw blocked
  if real != source then throw blocked
  let .ok bytes ← (IO.FS.readBinFile source).toBaseIO | throw blocked
  let text := Utf8.decode bytes
  value cfg ((Json.parse text).mapError fun _ => lead ++ JsonError.describe text false)

def certify (loaded : Loaded) (cl : HttpClient.Client) (opts : Publish.Options) (r : Publish.Release)
    (bytes : Publish.Payload) (doc : Json) : Run (Option Json) := do
  let cfg := cl.cfg
  let p := plan (cfg.flag "dry-run") (cfg.flag "offline") (cfg.flag "provenance") (cfg.string "provenance-file")
  match p with
  | .preview => return none
  | .offline =>
    let e := Http.unavailable (Http.joinUrl opts.registry (Publish.requestPath opts.stage r))
    throw (commandError cfg e.code e.message)
  | .conflict => throw (commandError cfg "EUSAGE" "provenance and provenanceFile cannot be used together")
  | .plain => return some doc
  | .generate | .supplied _ =>
    let s ← take ((Provenance.subject r (← digest .sha512 bytes.data)).mapError fun e =>
      commandError cfg e.code e.message)
    if let .supplied file := p then
      let bundle ← readBundle loaded file
      return some (← value cfg (← supplied (m := IO) s r doc bundle (Sigstore.verify loaded.ctx)))
    return some (Provenance.attach doc r (← generate loaded cl opts r s))

end Vnpm.Runtime.Attestation
