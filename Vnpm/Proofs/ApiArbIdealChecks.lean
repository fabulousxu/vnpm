import Vnpm.Api.ArbIdealChecks
import Vnpm.Proofs.ApiArbInstallChecks
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealChecks
open ArbDecision Resolver Package

theorem required_case (read : String → Bool) :
    follow read (rules.get "required") = .bool (!read "optional" && !read "omit") := by
  change follow read (required.encode id Json.bool) = _
  rw [ArbEdge.follow_correct required id Json.bool read (by intro; rfl)]
  cases h : read "optional" <;> cases i : read "omit" <;> simp [required,Tree.run,h,i]

theorem optional_case (read : String → Bool) :
    follow read (rules.get "active") = .bool (read "optional" && !read "inert") := by
  change follow read (active.encode id Json.bool) = _
  rw [ArbEdge.follow_correct active id Json.bool read (by intro; rfl)]
  cases h : read "optional" <;> cases i : read "inert" <;> simp [active,Tree.run,h,i]

theorem dev_engines (read : String → Bool) :
    follow read (rules.get "dev") =
      .bool (read "root" && read "devEngines") := by
  change follow read (dev.encode id Json.bool) = _
  simp [dev,ArbNodeFlags.wire_any]

theorem response (read : String → Bool) :
    follow read (rules.get "failure") =
      .str (if read "internal" then "stop" else if read "optional" then "disable"
        else if read "strict" then "stop" else "warn") := by
  change follow read (failure.encode id (Json.str ∘ Response.name)) = _
  rw [ArbEdge.follow_correct failure id _ read (by intro; rfl)]
  cases h : read "internal" <;> cases o : read "optional" <;> cases s : read "strict" <;>
    simp [failure,Tree.run,h,o,s,Response.name]

theorem no_double_check (read : String → Bool)
    (h : follow read (rules.get "required") = .bool true) :
    follow read (rules.get "active") = .bool false := by
  simp [required_case] at h
  simp [optional_case,h.1]

theorem optional_ignores_omit (read : String → Bool) (h : read "optional") :
    required.trace read = ["optional"] ∧ active.trace read = ["optional","inert"] := by
  simp [required,active,Tree.trace,h]

theorem engine_ignores_other_dev (read : String → Bool) (h : read "root" = false) :
    dev.trace read = ["root"] ∧ follow read (rules.get "dev") = .bool false := by
  simp [dev,Tree.trace,anyOf,alternatives,requireAll,dev_engines,h]

theorem optional_ignores_strict (read : String → Bool)
    (ok : read "internal" = false) (h : read "optional") :
    failure.trace read = ["internal","optional"] ∧
    follow read (rules.get "failure") = .str "disable" := by
  simp [failure,Tree.trace,response,ok,h]

theorem internal_error (read : String → Bool) (h : read "internal") :
    failure.trace read = ["internal"] ∧ follow read (rules.get "failure") = .str "stop" := by
  simp [failure,Tree.trace,response,h]

def fields (s : Settings) (t : Graph.Tree) (n : Graph.Node) (inert : Graph.Locations) : String → Bool
  | "root" => n.isRoot
  | "devEngines" => Update.truthy (n.pkg.get "devEngines")
  | "optional" => (t.flagsAt n.location).optional
  | "omit" => shouldOmit t n s.omitted
  | "strict" => s.engineStrict
  | "inert" => inert.contains n.location
  | _ => false

theorem native_packages (s : Settings) (t : Graph.Tree) (n : Graph.Node) (inert : Graph.Locations) :
    follow (fields s t n inert) (rules.get "required") =
      .bool (!(t.flagsAt n.location).optional && !shouldOmit t n s.omitted) ∧
    follow (fields s t n inert) (rules.get "active") =
      .bool ((t.flagsAt n.location).optional && !inert.contains n.location) := by
  rw [required_case,optional_case]
  exact ⟨rfl,rfl⟩

theorem native_required_engine (s : Settings) (t : Graph.Tree) (n : Graph.Node) (inert : Graph.Locations) :
    (follow (fields s t n inert) (rules.get "dev") = .bool true ∨
      ArbInstallChecks.engines (.str s.node) (.str s.npm) ((n.pkg.get "engines").get "node")
        ((n.pkg.get "engines").get "npm") s.placement.force = true) ↔ engineOk s n = true := by
  rw [dev_engines,ArbInstallChecks.both_engines]
  simp [fields,engineOk]

theorem native_target (s : Settings) (n : Graph.Node) :
    (ArbInstallChecks.engines (.str s.node) (.str s.npm) ((n.pkg.get "engines").get "node")
      ((n.pkg.get "engines").get "npm") false && Platform.platformOk n.pkg s.target) =
        compatible s n := by
  rw [ArbInstallChecks.both_engines]
  rfl

end Vnpm.Api.ArbIdealChecks
