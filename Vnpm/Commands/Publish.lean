import Vnpm.Registry.ReleaseCheck
import Vnpm.Registry.DistTag
import Vnpm.Runtime.PackCommand
import Vnpm.Runtime.PublishManifest
import Vnpm.Runtime.Publication
import Vnpm.Runtime.Oidc

namespace Vnpm.PublishCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry Vnpm.Archive

structure Context where
  pack : PackCommand.Context
  builtins : List String
  seen : IO.Ref (List TarLog.Notice)

def Context.cmd (c : Context) := c.pack.session.command
def Context.stage (c : Context) := c.cmd == "stage"
def Context.cfg (c : Context) := c.pack.cfg

def unwrap {α} (cfg : Layers) (answer : Except Package.Spec.Error α) : Run α :=
  take (answer.mapError fun e => commandError cfg e.code e.message)

def flush : Run Unit := do
  let out ← getThe Output
  Script.standard out.text
  Script.diagnostic out.errors
  set ({} : Output)

def packing {α} (work : DiffSource.Run α) : Run α := do
  let (out,notes) ← work.run.run ""
  log notes
  take out

def notices (c : Context) (items : List TarLog.Notice) : Run Unit := do
  let seen ← c.seen.get
  let fresh := if ["verbose","silly"].contains (c.cfg.string "loglevel") then items
    else items.filter (!seen.contains ·)
  c.seen.set (fresh ++ seen)
  log (TarLog.render c.cfg fresh)

def warning (c : Context) (lines : List String) : Run Unit := do
  let name := paint (c.cfg.string "color" == "always") "94" "39" c.cmd
  log (logLines c.cfg "warn" (String.intercalate "\n" (lines.map fun s => name ++ " " ++ s)))

def corrected (c : Context) (changes : List String) : Run Unit := do
  if changes.isEmpty then return
  warning c (["npm auto-corrected some errors in your package.json when publishing.  " ++
    "Please run \"npm pkg fix\" to address these errors.","errors corrected:"] ++ changes)

/-- The second read is intentional. A lifecycle script may have changed
    the package identity, tag, registry, private flag or root policy. -/
def manifest (c : Context) (source : Package.Spec.Result) (finalRead : Bool) : Run Json := do
  let cfg := c.cfg
  let pkg ← if source.type == "directory" then do
      let dir := source.fetch?.getD ""
      let doc ← take (← readDocument cfg dir)
      match doc.content with
      | .obj _ | .arr _ | .null | .bool false | .str "" => pure ()
      | raw =>
        if Package.Update.truthy raw then throw (commandError cfg ""
          ("Cannot use 'in' operator to search for 'bundleDependencies' in " ++ Inspect.asString raw))
      let (answer,messages) ← Publishing.inspect dir doc.content c.builtins
      let prepared ← value cfg answer
      for msg in messages.toList.take 1 do log (HttpClient.warnTar cfg "package-json" msg)
      if finalRead then corrected c prepared.corrections
      for msg in messages.toList.drop 1 do log (HttpClient.warnTar cfg "package-json" msg)
      pure prepared.manifest
    else packing (Runtime.Publication.manifest c.pack source)
  if finalRead then
    for (key,_) in ReleaseCheck.fields cfg pkg do log (publishUnknown cfg key)
  unwrap cfg (Publish.checkProject pkg)
  return pkg

def lifecycle (c : Context) (source : Package.Spec.Result) (pkg : Json) (event : String) : Run Unit := do
  if source.type != "directory" || (PackPlan.hook (c.cfg.flag "ignore-scripts") pkg event).isNone then return
  flush
  let loaded := {c.pack.loaded with config := PackPlan.setFlag c.cfg "foreground-scripts" (.flag true)}
  packing (PackCommand.script {c.pack with loaded} (source.fetch?.getD "") pkg event)

/-- A read error is non-fatal in npm's advisory version check. The write
    still has its own transport and registry response checks. -/
