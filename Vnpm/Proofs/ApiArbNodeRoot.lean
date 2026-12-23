import Vnpm.Api.ArbNodeRoot
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbNodeRoot
open ArbDecision

theorem detach_foreign (read : String → Bool) :
    follow read (rules.get "detach") =
      .bool (read "parent" && read "foreign") := by
  change follow read (detach.encode id Json.bool) = _
  simp [detach,ArbNodeFlags.wire_any]

theorem displace (read : String → Bool) :
    follow read (rules.get "insert") =
      .bool (read "child" && read "different") := by
  change follow read (insert.encode id Json.bool) = _
  simp [insert,ArbNodeFlags.wire_any]

theorem reload_out (read : String → Bool) :
    follow read (rules.get "reload") =
      .bool (read "unresolved" || read "foreign") := by
  change follow read (reload.encode id Json.bool) = _
  simp [reload,ArbNodeFlags.wire_any]

theorem bring_target (read : String → Bool) :
    follow read (rules.get "moveTarget") =
      .bool (read "link" && read "original" && read "lost" && read "otherRoot") := by
  change follow read (moveTarget.encode id Json.bool) = _
  simp [moveTarget,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem construct_root (read : String → Bool) :
    follow read (rules.get "byRoot") =
      .bool (read "noParent" && read "noFs") := by
  change follow read (byRoot.encode id Json.bool) = _
  simp [byRoot,ArbNodeFlags.wire_any]

theorem adopt_fs_guard (read : String → Bool) :
    follow read (rules.get "adoptFs") = .bool (read "below" && read "different" &&
      read "orphan" && (read "missing" || read "here" || read "closer")) := by
  change follow read (adoptFs.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (adoptFs.run read) = _
  simp [adoptFs,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run,Bool.and_assoc,Bool.or_assoc]

theorem choose_child (read : String → Bool) :
    follow read (rules.get "adopt") = .str (if read "ordinary" || read "fs" then
      if read "link" then "release" else if read "ordinary" then "child" else "fsChild"
      else "keep") := by
  change follow read (adopt.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (adopt.run read) = _
  simp [adopt,ArbNodeFlags.alternatives_run,Tree.run]
  repeat' split
  all_goals rfl

theorem no_child_of_link (read : String → Bool) (link : read "link") :
    follow read (rules.get "adopt") ≠ .str "child" ∧
      follow read (rules.get "adopt") ≠ .str "fsChild" := by
  rw [choose_child]
  simp only [link,ite_true]
  split <;> simp

theorem pair_mode (read : String → Bool) :
    follow read (rules.get "counterpart") = .str (if read "link" then "target"
      else if read "otherLink" then "attach" else "duplicate") := by
  change follow read (counterpart.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases a : read "link" <;> cases b : read "otherLink" <;> simp [counterpart,Tree.run,a,b]

/-- Top-level adoption computes the directory once per parent. Adding the
    name must agree with the ancestor search even at the project root. -/
theorem child_directory (loc name : String) :
    plan (.arr [.str "child",.str loc,.str name]) =
      .ok (.str (Graph.Location.dependency loc "" ++ name)) := by
  simp [plan,Graph.Location.dependency,Graph.Location.join]
  split <;> simp [String.append_assoc]
  rw [← String.append_assoc]
  rfl

theorem child_key_unique (loc left right : String) :
    plan (.arr [.str "child",.str loc,.str left]) =
      plan (.arr [.str "child",.str loc,.str right]) ↔ left = right := by
  rw [child_directory,child_directory]
  simp

end Vnpm.Api.ArbNodeRoot
