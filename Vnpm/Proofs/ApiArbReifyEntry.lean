import Vnpm.Api.ArbReifyEntry
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.ApiArbReifySweep

namespace Vnpm.Api.ArbReifyEntry
open ArbDecision Install

theorem wire_linked (read : String → Bool) :
    follow read (rules.get "linked") =
      .bool (read "local" && read "linked") := by
  change follow read (linked.encode id Json.bool) = _
  simp [linked,ArbNodeFlags.wire_any]

theorem wire_conflict (read : String → Bool) :
    follow read (rules.get "conflict") =
      .bool (read "only" && read "global") := by
  change follow read (conflict.encode id Json.bool) = _
  simp [conflict,ArbNodeFlags.wire_any]

theorem wire_prepare (read : String → Bool) :
    follow read (rules.get "prepare") =
      .bool (read "install" && read "write") := by
  change follow read (prepare.encode id Json.bool) = _
  simp [prepare,ArbNodeFlags.wire_any]

theorem wire_submit (read : String → Bool) :
    follow read (rules.get "submit") =
      .bool (read "enabled") := by
  change follow read (submit.encode id Json.bool) = _
  simp [submit,ArbNodeFlags.wire_any]

theorem wire_filter (read : String → Bool) :
    follow read (rules.get "filter") =
      .bool (read "members") := by
  change follow read (filter.encode id Json.bool) = _
  simp [filter,ArbNodeFlags.wire_any]

theorem wire_original (read : String → Bool) :
    follow read (rules.get "original") =
      .bool (read "stashed") := by
  change follow read (original.encode id Json.bool) = _
  simp [original,ArbNodeFlags.wire_any]

theorem cli_conflict (read : String → Bool) :
    follow read (rules.get "conflict") =
      .bool (Command.lockConflict (read "global") (read "only")) := by
  rw [wire_conflict,Command.lockConflict,Bool.and_comm]

theorem global_no_override (read : String → Bool) (globalMode : read "local" = false) :
    linked.trace read = ["local"] ∧ follow read (rules.get "linked") = .bool false := by
  simp [linked,anyOf,alternatives,requireAll,Tree.trace,globalMode,wire_linked]

theorem lock_short (read : String → Bool) (only : read "install" = false) :
    prepare.trace read = ["install"] ∧ follow read (rules.get "prepare") = .bool false := by
  simp [prepare,anyOf,alternatives,requireAll,Tree.trace,only,wire_prepare]

theorem no_write_no_sweep (read : String → Bool)
    (blocked : follow read (rules.get "prepare") = .bool false) :
    follow read (ArbReifySweep.rules.get "mode") = .str "skip" := by
  rw [wire_prepare] at blocked
  rw [ArbReifySweep.wire_mode]
  simp at blocked
  grind

theorem linked_sweep (read : String → Bool)
    (write : follow read (rules.get "prepare") = .bool true)
    (selected : follow read (rules.get "linked") = .bool true) :
    follow read (ArbReifySweep.rules.get "mode") = .str "linked" := by
  simp [wire_prepare] at write
  simp [wire_linked] at selected
  simp [ArbReifySweep.wire_mode,write,selected]

end Vnpm.Api.ArbReifyEntry