def prior (cl : HttpClient.Client) (resolved : Package.Spec.Result) : Run (List SemVer.Version) := do
  match ← cl.preferOnline.packument resolved.request false false with
  | .ok doc => log doc.notice; return ReleaseCheck.history doc.data
  | .error e => log e.notice; return []

def needAuth (cfg : Layers) (text : String) :=
  RegistryError.describe cfg "ENEEDAUTH" text "You need to authorize this machine using `npm login`" "need auth"

def options (c : Context) (cfg : Layers) (base : String) : Publish.Options :=
  {registry := base, nodeVersion := c.pack.cl.platform.node
   npmVersion := some (cfg.string "npm-version"), defaultTag := cfg.string "tag" "latest",
   access := if cfg.string "access" == "private" then .str "restricted"
      else ((cfg.get "access").map Value.json).getD .null, stage := c.stage}

def submit (c : Context) (cl : HttpClient.Client) (opts : Publish.Options) (pkg : Json)
    (bytes : Publish.Payload) (grant : Option Oidc.Grant) : Run (Option Json) := do
  let cfg := cl.cfg
  if cfg.flag "dry-run" then return none
  unwrap cfg (Publish.publishable pkg)
  let name := pkg.text "name"
  if c.builtins.contains name then
    log (HttpClient.warnTar cfg "package-json" (Package.Fix.ident pkg ++ " Package name \"" ++
      name ++ "\" conflicts with a Node.js built-in module name"))
  let release ← unwrap cfg (Publish.prepare c.pack.source pkg opts)
  let doc ← packing (Runtime.Publication.body cfg release opts bytes)
  if cfg.flag "provenance" || !(cfg.string "provenance-file").isEmpty ||
      (grant.isSome && (cfg.find "provenance").any (·.1 == .defaults)) then
    throw (commandError cfg "ENOTSUP" "A trusted provenance provider is required before publishing")
  let some op := Publish.request c.stage (cfg.flag "dry-run") release doc | return none
  let ep : Endpoint := {base := opts.registry, path := op.path, id := release.spec.format}
  let some res ← write cl ep op.change | return none
  if !c.stage then return none
  let obj ← take (HttpClient.jsonBody cfg res)
  if obj == .null then throw (commandError cfg "" "Cannot read properties of null (reading 'stageId')")
  return (obj.get? "stageId").filter Package.Update.truthy

def authorize (c : Context) (pkg : Json) (settings : Layers) (workspace : Bool)
    (bytes : Publish.Payload) : Run (Option Json) := do
  let cfg := c.cfg
  let tag := cfg.string "tag" "latest"
  let resolved ← unwrap cfg (Publish.resolve c.pack.source pkg)
  let _ ← spec c.pack.loaded (pkg.text "name" ++ "@" ++ tag)
  let base := HttpClient.registry settings resolved.request.scope?
  if (Address.parse base).isNone then throw (commandError cfg "ERR_INVALID_URL" "Invalid URL")
  let opts := options c settings base
  let client := {c.pack.cl with cfg := settings}
  let grant ← HttpClient.exchangeFor c.pack.loaded client resolved.request
  let cl := client.withToken grant
  let registry := redact base
  if workspace && Package.Update.truthy (pkg.get "private") then
    let e := Publish.privatePackage true
    throw (commandError cfg e.code e.message)
  let dry := cfg.flag "dry-run"
  if !ReleaseCheck.hasAuth cl.cfg base then
    let msg := "This command requires you to be logged in to " ++ registry
    if !dry then throw (needAuth cfg msg)
    warning c [msg ++ " (dry-run)"]
  if !cfg.flag "force" then
    let versions ← prior cl resolved
    value cfg (ReleaseCheck.check (pkg.text "version") (ReleaseCheck.implicitTag cfg pkg) versions)
  let access := if opts.access == .null then "default" else Inspect.asString opts.access
  let verb := if c.stage then "Staging" else "Publishing"
  let text := verb ++ " to " ++ registry ++ " with tag " ++ tag ++ " and " ++ access ++ " access"
  notices c [("",some (text ++ if dry then " (dry-run)" else ""))]
  submit c cl opts pkg bytes grant

