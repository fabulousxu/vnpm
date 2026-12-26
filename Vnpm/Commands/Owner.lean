import Vnpm.Registry.Owner
import Vnpm.CLI.RegistryTrace
import Vnpm.Runtime.AccountRequest
import Vnpm.Commands.View
import Vnpm.Runtime.Mfa

namespace Vnpm.OwnerCommand

open Config CLI Vnpm.Runtime Registry.Owner RegistryAPI

def requestEvent (action : Action) (user pkg : String) : Trace.Event :=
  Trace.event .verbose (if action == .add then "owner add" else "owner rm")
    (Trace.registryField user ++ " to " ++ Trace.registryField pkg)

/-- Only the owner's public lookup and package revision paths are eligible.
    Check each original component before URL encoding, and never trust a
    response to choose the printed URL. -/
def httpEvent (base component url : String) (r : Registry.Http.Response) (elapsed : Nat)
    (revision : Option String := none) : Trace.Event :=
  let dest := Trace.registryPath base component url revision
  let line := if revision.isSome then Registry.FetchLog.line "PUT" {r with url := dest} elapsed .none
    else Registry.FetchLog.line "GET" {r with url := dest} elapsed .skip
  Trace.event .http "fetch" (line.dropPrefix "fetch ").toString

/-- The profile and packument used to plan a change must always bypass the
    cache. Log the actual direct read without changing its redirect policy. -/
private def lookup (cl : HttpClient.Client) (base component : String) (req : Registry.Http.Request) :
    Run Json := do
  unless Trace.visible (displayLevel cl.cfg) false .http do return ← direct cl req
  let started ← IO.monoMsNow
  let outcome ← cl.direct req
  if let .ok r := outcome then
    log (Trace.terminal cl.cfg (httpEvent base component req.url r ((← IO.monoMsNow) - started)))
  let res ← response cl req outcome
  take (HttpClient.jsonBody cl.cfg res)

/-- For an already listed user npm displays the first maintainer's email,
    which can differ from the one returned by the profile lookup. -/
def unchanged? (action : Action) (user : String) (owners : List Json) : Option Trace.Event :=
  match action, owners.find? (hasName user) with
  | .add, some owner =>
    some (Trace.event .info "owner add" ("Already a package owner: " ++
      Trace.registryField user ++ " <" ++ Trace.registryField (Registry.Owner.display owner "email") ++ ">"))
  | .remove, none => some (Trace.event .info "owner rm" ("Not a package owner: " ++
    Trace.registryField user))
  | _, _ => none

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
  let started ← IO.monoMsNow
  let out ← try otpSubmit cl ep op catch err =>
    if err.errorCode == "ECANCELED" then throw (fail "canceled") else throw err
  match out with
  | .ok none => return false
  | .error err => throw (fail err.message)
  | .ok (some r) =>
    if Trace.visible (displayLevel cfg) false .http then
      log (Trace.terminal cfg (httpEvent ep.base u.package ep.request.url r
        ((← IO.monoMsNow) - started) (some u.revision)))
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
  let endpoint := RegistryAPI.package cl p (userPath user)
  let profile ← try
    lookup cl endpoint.base user endpoint.request
  catch e =>
    log (ScriptLog.line cfg "error" "owner mutate" ("Error getting user data for " ++ redact user))
    throw e
  if profile == .null then throw (commandError cfg "" Problem.missing.diagnostic.2)
  let pkg ← lookup cl endpoint.base name (HttpClient.packumentRequest cfg p.request true)
  if pkg == .null then throw (commandError cfg "" "Cannot set properties of null (setting '_contentLength')")
  let some u ← checked cfg (plan action user name profile pkg) | do
    if let some ev := unchanged? action user (pkg.get "maintainers").items then
      log (Trace.terminal cfg ev)
    return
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
  if listing then return ← list cl (← spec loaded name) name
  let action : Action := if op == "add" then .add else .remove
  log (Trace.terminal loaded.config (requestEvent action user name))
  change cl (← spec loaded name) action user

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
