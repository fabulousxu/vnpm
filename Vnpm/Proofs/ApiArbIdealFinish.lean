import Vnpm.Api.ArbIdealFinish
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealFinish
open ArbDecision Resolver.ExtensionRules

theorem target_only (read : String → Bool) :
    follow read (rules.get "member") =
      .bool (read "workspace" && read "target") := by
  change follow read (member.encode id Json.bool) = _
  simp [member,ArbNodeFlags.wire_any]

theorem nonroot_file (read : String → Bool) :
    follow read (rules.get "localFile") =
      .bool (read "workspace" && read "target" && read "nonroot" && read "file") := by
  change follow read (localFile.encode id Json.bool) = _
  simp [localFile,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem same_target (read : String → Bool)
    (h : follow read (rules.get "localFile") = .bool true) :
    follow read (rules.get "member") = .bool true := by
  simp [nonroot_file,and_assoc] at h
  simp [target_only,h.1,h.2.1]

theorem no_link_discovery (read : String → Bool)
    (workspace : read "workspace") (link : read "target" = false) :
    member.trace read = ["workspace","target"] ∧
    localFile.trace read = ["workspace","target"] := by
  simp [member,localFile,anyOf,alternatives,requireAll,Tree.trace,workspace,link]

theorem no_root_discovery (read : String → Bool)
    (workspace : read "workspace") (target : read "target") (root : read "nonroot" = false) :
    localFile.trace read = ["workspace","target","nonroot"] := by
  simp [localFile,anyOf,alternatives,requireAll,Tree.trace,workspace,target,root]

theorem dependency_ignored (read : String → Bool) (dep : read "workspace" = false) :
    member.trace read = ["workspace"] ∧ localFile.trace read = ["workspace"] := by
  simp [member,localFile,anyOf,alternatives,requireAll,Tree.trace,dep]

theorem cli_workspace (node : Graph.Node) :
    follow (fun k => if k == "workspace" then node.workspace else !node.isLink)
      (rules.get "member") = .bool (!(!node.workspace || node.isLink)) := by
  rw [target_only]
  simp

theorem unique_steps : (steps.map Step.name).Nodup := by decide

theorem before_notices (kind : Step) (h : kind = .packageNotes ∨ kind = .moduleNotes) :
    [.check,.patches] <+: (steps.takeWhile (· != kind)) := by
  rcases h with h|h <;> subst kind <;> decide

theorem notice_iff (kind name : String) (out : Json) :
    plan (.arr [.str kind,.str name]) = .ok out ↔
      (kind = "package" ∧ out = notice (ignored "packageExtensions" name)) ∨
      (kind = "module" ∧ out = notice (ignored "npm-extension" name)) := by
  by_cases hp : kind = "package"
  · subst kind
    simp [plan,eq_comm]
  by_cases hm : kind = "module"
  · subst kind
    simp [plan,eq_comm]
  unfold plan
  split <;> simp_all

theorem selector (name version : String) (out : Json) :
    plan (.arr [.str "selector",.str name,.str version]) = .ok out ↔
      out = notice (matched name version) := by
  simp [plan,eq_comm]

end Vnpm.Api.ArbIdealFinish