/-- Foreground child input flushes queued JSON after the process exits,
    including the case where that process failed. Queue it in the same
    session as prepack, prepare and the publication hooks. -/
def record (c : Context) (name : String) (listing : Json) : Run Unit := do
  let pending := c.pack.session.pending
  let previous ← pending.get
  let values ← if previous.isEmpty then pure (Json.obj []) else value c.cfg (Json.parse previous)
  pending.set ((values.set name listing).render "  " ++ "\n")

def publish (c : Context) (target : Target) : Run Unit := do
  let cfg := c.cfg
  let tag := cfg.string "tag" "latest"
  let _ ← value cfg (DistTag.checkTag tag)
  let source ← spec c.pack.loaded target.path
  let first ← manifest c source false
  let initial := ReleaseCheck.overlay cfg cfg first
  lifecycle c source first "prepublishOnly"
  flush
  let data ← packing (PackCommand.build c.pack source true)
  let report ← packing (PackCommand.inspect cfg first data)
  let finalRead ← manifest c source true
  let pkg ← packing (Runtime.Publication.reconcile cfg source first finalRead data)
  let settings := ReleaseCheck.overlay cfg initial pkg
  value cfg (ReleaseCheck.prerelease (pkg.text "version") (ReleaseCheck.implicitTag cfg pkg) (cfg.flag "force"))
  notices c (TarLog.events cfg report)
  let id ← authorize c pkg settings target.workspace.isSome ⟨data,report.shasum,report.integrity⟩
  if cfg.flag "json" then
    let listing := report.json.assign "stageId" id
    record c report.name listing
  lifecycle c source pkg "publish"
  lifecycle c source pkg "postpublish"
  if !cfg.flag "json" && cfg.string "loglevel" != "silent" then
    let detail := if c.stage then
        (id.map fun x => " (staged with id " ++ Inspect.asString x ++ ")").getD " (staged)"
      else ""
    emit ("+ " ++ report.id ++ detail)
    if c.stage then notices c [(c.cmd,some ("package " ++ report.id ++ " has been staged with tag " ++ tag))]

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) (pending : IO.Ref String) :
    Run Result := do
  let cfg := loaded.config
  let cmd := if doc.parent == "stage" then "stage" else "publish"
  let (jobs,members) ← match PackPlan.select (Workspaces.requested cfg) args with
    | .direct specs warn =>
      if warn then log (logLines cfg "warn" (paint (cfg.string "color" == "always") "94" "39"
        "Ignoring workspaces for specified package(s)"))
      let [raw] := specs | throw (usageError cfg doc doc.parent)
      pure ([Target.mk raw none],[])
    | .members _ =>
      let targets ← take (← Vnpm.Runtime.targets loaded)
      pure (targets,targets.map Target.path)
  let cl ← start loaded cmd
  let session := { (← Script.session cmd) with pending }
  let pack : PackCommand.Context := {loaded,cl,session,members}
  let facts ← value cfg (← nodeInfo loaded.ctx)
  let c : Context := ⟨pack,facts.builtins,← IO.mkRef []⟩
  for job in jobs do
    try publish c job
    catch e =>
      let some name := job.workspace | throw e
      if e.errorCode != "EPRIVATE" then throw e
      let color := cfg.string "color" == "always"
      warning c ["Skipping workspace " ++ paint color "36" "39" name ++ ", marked as " ++ paint color "1" "22" "private"]
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let pending ← IO.mkRef ""
  let result ← RegistryAPI.run (execute loaded doc args pending)
  let text ← pending.get
  if text.isEmpty then return result
  if result.stdout.isEmpty then return {result with stdout := text}
  match Json.parse text, Json.parse result.stdout with
  | .ok values, .ok errors =>
    return {result with stdout := (Json.object (values.fields ++ errors.fields)).render "  " ++ "\n"}
  | _, _ => return {result with stdout := text ++ result.stdout}

end Vnpm.PublishCommand
