import Vnpm.Registry.Stage
import Vnpm.Runtime.StageDownload
import Vnpm.CLI.KeyValues
import Vnpm.Runtime.Mfa

namespace Vnpm.StageCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.Stage

def item (cfg : Layers) (entry : Json) : Run Unit := do
  if entry == .null then throw (commandError cfg "" "Cannot destructure property 'id' of 'item' as it is null.")
  let text := KeyValues.render (cfg.string "color" == "always") (fields entry)
  unless text.isEmpty do emit text

def endpoint (cl : HttpClient.Client) (url : String) : Endpoint :=
  {base := HttpClient.registry cl.cfg,path := url}

def list (loaded : Loaded) (doc : CommandDoc) (cl : HttpClient.Client) (raw : String) : Run Unit := do
  let cfg := cl.cfg
  let filter ← if raw.isEmpty then pure none else do
    let p ← spec loaded raw
    if p.request.rawSpec != "*" then
      throw (usageError cfg doc doc.parent "Version specifiers are not supported for listing staged packages")
    pure p.request.name
  let mut all := #[]
  let mut page := 0
  repeat
    let data ← read cl (endpoint cl (listPath page filter))
    let batch ← value cfg (items data)
    let (next,done) := Registry.Stage.append all batch (limit data)
    all := next
    if done then break
    page := page + 1
  if cfg.flag "json" then return ← emit ((Json.arr all.toList).render "  ")
  if all.isEmpty then return ← emit (Registry.Stage.empty filter)
  for h : i in [:all.size] do
    if i > 0 then emit ""
    item cfg all[i]

def decideStage (cl : HttpClient.Client) (id : String) (decision : Registry.Stage.Decision) : Run Unit := do
  let cfg := cl.cfg
  let some (url,action) := decision.request id (cfg.flag "dry-run") | do
    log (logLines cfg "warn" "Dry run, no staged package changed")
    return
  log (ScriptLog.line cfg "notice" "" (decision.notice id))
  if decision == .reject then
    log (logLines cfg "warn" "Rejecting will permanently delete this staged publish record and tarball from the registry.")
  let some res ← write cl (endpoint cl url) action true | return
  if decision == .approve then discard (take (HttpClient.jsonBody cfg res))
  emit (decision.message id)

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let cl ← start loaded doc.parent
  let id := args.headD ""
  if doc.name == "list" then
    list loaded doc cl id
    return {}
  if !args.tail.isEmpty then
    let plural := if args.tail.length > 1 then "s" else ""
    throw (usageError cfg doc doc.parent ("Unknown positional argument" ++ plural ++ ": " ++
      String.intercalate ", " args.tail))
  if id.isEmpty then throw (usageError cfg doc doc.parent "Missing required <stage-id>")
  if !Uuid.valid id then throw (commandError cfg "" "stage-id must be a valid UUID")
  match doc.name with
  | "view" =>
    let data ← read cl (endpoint cl (path id))
    if cfg.flag "json" then emit (data.render "  ") else item cfg data
  | "download" => Staged.download loaded cl (endpoint cl (path id ++ "/tarball")) id
  | "approve" => decideStage cl id .approve
  | "reject" => decideStage cl id .reject
  | _ => throw (usageError cfg doc doc.parent)
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.StageCommand
