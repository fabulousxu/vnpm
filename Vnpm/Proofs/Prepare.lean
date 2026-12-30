import Vnpm.Lifecycle.Prepare

namespace Vnpm.Lifecycle.Prepare

theorem command_iff {p : Policy} {path : String} {pkg cmd : Json} :
    command p path pkg = some cmd ↔ allowed p path ∧
    (pkg.get "scripts").get? "prepare" = some cmd ∧ Package.Update.truthy cmd := by
  simp [command,guard,Option.bind_eq_some_iff]

theorem ignored (p : Policy) (path : String) (pkg : Json) :
    command {p with ignore := true} path pkg = none := by
  simp [command,allowed,guard]

theorem cached_suppresses_prepare (cfg : Config.Layers) (ctx : Package.Spec.Context)
    (entries : Json.Fields) (direct : List String) (path : String) (pkg : Json)
    (skip : cfg.flatIgnoreScripts) :
    command (policy cfg ctx entries direct) path pkg = none := by
  simp [command,allowed,policy,Config.Layers.ignorePackageScripts,skip,guard]

theorem refusal {p : Policy} {path : String} (pkg : Json) (normal : p.bypass = false)
    (denied : AllowScripts.verdict (subject p.ctx path) p.entries = some false) :
    command p path pkg = none := by
  simp [command,allowed,guard,normal,denied]

theorem requires_grant {p : Policy} {path : String} {pkg cmd : Json}
    (normal : p.bypass = false) (automatic : path ∉ p.direct) (run : command p path pkg = some cmd) :
    AllowScripts.verdict (subject p.ctx path) p.entries = some true := by
  cases h : AllowScripts.verdict (subject p.ctx path) p.entries with
  | none => simp [command_iff,allowed,normal,automatic,h] at run
  | some value =>
    cases value
    · exact absurd run (by rw [refusal pkg normal h]; simp)
    · rfl

theorem direct_default {p : Policy} {path : String} (direct : path ∈ p.direct)
    (unspecified : AllowScripts.verdict (subject p.ctx path) p.entries = none) :
    allowed p path = !p.ignore := by
  simp [allowed,unspecified,direct]

theorem registry_irrelevant (p : Policy) (path : String) (req : Package.Spec.Request)
    (c : Package.Spec.Constraint) (deny : Bool) :
    ScriptIdentity.registryMatch (subject p.ctx path) req c deny = false := by
  simp [ScriptIdentity.registryMatch,ScriptIdentity.registryNode,subject]

end Vnpm.Lifecycle.Prepare
