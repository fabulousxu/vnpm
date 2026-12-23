import Vnpm.Api.ArbIdealRequests
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealRequests
open ArbDecision Resolver.Requests

theorem wire_nonempty (read : String → Bool) :
    follow read (rules.get "nonempty") =
      .bool (read "present" && read "length") := by
  change follow read (nonempty.encode id Json.bool) = _
  simp [nonempty,ArbNodeFlags.wire_any]

theorem wire_refresh (read : String → Bool) :
    follow read (rules.get "refresh") =
      .bool ((read "add" && read "added") ||
        (read "remove" && read "removed") || read "global") := by
  change follow read (refresh.encode id Json.bool) = _
  simp [refresh,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_belongs (read : String → Bool) :
    follow read (rules.get "belongs") =
      .bool (read "same") := by
  change follow read (belongs.encode id Json.bool) = _
  simp [belongs,ArbNodeFlags.wire_any]

theorem wire_targets (read : String → Bool) :
    follow read (rules.get "targets") = .str
      (if read "workspaces" then (if read "root" then "both" else "members") else "project") := by
  change follow read (targets.encode id Json.str) = _
  rw [ArbEdge.follow_correct targets id Json.str read (by intro; rfl)]
  simp [targets,Tree.run]

theorem project_only (read : String → Bool) (localOnly : read "workspaces" = false) :
    targets.trace read = ["workspaces"] ∧ follow read (rules.get "targets") = .str "project" := by
  simp [targets,Tree.trace,localOnly,wire_targets]

theorem additions_refresh (read : String → Bool) (someAdd : read "add") (added : read "added") :
    refresh.trace read = ["add","added"] ∧ follow read (rules.get "refresh") = .bool true := by
  simp [refresh,anyOf,alternatives,requireAll,Tree.trace,wire_refresh,someAdd,added]

def facts (c : Change) (global : Bool) : String → Bool
  | "add" | "added" => !c.add.isEmpty
  | "remove" | "removed" => !c.remove.isEmpty
  | "global" => global
  | "workspaces" => !c.workspaces.isEmpty
  | "root" => c.includeRoot
  | _ => false

theorem local_refresh (c : Change) :
    follow (facts c false) (rules.get "refresh") =
      .bool (!c.add.isEmpty || !c.remove.isEmpty) := by simp [wire_refresh,facts]

theorem no_members (c : Change) (tree : Graph.Tree) (empty : tree.opts.workspaces = [])
    (filter : c.workspaces ≠ []) :
    ((c.select tree).1.targets = [""] ↔
      follow (facts c false) (rules.get "targets") = .str "both") := by
  cases h : c.includeRoot <;> simp [Change.select,empty,filter,wire_targets,facts,h]

end Vnpm.Api.ArbIdealRequests
