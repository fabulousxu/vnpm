import Vnpm.CLI.Definitions
import Vnpm.Registry.Trust
import Vnpm.Runtime.AccountRequest
import Vnpm.Runtime.PackageFile
import Vnpm.Runtime.RegistryPrompt
import Vnpm.Runtime.Mfa

namespace Vnpm.TrustCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.Trust

private def blue (cfg : Layers) := paint cfg.stdoutColor "34" "39"
private def reset (cfg : Layers) := paint cfg.stdoutColor "0" "0"

def dialogue (cfg : Layers) (msg : String) : Run Unit := do
  unless cfg.flag "json" do emit (redact msg)

def label : Json → String
  | .str "createPackage" => "publish"
  | .str "createStagedPackage" => "stage publish"
  | .null => ""
  | v => Inspect.asString v

/-- JS properties with value undefined are absent from the ordered JSON
    fields. Keep false, zero and empty strings in the text renderer. -/
def details (fields : Json.Fields) : Json.Fields :=
  fields.filter fun (key, v) => key != "type" && key != "id" && !(v matches .null)

/-- Check URL properties in the order of the option keys. -/
def links (fields urls : Json.Fields) : List String :=
  fields.filterMap fun (key, _) =>
    if key == "type" || key == "id" then none else
    match urls.lookup key with
    | some (.str url) => if url.isEmpty then none else some url
    | _ => none

def settings (cfg : Layers) (values : Option Json.Fields) (permissions : Json)
    (inferred : List String := []) (urls : Json.Fields := []) (pad := true) : Run Unit := do
  if cfg.flag "json" then
    let fields := values.getD []
    let data := if Package.Update.truthy permissions then (Json.obj fields).set "permissions" permissions
      else .obj fields
    return ← emit (publicIds (data.render "  "))
  let some fields := values | return
  let color := cfg.stdoutColor
  let green := paint color "32" "39"
  let mut lines := []
  for k in ["type","id"] do
    if let some v := fields.lookup k then
      if Package.Update.truthy v then
        lines := (k ++ ": " ++ green (Inspect.asString v)) :: lines
  for (k,v) in details fields do
    let note := if inferred.contains k then " (" ++ paint color "33" "39" "from package.json" ++ ")" else ""
    lines := (reset cfg k ++ ": " ++ green (Inspect.asString v) ++ note) :: lines
  let perms := String.intercalate ", " (permissions.items.map label)
  if !perms.isEmpty then lines := (reset cfg "permissions" ++ ": " ++ green perms) :: lines
  if pad then emit ""
  emit (publicIds (String.intercalate "\n" lines.reverse))
  let targets := links fields urls
  if !targets.isEmpty then
    emit ""
    emit (publicIds (String.intercalate "\n" (targets.map (blue cfg))))
  if pad then emit ""

def display (cfg : Layers) (name : String) (body : Json) (provider := "") : Run Unit := do
  let items := match body with
    | .arr xs => xs
    | data => if Package.Update.truthy data && data.get "length" != Json.num ⟨0,0⟩ then [data] else []
  if items.isEmpty then
    return ← dialogue cfg (blue cfg "No trust configurations found for package (" ++ reset cfg name ++ blue cfg ")")
  for item in items do
    if item == .null then
      let key := if provider.isEmpty then "type" else if provider == "circleci" then "id" else "claims"
      throw (commandError cfg "" s!"Cannot read properties of null (reading '{key}')")
    let kind := if provider.isEmpty then item.text "type" else provider
    emit ""
    settings cfg (some (Registry.Trust.response kind item)) (item.get "permissions") (pad := false)
  emit ""

def wrongHost (cfg : Layers) (provider : Provider) : String :=
  blue cfg "Repository in package.json is not a " ++ reset cfg provider.entity

def preview (cfg : Layers) (p : Plan) : Run Unit := do
  let b := blue cfg
  let v := reset cfg
  let provider := p.claims.provider
  dialogue cfg (b "Establishing trust between " ++ v p.name ++ b " package and " ++ v provider.title)
  dialogue cfg (b "Anyone with " ++ v provider.entity ++ b " write access can publish to " ++ v p.name)
  dialogue cfg (b "Two-factor authentication is required for this operation")
  let registry := cfg.string "registry"
  let official := cfg.read .defaults "registry" == some (.text registry)
  let warn := fun msg => log (HttpClient.warnTar cfg "trust" (redact msg))
  unless official do
    warn (b "Registry " ++ v registry ++ b " may not support trusted publishing")
  match p.warning with
  | some .wrongHost => warn (wrongHost cfg provider)
  | some (.different localName entered) =>
    warn (b "Repository in package.json (" ++ v localName ++ b ") differs from provided " ++
      v provider.entity ++ b " (" ++ v entered ++ b ")")
  | none => pure ()
  let urls : Json.Fields := if official then
      [("package", .str ("https://www.npmjs.com/package/" ++ Uri.escape p.name "\"<>`{}"))]
    else []
  settings cfg (some (("package",.str p.name) :: p.claims.fields)) p.permissions p.inferred (urls ++ p.claims.urls)

