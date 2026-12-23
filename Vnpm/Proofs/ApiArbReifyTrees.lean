import Vnpm.Api.ArbReifyTrees
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyTrees
open ArbDecision

theorem wire_complete (read : String → Bool) :
    follow read (rules.get "complete") = .str (if read "lockOnly" then "lock" else "dry") := by
  change follow read (complete.encode id Json.str) = _
  cases h : read "lockOnly" <;> simp [complete,Tree.encode,follow,h]

theorem wire_schedule (read : String → Bool) :
    follow read (rules.get "schedule") =
      .str (if read "lockOnly" then "ideal" else if read "global" then "serial" else "concurrent") := by
  change follow read (schedule.encode id Json.str) = _
  rw [ArbEdge.follow_correct schedule id Json.str read (by intro; rfl)]
  change Json.str (schedule.run read) = _
  cases h : read "lockOnly" <;> simp [schedule,Tree.run,h]

theorem only_ideal (read : String → Bool) (lock : read "lockOnly") :
    schedule.trace read = ["lockOnly"] ∧ follow read (rules.get "schedule") = .str "ideal" ∧
      follow read (rules.get "complete") = .str "lock" := by
  simp [wire_schedule,wire_complete,lock,schedule,Tree.trace]

theorem serial_iff (read : String → Bool) :
    follow read (rules.get "schedule") = .str "serial" ↔
      read "lockOnly" = false ∧ read "global" := by
  cases h : read "lockOnly" <;> cases g : read "global" <;> simp [wire_schedule,h,g]

theorem wire_keep (read : String → Bool) :
    follow read (rules.get "keep") =
      .bool (read "empty" || read "nested" || read "edge" || read "explicit") := by
  change follow read (keep.encode id Json.bool) = _
  simp [keep,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem omitted_iff (read : String → Bool) :
    follow read (rules.get "keep") = .bool false ↔
      read "empty" = false ∧ read "nested" = false ∧ read "edge" = false ∧ read "explicit" = false := by
  simp [wire_keep,and_assoc]

theorem nested_short (read : String → Bool) (work : read "empty" = false) (child : read "nested") :
    keep.trace read = ["empty","nested"] ∧ follow read (rules.get "keep") = .bool true := by
  simp [wire_keep,keep,anyOf,alternatives,requireAll,Tree.trace,work,child]

theorem wire_include (read : String → Bool) :
    follow read (rules.get "includeRoot") =
      .bool (read "disabled" || (read "include" && read "named")) := by
  change follow read (includeRoot.encode id Json.bool) = _
  simp [includeRoot,ArbNodeFlags.wire_any]

theorem wire_global (read : String → Bool) :
    follow read (rules.get "namedGlobal") =
      .bool (read "global" && read "requested") := by
  change follow read (namedGlobal.encode id Json.bool) = _
  simp [namedGlobal,ArbNodeFlags.wire_any]

theorem wire_root (read : String → Bool) :
    follow read (rules.get "fromRoot") =
      .bool (read "ordinary" && read "target") := by
  change follow read (fromRoot.encode id Json.bool) = _
  simp [fromRoot,ArbNodeFlags.wire_any]

theorem cli_scope (enabled includeRoot : Bool) (names : List String) :
    let read := fun k : String =>
      if k == "disabled" then !enabled else if k == "include" then includeRoot else !names.isEmpty
    follow read (rules.get "includeRoot") =
      .bool (Install.Diff.includeRootDeps enabled includeRoot (!names.isEmpty)) := by
  dsimp only
  rw [wire_include]
  rfl

end Vnpm.Api.ArbReifyTrees
