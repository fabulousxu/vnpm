import Vnpm.Registry.Owner
import Vnpm.Runtime.AccountRequest
import Vnpm.Commands.View
import Vnpm.Runtime.Mfa

namespace Vnpm.OwnerCommand

open Config CLI Vnpm.Runtime Registry.Owner RegistryAPI

def localName (loaded : Loaded) : IO (Option String) := do
  if loaded.config.isGlobal then return none
  let dir := loaded.paths.localPrefix
  let .ok doc ← readDocument loaded.config dir | return none
  return ((← normalizedPackage dir doc.content).get "name").string?.filter (!·.isEmpty)

def list (cl : HttpClient.Client) (p : Package.Spec.Result) (name : String) : Run Unit := do
  try
    let data ← take ((← ViewCommand.loadData cl p).mapError (·.result))
    log data.notice
    emit (redact (← value cl.cfg (Registry.Owner.format (data.data.get "maintainers"))))
  catch e =>
    log (ScriptLog.line cl.cfg "error" "owner ls" ("Couldn't get owner data " ++ redact name))
    throw e

private def checked {α} (cfg : Layers) (v : Except Problem α) : Run α :=
  take (v.mapError fun e => commandError cfg e.diagnostic.1 e.diagnostic.2)

private def update (cl : HttpClient.Client) (p : Package.Spec.Result) (u : Update) : Run Bool := do
  let cfg := cl.cfg
  let some op := u.submit (cfg.flag "dry-run") | do
    log (logLines cfg "warn" "Dry run, no package owners changed")
    return false
  let ep := RegistryAPI.package cl p u.path
  let fail := fun err => commandError cfg "EOWNERMUTATE" ("Failed to update package: " ++ Json.quote (redact err))
  let out ← try otpSubmit cl ep op catch err =>
    if err.errorCode == "ECANCELED" then throw (fail "canceled") else throw err
  match out with
  | .ok none => return false
  | .error err => throw (fail err.message)
  | .ok (some r) =>
    log (RegistryError.notice cfg (← cl.forDisplay r))
    if r.status >= 400 then throw (fail (RegistryError.cause r op.method.text).message)
    if r.status < 200 || r.status >= 300 then throw (fail "Invalid registry response")
    if r.json.isNone then throw (fail (HttpClient.invalidJson r))
    return true

def change (cl : HttpClient.Client) (p : Package.Spec.Result) (action : Action) (user : String) :
    Run Unit := do
  let cfg := cl.cfg
  let some name := p.request.name | throw (commandError cfg "EOWNERUNSAFE" "Registry package name required")
  unless p.source matches .registry _ do
    throw (commandError cfg "EOWNERUNSAFE" "Registry package name required")
  let profile ← try
    direct cl (RegistryAPI.package cl p (userPath user)).request
  catch e =>
    log (ScriptLog.line cfg "error" "owner mutate" ("Error getting user data for " ++ redact user))
    throw e
  if profile == .null then throw (commandError cfg "" Problem.missing.diagnostic.2)
  let pkg ← direct cl (HttpClient.packumentRequest cfg p.request true)
  if pkg == .null then throw (commandError cfg "" "Cannot set properties of null (setting '_contentLength')")
  let some u ← checked cfg (plan action user name profile pkg) | return
  if ← update cl p u then
    emit ((if action == .add then "+ " else "- ") ++ redact user ++ " (" ++ redact name ++ ")")

def one (loaded : Loaded) (doc : CommandDoc) (cl : HttpClient.Client) (op : String)
    (args : List String) (workspace : Option String) : Run Unit := do
  let usage := usageError loaded.config doc
  let listing := ["ls","list"].contains op
  let user := args.headD ""
  if !listing && (!["add","rm","remove"].contains op || user.isEmpty) then throw usage
  let raw := workspace.getD (if listing then user else args[1]?.getD "")
  let name ← if !raw.isEmpty then pure raw else do
    let some n ← localName loaded | throw usage
    pure n
  let p ← spec loaded name
  if listing then list cl p name else change cl p (if op == "add" then .add else .remove) user

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let cl ← start loaded "owner"
  let op := args.headD ""
  let rest := args.drop 1
  if Workspaces.requested cfg then
    let projects ← take (← Vnpm.Runtime.targets loaded)
    if (op == "ls" && !rest.isEmpty) || rest.length > 1 then
      if (cfg.read .defaults "workspace").bind (fun v => if v == .emptyList then none else some v) |>.isNone then
        log (logLines cfg "warn" "Ignoring specified workspace(s)")
      one loaded doc cl op rest none
    else
      for project in projects do one loaded doc cl op rest project.workspace
  else one loaded doc cl op rest none
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.OwnerCommand