def confirm (cfg : Layers) : Run Bool := do
  match cfg.find "yes" with
  | some (.cli,.flag true) => return true
  | some (_,.flag _) => return false
  | _ => return consent (← prompt cfg "Do you want to proceed? (y/N) (n) ")

def endpoint (loaded : Loaded) (name resource : String) (writing : Bool) : Run Endpoint := do
  let p ← spec loaded name
  if writing && (!(p.source matches .registry _) || p.request.name.isNone) then
    throw (commandError loaded.config "ETRUSTUNSAFE" "Registry package name required")
  return accountEndpoint (loaded.config.string "registry") (Registry.Access.packagePath p.request resource)

def create (loaded : Loaded) (provider : Provider) (arg : String) (opts : Bindings) (pkg : Json) :
    Run Unit := do
  let cfg := loaded.config
  let p ← value cfg ((plan provider arg opts pkg).mapError fun e =>
    if e == "Repository in package.json is not a " ++ provider.entity then wrongHost cfg provider else e)
  preview cfg p
  let dry := cfg.flag "dry-run"
  let agreed ← if dry then pure false else confirm cfg
  let some action := p.submit dry agreed | do
    unless dry do throw (commandError cfg "" "User cancelled operation")
    return
  let ep ← endpoint loaded p.name "trust" true
  let some r ← write (← start loaded "trust") ep action true |
    throw (commandError cfg "ETRUST" "Trust configuration was not created")
  let body ← take (HttpClient.jsonBody cfg r)
  dialogue cfg (blue cfg "Trust configuration created successfully for " ++ reset cfg p.name ++
    blue cfg " with the following settings:")
  display cfg p.name body provider.key

def revoke (loaded : Loaded) (name id : String) : Run Unit := do
  let cfg := loaded.config
  if id.isEmpty then
    throw (commandError cfg "" "ID of the trusted relationship to revoke must be specified with the --id option")
  let suffix := reset cfg name ++ blue cfg " with id " ++ reset cfg id
  dialogue cfg (blue cfg "Attempting to revoke trusted configuration for package " ++ suffix)
  let dry := cfg.flag "dry-run"
  let some (path,action) := revocation dry id | do
    unless dry do throw (commandError cfg "ETRUSTUNSAFE" "Invalid trust identifier")
    return
  let ep ← endpoint loaded name path true
  let some _ ← write (← start loaded "trust") ep action true |
    throw (commandError cfg "ETRUST" "Trust configuration was not revoked")
  dialogue cfg (blue cfg "Revoked trusted configuration for package " ++ suffix)

def execute (loaded : Loaded) (doc : CommandDoc) (args : Definitions.Parsed) : Run Result := do
  let cfg := loaded.config
  let arg := args.positional.headD ""
  let pkg := match ← readDocument cfg (loaded.paths.base cfg.isGlobal) with
    | .ok data => data.content
    | .error _ => Json.null
  match doc.name with
  | "github" => create loaded .github arg args.flags pkg
  | "gitlab" => create loaded .gitlab arg args.flags pkg
  | "circleci" => create loaded .circleci arg args.flags pkg
  | _ =>
    let name := if arg.isEmpty then pkg.text "name" else arg
    if name.isEmpty then throw (commandError cfg ""
      "Package name must be specified either as an argument or in the package.json file")
    if doc.name == "revoke" then revoke loaded name (text args.flags "id")
    else
      let ep ← endpoint loaded name "trust" false
      let r ← otpRead (← start loaded "trust") ep.request true
      display cfg name (← take (HttpClient.jsonBody cfg r))
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (raw queued : List String)
    (record : Trace.Event → IO Unit) : IO Result := do
  let cfg := loaded.config
  let parsed ← match Definitions.scan cfg doc raw 1 queued with
    | .error err => return err
    | .ok parsed => pure parsed
  let mut messages := ""
  for warning in parsed.warnings do
    if cfg.traceId.isSome then record (Trace.event .warn warning "")
    else messages := messages ++ warnText cfg warning
  let result ← match Definitions.project cfg doc parsed with
    | .error err => pure err
    | .ok args => do
      let start ← IO.monoMsNow
      let r ← RegistryAPI.run (execute loaded doc args)
      record (Trace.timed ("command:" ++ doc.path.replace " " ":") start (← IO.monoMsNow))
      pure r
  return {result with stderr := messages ++ result.stderr}

end Vnpm.TrustCommand
