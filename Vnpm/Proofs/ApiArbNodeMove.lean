import Vnpm.Api.ArbNodeMove
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbNodeMove
open ArbDecision

theorem delist_guard (read : String → Bool) :
    follow read (rules.get "listed") =
      .bool (read "real" && read "path") := by
  change follow read (listed.encode id Json.bool) = _
  simp [listed,ArbNodeFlags.wire_any]

theorem parent_noop (read : String → Bool) :
    follow read (rules.get "sameParent") =
      .bool (read "self" || read "current") := by
  change follow read (sameParent.encode id Json.bool) = _
  simp [sameParent,ArbNodeFlags.wire_any]

theorem fs_noop (read : String → Bool) :
    follow read (rules.get "sameFs") =
      .bool (read "self" || read "samePath" || read "current") := by
  change follow read (sameFs.encode id Json.bool) = _
  simp [sameFs,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem detach_target (read : String → Bool) :
    follow read (rules.get "separate") =
      .bool (read "link" && read "target") := by
  change follow read (separate.encode id Json.bool) = _
  simp [separate,ArbNodeFlags.wire_any]

theorem diagnostic (read : String → Bool) :
    follow read (rules.get "check") = .str (if read "self" then "setting node to its own fsParent"
      else if read "samePath" then "setting fsParent to same path"
      else if read "initial" && read "outside" then "setting fsParent improperly" else "") := by
  change follow read (check.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (check.run read) = _
  simp [check,Tree.run,ArbNodeFlags.requireAll_run]
  repeat' split
  all_goals rfl

theorem self_stops (read : String → Bool) (h : read "self") :
    check.trace read = ["self"] ∧ sameFs.trace read = ["self"] := by
  simp [check,Tree.trace,sameFs,anyOf,alternatives,requireAll,h]

theorem direct_suffix (leaf : String) (rest : List String) :
    suffix (leaf :: "node_modules" :: rest) = if leaf.isEmpty then none else some leaf := by
  rw [suffix]

theorem scoped_suffix (leaf scope : String) (rest : List String) (nonempty : leaf.isEmpty = false)
    (atSign : scope.startsWith "@" = true) (long : scope.length > 1) :
    suffix (leaf :: scope :: "node_modules" :: rest) = some (scope ++ "/" ++ leaf) := by
  have ne : scope ≠ "node_modules" := by
    intro same
    subst scope
    simp at atSign
  unfold suffix
  split <;> simp_all

theorem trailing (rest : List String) : suffix ("" :: rest) = none := by
  unfold suffix
  split <;> simp_all

theorem no_rename (path : String) :
    plan (.arr [.str "name",.str path]) = .ok .null ↔
    suffix ((path.replace "\\" "/").splitOn "/").reverse = none := by
  simp only [plan,inferred]
  split <;> simp_all

end Vnpm.Api.ArbNodeMove
