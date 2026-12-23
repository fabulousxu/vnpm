import Vnpm.Api.ArbIdealExtensions
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.ModuleRules

namespace Vnpm.Api.ArbIdealExtensions
open ArbDecision Resolver

theorem disk_update (read : String → Bool) :
    follow read (rules.get "refresh") =
      .bool (read "disk" && read "changed") := by
  change follow read (refresh.encode id Json.bool) = _
  simp [refresh,ArbNodeFlags.wire_any]

theorem excluded (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "project" || read "workspace" || read "top" || (read "module" && read "link")) := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem prior_or_probe (read : String → Bool) :
    follow read (rules.get "affected") =
      .bool (read "prior" || read "matches") := by
  change follow read (affected.encode id Json.bool) = _
  simp [affected,ArbNodeFlags.wire_any]

theorem no_disk (read : String → Bool) (h : read "disk" = false) :
    refresh.trace read = ["disk"] ∧ follow read (rules.get "refresh") = .bool false := by
  simp [refresh,anyOf,alternatives,requireAll,Tree.trace,disk_update,h]

theorem no_probe (read : String → Bool) (h : read "prior") :
    affected.trace read = ["prior"] ∧ follow read (rules.get "affected") = .bool true := by
  simp [affected,anyOf,alternatives,requireAll,Tree.trace,prior_or_probe,h]

theorem link_module_only (read : String → Bool) :
    "link" ∈ skip.trace read ↔
    read "project" = false ∧ read "workspace" = false ∧ read "top" = false ∧ read "module" := by
  cases p : read "project" <;> cases w : read "workspace" <;> cases t : read "top" <;>
    cases m : read "module" <;> cases l : read "link" <;>
      simp [skip,anyOf,alternatives,requireAll,Tree.trace,p,w,t,m,l]

theorem stack : (rules.get "layers").items = [.str "npm",.str "package"] ∧
    (rules.get "layers").items.Nodup ∧ rules.get "memoize" = .bool false := by
  refine ⟨rfl,?_,rfl⟩
  change [Json.str "npm",.str "package"].Nodup
  simp

def inputs (n : Graph.Node) (moduleLayer prior matchesRule : Bool) : String → Bool
  | "project" => n.isRoot
  | "workspace" => n.workspace
  | "top" => n.isTop
  | "module" => moduleLayer
  | "link" => n.isLink
  | "prior" => prior
  | "matches" => matchesRule
  | _ => false

theorem package_stale (n : Graph.Node) (t : Package.Extensions.Table) :
    let read := inputs n false n.extensionApplied.isSome (t.wouldMatch n.packageName n.version)
    (follow read (rules.get "skip") = .bool false ∧ follow read (rules.get "affected") = .bool true) ↔
      ExtensionRules.stale t n := by
  intro read
  simp [excluded,prior_or_probe,read,inputs,ExtensionRules.stale,and_assoc]

theorem module_candidate (n : Graph.Node) (m : Bool) :
    follow (inputs n true n.moduleApplied.isSome m) (rules.get "skip") = .bool false ↔
      ModuleRules.eligible n := by
  simp [excluded,inputs,ModuleRules.eligible,and_assoc]

theorem module_stale (n : Graph.Node) (plan : ModuleRules.Plan) (test : Bool)
    (absent : plan.hash = none → test = false) :
    let read := inputs n true n.moduleApplied.isSome test
    (plan.refresh ∧ follow read (rules.get "skip") = .bool false ∧
      follow read (rules.get "affected") = .bool true) ↔
      ModuleRules.action plan n = .refetch ∨ (ModuleRules.action plan n = .probe ∧ test) := by
  intro read
  dsimp only [read]
  rw [module_candidate,prior_or_probe,ModuleRules.refetch_iff,ModuleRules.probe_iff]
  cases a : n.moduleApplied <;> cases k : plan.hash <;> simp_all [inputs,and_assoc]

theorem digest_change (s : Lockfile.State) (d : Option String) :
    follow (fun k => if k == "disk" then s.loaded else !ExtensionRules.sameHash s.npmExtension d)
      (rules.get "refresh") = .bool (ModuleRules.plan false s d).refresh := by
  rw [disk_update]
  rfl

end Vnpm.Api.ArbIdealExtensions
