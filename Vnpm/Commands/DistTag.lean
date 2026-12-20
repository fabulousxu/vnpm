import Vnpm.Registry.DistTag
import Vnpm.Runtime.Oidc
import Vnpm.Runtime.PackageFacts
import Vnpm.CLI.SpecLog
import Vnpm.Runtime.Mfa

namespace Vnpm.DistTagCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.DistTag

def getTags (cl : HttpClient.Client) (p : Package.Spec.Result) : Run Json.Fields := do
  let data ← read cl (RegistryAPI.package cl p (path p))
  value cl.cfg (extract (p.request.name.getD "undefined") data)

def list (loaded : Loaded) (cl : HttpClient.Client) (raw : String) : Run Unit := do
  let p ← spec loaded raw
  try
    let current ← cl.forPackage loaded p.request
    let tags ← getTags current p
    emit (String.intercalate "\n" (lines tags))
  catch e =>
    let info := SpecLog.render loaded.ctx.cwd (cl.cfg.string "color" == "always") p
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
    let _ ← spec loaded (p.request.name.getD "undefined" ++ "@" ++ tag)
    if name.isEmpty || version.isEmpty || tag.isEmpty then
      throw (usageError cfg doc "" "must provide a spec with a name and version, and a tag to add")
    tag ← value cfg (checkTag tag)
  else if name.isEmpty then throw (usageError cfg doc)
  let cl ← cl.forPackage loaded p.request
  let tags ← getTags cl p
  let edit ← if cmd.action == .add then do
      let some edit := add tags tag version | do
        log (HttpClient.warnTar cfg "dist-tag add" (tag ++ " is already set to version " ++ version))
        return
      pure edit
    else value cfg (remove tags name tag)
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
