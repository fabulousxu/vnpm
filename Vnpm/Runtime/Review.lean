import Vnpm.Lifecycle.Review
import Vnpm.Runtime.Trees
import Vnpm.Install.Command

namespace Vnpm.Runtime.Review

open Graph CLI Config Lifecycle Lifecycle.Review Lifecycle.ScriptIdentity

def configure (loaded : Loaded) (skipProject := false) : IO (Except Result AllowScripts.Resolution) := do
  let cfg := loaded.config
  let pkg ← if skipProject || cfg.isGlobal then pure Json.null else
    pure ((← readPackage loaded.paths.localPrefix).toOption.getD .null)
  let ctx : Package.Spec.Context := ⟨loaded.paths.localPrefix,loaded.ctx.home⟩
  return (AllowScripts.resolve ctx cfg pkg skipProject).mapError (commandError cfg "EALLOWSCRIPTS")

/-- Packing and diff are not project installs. Recover the persistent
    policy independently, so command-local grants cannot erase a denial. -/
def packing (loaded : Loaded) : IO (Except Result AllowScripts.Resolution) :=
  let cfg := [Source.cli,.env].foldl (fun config src =>
    let layer := config.atSource src
    config.set src {layer with bindings := layer.bindings.filter (·.1 != "allow-scripts")}) loaded.config
  configure {loaded with config := cfg}

def warnings (cfg : Layers) (policy : AllowScripts.Resolution) :=
  String.join (policy.warnings.map (Install.Command.warning cfg "install-scripts"))

def options (cfg : Layers) (policy : AllowScripts.Resolution) : Lifecycle.Review.Options :=
  {entries := policy.entries, ignore := cfg.flag "ignore-scripts"
   bypass := cfg.flag "dangerously-allow-all-scripts"}

def binding (path : String) : IO Bool := do
  let .ok stat ← (System.FilePath.mk path / "binding.gyp").metadata.toBaseIO | return false
  return stat.type == .file

def detect (pkg : Json) (path : String) (registry : Bool) : IO Json.Fields := do
  let gyp ← if considerGyp pkg then binding path else pure false
  let fallback := (explicit pkg registry).isEmpty && Lockfile.Rebuild.script pkg
  let disk ← if fallback || (gyp && Package.Update.truthy (pkg.get "version")) then do
      let (data,error) ← Actual.readManifest path
      match error with
      | none => pure (Disk.manifest data)
      | some err => pure (if ["ENOENT","ENOTDIR"].contains err.code then .missing else .unreadable)
    else pure Disk.missing
  return enumerate pkg registry gyp disk

def scripts (n : Node) (registry : Bool) : IO Json.Fields :=
  detect n.pkg n.path registry

/-- For pruning, retain script-free packages to distinguish absent packages
    from unused grants. Otherwise return unreviewed packages only. -/
def collect (t : Tree) (o : Lifecycle.Review.Options) (pruning := false) : IO (List Entry) := do
  if !pruning && !enabled o then return []
  let idx := linkIndex t
  let mut found := []
  for n in t.all do
    let s := subject t idx n
    if !(if pruning then candidate o t n s else pending o t n s) then continue
    let events ← scripts n s.registry
    if pruning || !events.isEmpty then found := (⟨n,s,events⟩ : Entry) :: found
  return found.reverse

end Vnpm.Runtime.Review
