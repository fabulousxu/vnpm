import Vnpm.Api.ArbNodeDeps
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.KeyCompatibility

namespace Vnpm.Api.ArbNodeDeps
open ArbDecision Graph

theorem package_guard (read : String → Bool) :
    follow read (rules.get "valid") = .bool (read "present" && read "object") := by
  change follow read (valid.encode id Json.bool) = _
  simp [valid,ArbNodeFlags.wire_any]

theorem peers_guard (read : String → Bool) :
    follow read (rules.get "peers") = .bool (read "present" && read "object" && read "modern") := by
  change follow read (peers.encode id Json.bool) = _
  simp [peers,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem partition (read : String → Bool) :
    follow read (rules.get "peerKind") =
      .str (if read "optional" then Kind.peerOptional.label else Kind.peer.label) := by
  change follow read (peerKind.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "optional" <;> simp [peerKind,Tree.run,h]

theorem dev_guard (read : String → Bool) :
    follow read (rules.get "dev") = .bool (read "top" && read "local" && read "path" &&
      read "outside" && (read "original" ||
        (read "sourceTop" && read "sourceLocal" && read "sourcePath"))) := by
  change follow read (dev.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (dev.run read) = _
  simp [dev,src,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run,Bool.and_assoc]

theorem original_top (scope : Scope) :
    follow (fun key => if key == "top" then scope.top
      else if key == "local" then !scope.globalTop
      else if key == "outside" then !scope.inStore else true) (rules.get "dev") =
    .bool (scope.top && !scope.globalTop && !scope.inStore) := by
  rw [dev_guard]
  simp [Bool.and_assoc]

theorem store_short_circuit (read : String → Bool)
    (noPath : read "path" = false) :
    "outside" ∉ dev.trace read := by
  cases t : read "top" <;> cases l : read "local" <;>
    simp [dev,requireAll,Tree.trace,t,l,noPath]

theorem can_register (read : String → Bool) :
    follow read (rules.get "register") = .bool (read "absent" || read "ordinary") := by
  change follow read (register.encode id Json.bool) = _
  simp [register,ArbNodeFlags.wire_any]

/-- Relate the map lookup on the receiver to the same key in the graph.
    The incoming manifest may be a different edge type. -/
theorem preserve_normalized_workspace (deps : List Dependency) (old new : Dependency)
    (member : old ∈ deps) (same : old.indexKey = new.indexKey) (ws : old.kind = .workspace) :
    follow (fun key => key == "ordinary" && old.kind != Kind.workspace)
      (rules.get "register") = .bool false ∧ Dependency.attach deps new = deps := by
  have present : deps.any (fun d => d.indexKey == new.indexKey && d.kind == .workspace) = true :=
    List.any_eq_true.mpr ⟨old,member,by simp [same,ws]⟩
  refine ⟨?_,by simp [Dependency.attach,present]⟩
  rw [can_register,ws]
  rfl

theorem preserve_workspace (deps : List Dependency) (old new : Dependency)
    (member : old ∈ deps) (same : old.key = new.key) (ws : old.kind = .workspace) :
    follow (fun key => key == "ordinary" && old.kind != Kind.workspace)
      (rules.get "register") = .bool false ∧ Dependency.attach deps new = deps :=
  preserve_normalized_workspace deps old new member (Dependency.indexKey_of_key same) ws

end Vnpm.Api.ArbNodeDeps
