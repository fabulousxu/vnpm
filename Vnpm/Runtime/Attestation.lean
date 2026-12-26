import Vnpm.Registry.Attestation
import Vnpm.Runtime.Oidc
import Vnpm.Runtime.Sigstore
import Vnpm.Archive.PackPlan
import Vnpm.CLI.PackageError
import Vnpm.CLI.Trace

namespace Vnpm.Runtime.Attestation

open Config CLI RegistryAPI Registry Registry.Attestation

private def endpoint (base : String) (p : Package.Spec.Request) : Endpoint :=
  let path := "/-/package/" ++ p.escapedName?.getD "undefined" ++ "/visibility"
  {base,path}

private def visible (cl : HttpClient.Client) (ep : Endpoint) (out : Http.Outcome) : Run Bool := do
  if let .ok res := out then
    if res.status == 404 then
      log (RegistryError.notice cl.cfg (← cl.forDisplay res))
      return false
  let res ← response cl ep.request out
  let doc ← take (HttpClient.jsonBody cl.cfg res)
  if doc == .null then throw (commandError cl.cfg "" "Cannot read properties of null (reading 'public')")
  return Package.Update.truthy (doc.get "public")

def visibility (cl : HttpClient.Client) (base : String) (p : Package.Spec.Request) : Run Bool := do
  let ep := endpoint base p
  visible cl ep (← cl.fetch ep.request)

/-- Only the optional lookup may recover from failure. Never derive a
    verbose message from a response body, headers or a rendered CLI error. -/
private def optionalVisibility (cl : HttpClient.Client) (p : Package.Spec.Request) :
    Run (Except (Option String) Bool) := do
  let ep := endpoint (HttpClient.registry cl.cfg) p
  let out ← cl.fetch ep.request
  try
    return .ok (← visible cl ep out)
  catch _ =>
    match out with
    | .error e =>
      -- Only locally generated validation errors have no registry body,
      -- URL, cache contents or third-party transport diagnostic.
      let localError := cl.relay.isNone && ["ERR_INVALID_URL", "EINVALIDRESPONSE", "EINVAL"].contains e.code
      return .error (if localError then some e.message else none)
    | .ok r => return if r.status < 400 && r.json == some .null then .ok false else .error none

def failureMessage (message : Option String) : String :=
  let detail := match message with
    | none | some "" => "Unknown error"
    | some text => if Http.safeValue text && !Trace.sensitive text then redact text else "***"
  "Failed to set provenance with message: " ++ detail

/-- The config owning the default is shared across workspaces. Only the
    current package's flattened options can receive the inferred flag. -/
def automaticSettings (env : Environment) (original cfg : Layers) (grant : Option Oidc.Grant)
    (lookup : Run (Except (Option String) Bool)) : Run Layers := do
  let defaulted := (original.find "provenance").any (·.1 == .defaults)
  if !candidate env defaulted (cfg.string "provenance-file") grant then return cfg
  let verbose := fun text => log (Trace.terminal cfg (Trace.event .verbose "oidc" text))
  match ← lookup with
  | .ok false => return cfg
  | .ok true =>
    verbose "Enabling provenance"
    return Vnpm.Archive.PackPlan.setFlag cfg "provenance" (.flag true)
  | .error message =>
    verbose (failureMessage message)
    return cfg

/-- A file selected on the command line or by the package rules out even
    running the optional lookup, regardless of its effects or outcome. -/
theorem configured_file_skips_lookup (env : Environment) (original cfg : Layers)
    (grant : Option Oidc.Grant) (lookup : Run (Except (Option String) Bool))
    (supplied : cfg.string "provenance-file" ≠ "") :
    automaticSettings env original cfg grant lookup = pure cfg := by
  simp [automaticSettings, candidate, supplied]

/-- An explicit flag (including --no-provenance) remains authoritative. -/
theorem explicit_flag_skips_lookup (env : Environment) (original cfg : Layers)
    (grant : Option Oidc.Grant) (lookup : Run (Except (Option String) Bool)) (flag : Bool)
    (explicit : original.find "provenance" = some (.cli, .flag flag)) :
    automaticSettings env original cfg grant lookup = pure cfg := by
  have ne : (Source.cli == Source.defaults) = false := rfl
  simp [automaticSettings, candidate, explicit, Option.any, ne]

def automatic (loaded : Loaded) (cl : HttpClient.Client) (p : Package.Spec.Request)
    (grant : Option Oidc.Grant) : Run HttpClient.Client := do
  let cfg ← automaticSettings loaded.ctx.env loaded.config cl.cfg grant (optionalVisibility cl p)
  return {cl with cfg}

def identity (loaded : Loaded) (cl : HttpClient.Client) : IO (Option String) := do
  let env := loaded.ctx.env
  let token := (env.lookup "SIGSTORE_ID_TOKEN").getD ""
  if Oidc.usable token then return some token
  if !CI.github env then return none
  let some url := (env.lookup "ACTIONS_ID_TOKEN_REQUEST_URL").bind Address.parse | return none
  let some secret := env.lookup "ACTIONS_ID_TOKEN_REQUEST_TOKEN" | return none
  let some req := signingRequest url secret | return none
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
