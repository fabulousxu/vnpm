import Vnpm.Registry.DistTag
import Vnpm.Runtime.Oidc
import Vnpm.Runtime.PackageFacts
import Vnpm.CLI.SpecLog
import Vnpm.CLI.RegistryTrace
import Vnpm.Runtime.Mfa

namespace Vnpm.DistTagCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.DistTag

def addEvent (name tag version : String) : Trace.Event :=
  Trace.event .verbose "dist-tag add"
    (Trace.registryField tag ++ " to " ++ Trace.registryField name ++ "@" ++ Trace.registryField version)

def removeEvent (name tag : String) (missing := false) : Trace.Event :=
  let phrase := if missing then " is not a dist-tag on " else " from "
  Trace.event (if missing then .info else .verbose) "dist-tag del"
    (Trace.registryField tag ++ phrase ++ Trace.registryField name)

/-- Show only the original tag listing URL. A response or redirect cannot
    choose the URL shown by the command. Check the name before escaping it. -/
def httpEvent (base name url : String) (r : Registry.Http.Response) (elapsed : Nat)
    (state : Registry.FetchLog.CacheState) : Trace.Event :=
  let dest := Trace.registryPath base name url
  let key := if state == .hit then "cache" else "fetch"
  let line := Registry.FetchLog.line "GET" {r with url := dest} elapsed state
  Trace.event .http key (line.dropPrefix (key ++ " ")).toString

/-- Use the same cache lookup and save as Client.fetch, retaining the actual
    cache decision for the HTTP diagnostic, including a hit or revalidation. -/
private def readTags (cl : HttpClient.Client) (ep : Endpoint) (name : String) : Run Json := do
  unless Trace.visible (displayLevel cl.cfg) false .http do return ← read cl ep
  let req := ep.request
  let started ← IO.monoMsNow
  let outcome ← match ← cl.receiveWithState req with
    | .error e => pure (.error e)
    | .ok (r,state) => do
      cl.completed "GET" r started state
      log (Trace.terminal cl.cfg (httpEvent ep.base name req.url r ((← IO.monoMsNow) - started) state))
      pure (.ok (← cl.save req r))
  take (HttpClient.jsonBody cl.cfg (← response cl req outcome))

def getTags (cl : HttpClient.Client) (p : Package.Spec.Result) : Run Json.Fields := do
  let name := p.request.name.getD "undefined"
  let data ← readTags cl (RegistryAPI.package cl p (path p)) name
  value cl.cfg (extract name data)

def list (loaded : Loaded) (cl : HttpClient.Client) (raw : String) : Run Unit := do
  let p ← spec loaded raw
  try
    let current ← cl.forPackage loaded p.request
    let tags ← getTags current p
    emit (String.intercalate "\n" (lines tags))
  catch e =>
    let info := SpecLog.render loaded.ctx.cwd cl.cfg.logColor p
    log (ScriptLog.line cl.cfg "error" "dist-tag ls" ("Couldn't get dist-tag data for " ++ info))
    throw e

def change (loaded : Loaded) (doc : CommandDoc) (cl : HttpClient.Client) (cmd : Registry.DistTag.Command) :
    Run Unit := do
  let cfg := cl.cfg
  let p ← spec loaded cmd.package
  let name := p.request.name.getD ""
  let version := p.request.rawSpec
  let mut tag := cmd.tag.getD "undefined"
  if cmd.action == .add then
    tag := (cmd.tag.filter (!·.isEmpty)).getD (cfg.string "tag" "latest")
    log (Trace.terminal cfg (addEvent (p.request.name.getD "undefined") tag version))
    let _ ← spec loaded (p.request.name.getD "undefined" ++ "@" ++ tag)
    if name.isEmpty || version.isEmpty || tag.isEmpty then
      throw (usageError cfg doc "" "must provide a spec with a name and version, and a tag to add")
    tag ← value cfg (checkTag tag)
  else
    log (Trace.terminal cfg (removeEvent (p.request.name.getD "undefined") tag))
    if name.isEmpty then throw (usageError cfg doc)
  let cl ← cl.forPackage loaded p.request
  let tags ← getTags cl p
  let edit ← if cmd.action == .add then do
      let some edit := add tags tag version | do
        log (HttpClient.warnTar cfg "dist-tag add" (tag ++ " is already set to version " ++ version))
        return
      pure edit
    else do
      let result := remove tags name tag
      if let .error _ := result then log (Trace.terminal cfg (removeEvent name tag true))
      value cfg result
  let target ← take ((writePath (path p) tag).mapError (commandError cfg "EINVALIDTAGNAME"))
  if (← write cl (RegistryAPI.package cl p target) edit.change).isNone then
    log (HttpClient.warnTar cfg "dist-tag" "Dry run, no tag changed")
  emit (edit.text name tag)

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let ws := Workspaces.requested cfg
  let cmd := parse args
  if ws && !cmd.any members then
    log (HttpClient.warnTar cfg "dist-tag" "Ignoring workspaces for specified package")
  let some cmd := cmd | throw (usageError cfg doc)
  let cl ← start loaded doc.path
  if ws && members cmd then
    let targets ← take (← Vnpm.Runtime.targets loaded)
    let mut status := 0
    for name in targets.filterMap (·.workspace) do
      emit (name ++ ":")
      try list loaded cl name
      catch _ => status := 1
    return {exitCode := status}
  if cmd.action == .list then
    let mut raw := cmd.package
    if raw.isEmpty then
      if cfg.isGlobal then throw (usageError cfg doc)
      let dir := loaded.paths.localPrefix
      let manifest ← take (← readDocument cfg dir)
      let pkg ← normalizedPackage dir manifest.content
      raw := pkg.text "name"
      if raw.isEmpty then throw (usageError cfg doc)
    list loaded cl raw
  else change loaded doc cl cmd
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.DistTagCommand
