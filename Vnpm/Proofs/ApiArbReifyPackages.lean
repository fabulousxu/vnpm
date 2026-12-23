import Vnpm.Api.ArbReifyPackages
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyPackages
open ArbDecision

theorem wire_mode (read : String → Bool) :
    follow read (rules.get "mode") =
      .str (if read "dry" then "skip" else if read "only" then "report" else "write") := by
  change follow read (mode.encode id Json.str) = _
  rw [ArbEdge.follow_correct mode id Json.str read (by intro; rfl)]
  rfl

theorem write_iff (read : String → Bool) :
    follow read (rules.get "mode") = .str "write" ↔
      read "dry" = false ∧ read "only" = false := by
  rw [wire_mode]
  split <;> simp_all

theorem lock_iff (read : String → Bool) :
    follow read (rules.get "mode") = .str "report" ↔
      read "dry" = false ∧ read "only" = true := by
  rw [wire_mode]
  split <;> simp_all

theorem dry_first (read : String → Bool) (dry : read "dry" = true) :
    mode.trace read = ["dry"] ∧ follow read (rules.get "mode") = .str "skip" := by
  simp [mode,Tree.trace,dry,wire_mode]

theorem covers (s : Step) : s ∈ steps := by
  cases s <;> simp [steps]

theorem once : (steps.map Step.name).Nodup := by decide

theorem wire_pair (s : Step) (name : String) (undo : Json) :
    s.encode = .arr [.str name,undo] ↔
      s.name = name ∧ (s.rollback.map Json.str).getD .null = undo := by
  simp [Step.encode]

theorem wire_schedule (name : String) (undo : Json) :
    Json.arr [.str name,undo] ∈ (rules.get "steps").items ↔
      ∃ s : Step, s.name = name ∧ (s.rollback.map Json.str).getD .null = undo := by
  change _ ∈ steps.map Step.encode ↔ _
  simp [List.mem_map,covers,wire_pair]

theorem commit_boundary (name : String) :
    Json.arr [.str name,.null] ∈ (rules.get "steps").items ↔ name = "removeTrash" := by
  rw [wire_schedule]
  constructor
  · rintro ⟨s,h,eq⟩
    cases s <;> simp_all [Step.rollback,Step.name]
  · rintro rfl
    exact ⟨.trash,rfl,rfl⟩

theorem undo_sparse (s : Step) :
    s.rollback = some "rollbackCreateSparseTree" ↔
      s ∈ [Step.sparse,.bundles,.report,.unpack] := by
  cases s <;> decide

theorem undo_restore (s : Step) :
    s.rollback = some "rollbackMoveBackRetiredUnchanged" ↔ s = .restore ∨ s = .build := by
  cases s <;> decide

theorem no_action_after_commit (before after : List Step)
    (split : steps = before ++ .trash :: after) : after = [] := by
  have ordered : steps.Pairwise (fun s _ => s ≠ Step.trash) := by decide
  rw [split,List.pairwise_append] at ordered
  cases after with
  | nil => rfl
  | cons head tail =>
    exact False.elim ((List.pairwise_cons.mp ordered.2.1).1 head (by simp) rfl)

end Vnpm.Api.ArbReifyPackages
